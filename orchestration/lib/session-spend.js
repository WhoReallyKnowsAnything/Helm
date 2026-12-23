#!/usr/bin/env node
'use strict';
// session-spend.js: a session's spend, tokens and cached share from its out log
// (D-04, D-05, D-12, D-13, D-16, D-18). The Swift SessionSpendFold applies the same
// rules; both read orchestration/price-table.json and must agree to the cent.
//
//   node session-spend.js totals <out.jsonl> [--state <sidecar>] [--table <price-table>]
//
// Without --state the whole log is folded once. With it, only the bytes after the
// sidecar's offset are folded and the sidecar is rewritten atomically. When the log is
// replaced, shortened or deleted (the app's --kill deletes it) the results total and the
// in-turn estimate move into `banked`, so the lifetime spend survives.

const fs = require('fs');
const path = require('path');
const { readEvents } = require('./out-log-events.js');

const MIN_OUTPUT_MARGIN = 8192; // one more call is assumed able to emit at least this
const SIDECAR_VERSION = 1;
const RATE_KEYS = ['input', 'output', 'cacheRead', 'cacheWrite5m', 'cacheWrite1h'];
const DEFAULT_TABLE = path.join(__dirname, '..', 'price-table.json');

const zeroUsage = () => ({ usd: 0, in: 0, out: 0, read: 0, create: 0 });
const newState = () => ({
  res: zeroUsage(), results: 0, sinceMissing: 0, unpriced: [],
  turn: zeroUsage(),
  startModel: null, initModel: null, resultModel: null, maxOutput: 0, lastPrompt: 0,
});

// A token count from a log: anything but a finite number >= 0 counts as 0, so a bad
// line can only lower a figure it cannot make negative.
const num = (x) => (typeof x === 'number' && Number.isFinite(x) && x >= 0 ? x : 0);
// `claude-sonnet-5-5[1m]` is priced as `claude-sonnet-5-5`.
const modelId = (m) => (typeof m === 'string' && m ? m.replace(/\[[^\]]*\]$/, '') : null);

function loadTable(file) {
  const t = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (!t || typeof t.models !== 'object' || t.models === null) throw new Error('no models');
  return t;
}

// The entry for a model, or null when the table lacks it or its rates are unusable:
// an entry that cannot price a call is "not computable", never zero.
function entryFor(table, id) {
  if (!id || !Object.hasOwn(table.models, id)) return null;
  const e = table.models[id];
  return ratesOk(e) ? e : null;
}
const ratesOk = (r) => !!r && typeof r === 'object' && RATE_KEYS.every((k) => typeof r[k] === 'number' && Number.isFinite(r[k]) && r[k] >= 0);

const price = (r, u) =>
  (u.in * r.input + u.out * r.output + u.read * r.cacheRead + u.w5 * r.cacheWrite5m + u.w1 * r.cacheWrite1h) / 1e6;

function addUsage(into, u, usd) {
  into.usd += usd;
  into.in += u.in; into.out += u.out; into.read += u.read; into.create += u.create;
}

function markUnpriced(state, id) {
  if (id && !state.unpriced.includes(id)) state.unpriced.push(id);
}

function foldResult(state, obj, table) {
  state.results += 1;
  state.turn = zeroUsage(); // the result replaces the in-turn estimate
  const since = obj.model_usage_since_last_result;
  if (!since || typeof since !== 'object' || Array.isArray(since)) { state.sinceMissing += 1; return; }
  // sorted so a result naming several models picks the same latest model as the Swift fold
  for (const [rawId, m] of Object.entries(since).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))) {
    const id = modelId(rawId);
    if (!m || typeof m !== 'object') continue;
    state.resultModel = id;
    const create = num(m.cacheCreationInputTokens);
    const u = { in: num(m.inputTokens), out: num(m.outputTokens), read: num(m.cacheReadInputTokens), create };
    const entry = entryFor(table, id);
    if (!entry) { markUnpriced(state, id); addUsage(state.res, u, 0); continue; }
    let usd;
    if (entry.useResultCost && typeof m.costUSD === 'number' && Number.isFinite(m.costUSD)) {
      usd = m.costUSD;
    } else {
      const split = typeof m.cacheCreationEphemeral5mInputTokens === 'number' || typeof m.cacheCreationEphemeral1hInputTokens === 'number';
      const w5 = split ? num(m.cacheCreationEphemeral5mInputTokens) : create; // no split: the cheaper 5 minute rate for all
      usd = price(entry, { ...u, w5, w1: split ? num(m.cacheCreationEphemeral1hInputTokens) : 0 });
    }
    addUsage(state.res, u, usd);
  }
}

