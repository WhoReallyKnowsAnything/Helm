'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const { totals } = require('../orchestration/lib/session-spend.js');

const FIX = path.join(__dirname, '..', 'Tests', 'HelmTests', 'Fixtures');
const TABLE = path.join(FIX, 'spend-test-table.json');
const CLI = path.join(__dirname, '..', 'orchestration', 'lib', 'session-spend.js');
const expected = JSON.parse(fs.readFileSync(path.join(FIX, 'spend-expected.json'), 'utf8'));
const scratch = () => fs.mkdtempSync(path.join(os.tmpdir(), 'spend-'));
const fixture = (name) => path.join(FIX, name);

const MONEY = ['resultsUsd', 'inTurnUsd', 'totalUsd', 'marginUsd', 'cachedShare'];
function assertMatches(got, want, label) {
  for (const [k, v] of Object.entries(want)) {
    if (k === 'note') continue;
    if (MONEY.includes(k) && v !== null) assert.ok(Math.abs(got[k] - v) < 1e-6, `${label} ${k}: ${got[k]} vs ${v}`);
    else assert.deepStrictEqual(got[k], v, `${label} ${k}`);
  }
}

for (const name of Object.keys(expected)) {
  test(`${name} matches the hand-computed expectation`, () => {
    assertMatches(totals(fixture(name), { tablePath: TABLE }), expected[name], name);
  });
}

test('a session-id change adds results instead of keeping the last total_cost_usd', () => {
  const got = totals(fixture('spend-session-change.jsonl'), { tablePath: TABLE });
  assert.ok(got.resultsUsd > 0.00151 * 5); // the last result total restarted at 0.00151
});

test('an Ergo log is priced from the table, not from total_cost_usd', () => {
  const got = totals(fixture('spend-ergo.jsonl'), { tablePath: TABLE });
  assert.ok(got.totalUsd < 0.01, `total ${got.totalUsd}`); // logged totals say 0.496 and 2.4999
});

test('the default table path loads the real price table', () => {
  const got = totals(fixture('spend-sonnet-turns.jsonl'));
  assert.deepStrictEqual([got.computable, got.unpricedModels], [true, []]);
  assert.ok(Math.abs(got.resultsUsd - 0.01426) < 1e-6);
});

test('a sidecar resumed after an append gives the totals of one pass', () => {
  const dir = scratch();
  const log = path.join(dir, 'out.jsonl');
  const state = path.join(dir, 'spend.state.json');
  const lines = fs.readFileSync(fixture('spend-in-turn.jsonl'), 'utf8').split('\n').filter(Boolean);
  fs.writeFileSync(log, lines.slice(0, 5).join('\n') + '\n');
  totals(log, { statePath: state, tablePath: TABLE });
  fs.appendFileSync(log, lines.slice(5).join('\n') + '\n');
  const resumed = totals(log, { statePath: state, tablePath: TABLE });
  assertMatches(resumed, expected['spend-in-turn.jsonl'], 'resumed');
  assert.deepStrictEqual(resumed, totals(log, { tablePath: TABLE }));
});

test('the spend survives the log being deleted or replaced by a shorter one', () => {
  const dir = scratch();
  const log = path.join(dir, 'out.jsonl');
  const state = path.join(dir, 'spend.state.json');
  fs.copyFileSync(fixture('spend-sonnet-turns.jsonl'), log);
  totals(log, { statePath: state, tablePath: TABLE });
  const kept = { resultsUsd: 0.01426, results: 2, tokens: 5230, computable: true };
  fs.writeFileSync(log, '{"type":"system","subtype":"init","model":"claude-sonnet-5-5"}\n');
  assertMatches(totals(log, { statePath: state, tablePath: TABLE }), kept, 'shorter');
  fs.rmSync(log);
  assertMatches(totals(log, { statePath: state, tablePath: TABLE }), kept, 'deleted');
  fs.copyFileSync(fixture('spend-sonnet-turns.jsonl'), log);
  const again = totals(log, { statePath: state, tablePath: TABLE });
  assertMatches(again, { resultsUsd: 0.02852, results: 4, tokens: 10460 }, 'new log');
});

