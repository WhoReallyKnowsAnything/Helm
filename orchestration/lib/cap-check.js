#!/usr/bin/env node
'use strict';
// cap-check.js: the cost-cap decision of the worker cap hook (D-05, D-06, D-08, D-11,
// D-12, D-18). It reads the out log itself through session-spend.js and its sidecar,
// never the app's meter, so it works with the app closed.
//
//   node cap-check.js --root <project root> --label <worker> --event <UserPromptSubmit|PreToolUse|Recheck>
//        [--worker-cap <usd|none>] [--project-cap <usd|none>] [--elapsed <seconds>] [--table <price-table>]
//
// Prints ONE JSON line and exits 0: decision (ok|hold), scope (worker|project|unknown),
// why, spendUsd, marginUsd, capUsd, projectSpendUsd, note (string|null) and op (the
// hold's op line, null when ok). Any internal failure is a hold with scope unknown and
// why check-failed; only a usage error exits 2 (the hook reads that as check-failed too).

const fs = require('fs');
const path = require('path');
const { totals } = require('./session-spend.js');

const EVENTS = ['UserPromptSubmit', 'PreToolUse', 'Recheck'];
const LEVELS = [50, 80, 95];
const SIDECAR = 'spend-state.json';
const NOTES = 'cap-notes.json';

const two = (x) => x.toFixed(2);

class Usage extends Error {}

function parseCap(v) {
  if (v === undefined || v === 'none') return null;
  const n = Number(v);
  if (!/^[0-9]+(\.[0-9]+)?$/.test(v) || !(n > 0)) throw new Usage(`bad cap '${v}'`);
  return n;
}

function parseArgs(argv) {
  const o = {};
  for (let i = 0; i < argv.length; i += 2) {
    const k = argv[i];
    if (!['--root', '--label', '--event', '--worker-cap', '--project-cap', '--elapsed', '--table'].includes(k) || i + 1 >= argv.length) {
      throw new Usage(`unknown or incomplete flag '${k}'`);
    }
    o[k.slice(2)] = argv[i + 1];
  }
  if (!o.root || !o.label || !EVENTS.includes(o.event)) throw new Usage('--root, --label and a valid --event are required');
  if (!/^[A-Za-z0-9._][A-Za-z0-9._-]*$/.test(o.label) || o.label === '.' || o.label === '..') throw new Usage('bad label');
  const elapsed = o.elapsed === undefined ? 0 : Number(o.elapsed);
  if (!Number.isFinite(elapsed) || elapsed < 0) throw new Usage('bad --elapsed');
  return { root: o.root, label: o.label, event: o.event, workerCap: parseCap(o['worker-cap']), projectCap: parseCap(o['project-cap']), elapsed, table: o.table };
}

function fmtElapsed(s) {
  s = Math.floor(s);
  if (s < 60) return `${s}s`;
  if (s < 3600) return `${Math.floor(s / 60)}m`;
  return `${Math.floor(s / 3600)}h${String(Math.floor((s % 3600) / 60)).padStart(2, '0')}m`;
}

// Every session folder's sidecar of the project, the worker's own total as computed.
// A neighbour that cannot be computed counts what it can (nothing), never fails the check.
function projectTotal(sessionsDir, label, own, table) {
  let sum = own;
  let names = [];
  try { names = fs.readdirSync(sessionsDir); } catch { /* own folder is all there is */ }
  for (const name of names) {
    if (name === label) continue;
    try {
      const d = path.join(sessionsDir, name);
      sum += totals(path.join(d, 'out.jsonl'), { statePath: path.join(d, SIDECAR), tablePath: table }).totalUsd;
    } catch { /* not computable: counts 0 */ }
  }
  return sum;
}

function highestNoted(file) {
  try {
    const n = JSON.parse(fs.readFileSync(file, 'utf8')).level;
    return Number.isFinite(n) ? n : 0;
  } catch { return 0; }
}