function foldDelta(state, usage, table) {
  const u = { in: num(usage.input_tokens), out: num(usage.output_tokens), read: num(usage.cache_read_input_tokens), create: num(usage.cache_creation_input_tokens) };
  const prompt = u.in + u.read + u.create;
  state.lastPrompt = prompt;
  state.maxOutput = Math.max(state.maxOutput, u.out);
  const id = state.startModel || state.initModel || state.resultModel;
  const entry = entryFor(table, id);
  if (!entry) { markUnpriced(state, id); addUsage(state.turn, u, 0); return; }
  const long = entry.longPrompt;
  const r = ratesOk(long) && prompt > long.overTokens ? long : entry;
  // a delta carries no 5 minute / 1 hour split: its cache writes price at the 1 hour rate, an overcount at worst
  addUsage(state.turn, u, price(r, { ...u, w5: 0, w1: u.create }));
}

// A Helm-written cost line (D-15): model id and token usage, no dollar figure, so it is always
// priced from the table. It adds to the results totals only: it is not a result, and it leaves
// the in-turn estimate, the model and the prompt size alone.
function foldCost(state, obj, table) {
  const id = modelId(obj.model);
  const c = obj.usage;
  const u = { in: num(c.inputTokens), out: num(c.outputTokens), read: num(c.cacheReadInputTokens), create: num(c.cacheCreationInputTokens) };
  const entry = entryFor(table, id);
  if (!entry) { markUnpriced(state, id); addUsage(state.res, u, 0); return; }
  const long = entry.longPrompt;
  const r = ratesOk(long) && u.in + u.read + u.create > long.overTokens ? long : entry;
  // a cost line carries no 5 minute / 1 hour split: a real Haiku grouping call was billed 1 hour writes
  addUsage(state.res, u, price(r, { ...u, w5: 0, w1: u.create }));
}

// Fold parsed events (from readEvents) into `state`, in place.
function fold(state, events, table) {
  for (const { kind, obj } of events) {
    if (kind === 'init') state.initModel = modelId(obj.model) || state.initModel;
    else if (kind === 'message_start') state.startModel = modelId(obj.event.message && obj.event.message.model) || state.startModel;
    else if (kind === 'message_delta') { if (obj.event.usage && typeof obj.event.usage === 'object') foldDelta(state, obj.event.usage, table); }
    else if (kind === 'result') foldResult(state, obj, table);
    else if (kind === 'helm_cost') foldCost(state, obj, table);
  }
  return state;
}

const cents = (x) => Math.round(x * 1e9) / 1e9;