test('a helm_cost line adds money and tokens, a sidecar resumed across it matches one pass', () => {
  const dir = scratch();
  const log = path.join(dir, 'out.jsonl');
  const state = path.join(dir, 'spend.state.json');
  const lines = fs.readFileSync(fixture('spend-helm-cost.jsonl'), 'utf8').split('\n').filter(Boolean);
  fs.writeFileSync(log, lines.slice(0, 3).join('\n') + '\n'); // init, result, first cost line
  totals(log, { statePath: state, tablePath: TABLE });
  fs.appendFileSync(log, lines[3] + '\n');
  const resumed = totals(log, { statePath: state, tablePath: TABLE });
  assertMatches(resumed, expected['spend-helm-cost.jsonl'], 'resumed');
  assert.deepStrictEqual(resumed, totals(log, { tablePath: TABLE }));
});

test('a helm_cost line keeps its money in banked when the log is deleted', () => {
  const dir = scratch();
  const log = path.join(dir, 'out.jsonl');
  const state = path.join(dir, 'spend.state.json');
  fs.copyFileSync(fixture('spend-helm-cost.jsonl'), log);
  totals(log, { statePath: state, tablePath: TABLE });
  fs.rmSync(log);
  assertMatches(totals(log, { statePath: state, tablePath: TABLE }), { resultsUsd: 0.0822, tokens: 162500, results: 1, computable: true }, 'deleted');
});

test('the in-turn estimate is banked with the results when the log is deleted or replaced', () => {
  const dir = scratch();
  const log = path.join(dir, 'out.jsonl');
  const state = path.join(dir, 'spend.state.json');
  const kept = { resultsUsd: 0.009481, inTurnUsd: 0, totalUsd: 0.009481, tokens: 9255 };
  for (const [label, gone] of [['deleted', () => fs.rmSync(log)], ['replaced', () => fs.writeFileSync(log, '')]]) {
    fs.rmSync(state, { force: true });
    fs.copyFileSync(fixture('spend-in-turn.jsonl'), log);
    totals(log, { statePath: state, tablePath: TABLE });
    gone();
    assertMatches(totals(log, { statePath: state, tablePath: TABLE }), kept, label);
  }
});

test('a helm_cost line after in-turn deltas leaves the in-turn estimate, model and prompt size alone', () => {
  const dir = scratch();
  const log = path.join(dir, 'out.jsonl');
  const cost = '{"type":"helm_cost","source":"failure-grouping","label":"w","time":"2026-12-19T10:00:00Z","model":"claude-haiku-5-5","usage":{"inputTokens":20000,"outputTokens":2000,"cacheReadInputTokens":0,"cacheCreationInputTokens":0}}\n';
  fs.writeFileSync(log, fs.readFileSync(fixture('spend-in-turn.jsonl'), 'utf8') + cost);
  const { cachedShare, ...want } = expected['spend-in-turn.jsonl'];
  const got = totals(log, { tablePath: TABLE });
  // 0.003 is 20000*0.10 + 2000*0.50 at the haiku base rates; 22000 tokens, all of them uncached
  assertMatches(got, { ...want, resultsUsd: want.resultsUsd + 0.003, totalUsd: want.totalUsd + 0.003, tokens: want.tokens + 22000 }, 'cost after deltas');
  assert.ok(got.cachedShare < cachedShare); // 20000 more uncached input lowers the share
});

test('a corrupt sidecar is ignored and rebuilt from the log', () => {
  const dir = scratch();
  const state = path.join(dir, 'spend.state.json');
  fs.writeFileSync(state, '{"version":1,"offset":99999,"state":');
  assertMatches(totals(fixture('spend-ergo.jsonl'), { statePath: state, tablePath: TABLE }), expected['spend-ergo.jsonl'], 'rebuilt');
  assert.strictEqual(JSON.parse(fs.readFileSync(state, 'utf8')).version, 1); // and rewritten whole
});

test('the command line prints one JSON object, and exits 2 on a missing log or table', () => {
  const run = (...args) => spawnSync(process.execPath, [CLI, ...args], { encoding: 'utf8' });
  const ok = run('totals', fixture('spend-haiku-long.jsonl'), '--table', TABLE);
  assert.strictEqual(ok.status, 0);
  assert.strictEqual(JSON.parse(ok.stdout).tokens, 301210);
  const noLog = run('totals', path.join(scratch(), 'gone.jsonl'), '--table', TABLE);
  assert.strictEqual(noLog.status, 2);
  assert.match(noLog.stderr, /^session-spend: cannot read .*ENOENT\n$/);
  assert.strictEqual(run('totals', fixture('spend-ergo.jsonl'), '--table', path.join(scratch(), 'nope.json')).status, 2);
});