function writeNoted(file, level) {
  const tmp = `${file}.${process.pid}.tmp`;
  try {
    fs.writeFileSync(tmp, JSON.stringify({ level }));
    fs.renameSync(tmp, file); // same folder: atomic
  } catch { try { fs.unlinkSync(tmp); } catch { /* nothing to clean */ } }
}

function check({ root, label, event, workerCap, projectCap, elapsed, table }) {
  const out = { decision: 'ok', scope: 'none', why: null, spendUsd: 0, marginUsd: 0, capUsd: null, projectSpendUsd: null, note: null, op: null };
  if (workerCap === null && projectCap === null) return out;
  const hold = (scope, why, spend, cap) => {
    const r = { ...out, decision: 'hold', scope, why, capUsd: cap };
    r.op = `cap: scope=${scope} spend=${two(spend)} margin=${two(r.marginUsd)} cap=${cap === null ? 'none' : two(cap)} why=${why}`;
    return r;
  };
  const sessions = path.join(root, '.claude', 'sessions');
  const dir = path.join(sessions, label);
  let t;
  try {
    t = totals(path.join(dir, 'out.jsonl'), { statePath: path.join(dir, SIDECAR), tablePath: table });
  } catch (e) {
    return hold('unknown', /^cannot read/.test(e.message) ? 'unreadable-log' : 'check-failed', 0, null);
  }
  out.spendUsd = t.totalUsd;
  // shortcut: a log with no model seen yet has no margin to price, so it counts 0, upgrade if a first call can overshoot a tiny cap
  out.marginUsd = t.marginUsd === null ? 0 : t.marginUsd;
  const unknown = (why) => hold('unknown', why, t.totalUsd, null);
  if (t.sinceMissing > 0) return unknown('no-usage');
  if (t.unpricedModels.length > 0 || (t.marginUsd === null && t.model)) return unknown('unpriced-model');

  const margin = out.marginUsd;
  const projectSpend = projectCap === null ? null : projectTotal(sessions, label, t.totalUsd, table);
  out.projectSpendUsd = projectSpend;
  if (workerCap !== null && t.totalUsd + margin > workerCap) return { ...hold('worker', 'over-worker-cap', t.totalUsd, workerCap), projectSpendUsd: projectSpend };
  if (projectCap !== null && projectSpend + margin > projectCap) return { ...hold('project', 'over-project-cap', projectSpend, projectCap), projectSpendUsd: projectSpend };

  const binding = [{ scope: 'worker', spent: t.totalUsd, cap: workerCap }, { scope: 'project', spent: projectSpend, cap: projectCap }]
    .filter((c) => c.cap !== null)
    .sort((a, b) => b.spent / b.cap - a.spent / a.cap)[0];
  out.scope = binding.scope;
  out.capUsd = binding.cap;
  if (event === 'Recheck') return out;

  const level = LEVELS.filter((l) => binding.spent * 100 >= l * binding.cap).pop() || 0;
  const notesFile = path.join(dir, NOTES);
  const noted = highestNoted(notesFile);
  if (event === 'PreToolUse' && level <= noted) return out;
  out.note = `Budget: $${two(binding.spent)} spent, $${two(Math.max(binding.cap - binding.spent, 0))} left (${binding.scope} cap $${two(binding.cap)}), ${fmtElapsed(elapsed)} elapsed`;
  if (level > noted) writeNoted(notesFile, level);
  return out;
}

function main(argv) {
  let args;
  try { args = parseArgs(argv); } catch (e) {
    console.error(`cap-check: ${e.message}`);
    process.exit(2);
  }
  let result;
  try { result = check(args); } catch {
    result = { decision: 'hold', scope: 'unknown', why: 'check-failed', spendUsd: 0, marginUsd: 0, capUsd: null, projectSpendUsd: null, note: null, op: 'cap: scope=unknown spend=0.00 margin=0.00 cap=none why=check-failed' };
  }
  console.log(JSON.stringify(result));
}

if (require.main === module) main(process.argv.slice(2));

module.exports = { check, parseArgs };