// The output fields. `banked` is spend from earlier, now-gone incarnations of the log.
function summarize(state, banked, table) {
  const sum = (k) => banked.res[k] + state.res[k] + state.turn[k];
  const tokens = sum('in') + sum('out') + sum('read') + sum('create');
  const denom = sum('in') + sum('read') + sum('create');
  const model = state.startModel || state.initModel || state.resultModel;
  const entry = entryFor(table, model);
  const long = entry && entry.longPrompt;
  const rates = ratesOk(long) && state.lastPrompt > long.overTokens ? long : entry;
  const unpricedModels = [...new Set([...banked.unpriced, ...state.unpriced])].sort();
  const sinceMissing = banked.sinceMissing + state.sinceMissing;
  const resultsUsd = banked.res.usd + state.res.usd;
  return {
    resultsUsd: cents(resultsUsd),
    inTurnUsd: cents(state.turn.usd),
    totalUsd: cents(resultsUsd + state.turn.usd),
    tokens,
    cachedShare: denom > 0 ? sum('read') / denom : null,
    results: banked.results + state.results,
    sinceMissing,
    unpricedModels,
    lastPromptTokens: state.lastPrompt,
    // most one more call can cost: a prompt as large as the last, written at the 1 hour rate, plus its output
    marginUsd: entry
      ? cents((state.lastPrompt * rates.cacheWrite1h + Math.max(state.maxOutput, MIN_OUTPUT_MARGIN) * rates.output) / 1e6)
      : null,
    computable: sinceMissing === 0 && unpricedModels.length === 0,
    model: model || null,
  };
}

const emptyBank = () => ({ res: zeroUsage(), results: 0, sinceMissing: 0, unpriced: [] });
function bank(banked, state) {
  const res = zeroUsage();
  for (const k of Object.keys(res)) res[k] = banked.res[k] + state.res[k] + state.turn[k];
  return {
    res, results: banked.results + state.results, sinceMissing: banked.sinceMissing + state.sinceMissing,
    unpriced: [...new Set([...banked.unpriced, ...state.unpriced])],
  };
}

// A sidecar that fails any of these is ignored and rebuilt from the log.
function readSidecar(file) {
  try {
    const s = JSON.parse(fs.readFileSync(file, 'utf8'));
    const usageOk = (u) => u && ['usd', 'in', 'out', 'read', 'create'].every((k) => typeof u[k] === 'number');
    const stateOk = s.state && usageOk(s.state.res) && usageOk(s.state.turn) && Array.isArray(s.state.unpriced);
    const bankOk = s.banked && usageOk(s.banked.res) && Array.isArray(s.banked.unpriced);
    return s.version === SIDECAR_VERSION && typeof s.offset === 'number' && stateOk && bankOk ? s : null;
  } catch { return null; }
}

function writeSidecar(file, side) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.${process.pid}.tmp`; // same directory, so the rename is atomic
  fs.writeFileSync(tmp, JSON.stringify(side));
  fs.renameSync(tmp, file);
}

// Throws when the table is unreadable, or the log is missing and no sidecar holds its spend.
function totals(logPath, { statePath, tablePath = DEFAULT_TABLE } = {}) {
  const table = loadTable(tablePath);
  const side = statePath ? readSidecar(statePath) : null;
  let state = side ? side.state : newState();
  let banked = side ? side.banked : emptyBank();
  const r = readEvents(logPath, side ? side.offset : 0, side ? side.ino : 0);
  if (r.error) {
    if (!side) throw new Error(`cannot read ${logPath}: ${r.error}`);
    banked = bank(banked, state);
    state = newState();
    writeSidecar(statePath, { version: SIDECAR_VERSION, offset: 0, ino: 0, state, banked });
    return summarize(state, banked, table);
  }
  if (r.reset) { banked = bank(banked, state); state = newState(); }
  fold(state, r.events, table);
  if (statePath) writeSidecar(statePath, { version: SIDECAR_VERSION, offset: r.offset, ino: r.ino, state, banked });
  return summarize(state, banked, table);
}

function main(argv) {
  const [cmd, log, ...rest] = argv;
  const opt = (name) => { const i = rest.indexOf(name); return i === -1 ? undefined : rest[i + 1]; };
  try {
    if (cmd !== 'totals' || !log) throw new Error('usage: session-spend.js totals <out.jsonl> [--state <file>] [--table <file>]');
    console.log(JSON.stringify(totals(log, { statePath: opt('--state'), tablePath: opt('--table') })));
  } catch (e) {
    console.error(`session-spend: ${e.message}`);
    process.exit(2);
  }
}

if (require.main === module) main(process.argv.slice(2));

module.exports = { newState, fold, summarize, totals, loadTable };
