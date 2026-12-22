'use strict';
// cap-check.js: the hold decision, the project sum, the fail-closed reasons and the
// turn note. Spend arithmetic is session-spend.js's and is not repeated: the logs here
// carry a result line per spend step, priced from the result's own costUSD (Sonnet 5.5
// uses it), and the margin of a log with no prompt yet is 8192 output tokens at $10
// per million: $0.08192.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const { check } = require('../orchestration/lib/cap-check.js');
const { totals } = require('../orchestration/lib/session-spend.js');

const CLI = path.join(__dirname, '..', 'orchestration', 'lib', 'cap-check.js');
const MODEL = 'claude-sonnet-5-5';
const INIT = JSON.stringify({ type: 'system', subtype: 'init', model: MODEL });
const result = (usd, model = MODEL) => JSON.stringify({
  type: 'result', subtype: 'success',
  model_usage_since_last_result: { [model]: { inputTokens: 1, outputTokens: 1, cacheReadInputTokens: 0, cacheCreationInputTokens: 0, costUSD: usd } },
});

const newRoot = () => fs.mkdtempSync(path.join(os.tmpdir(), 'capcheck-'));
const sdir = (root, label) => path.join(root, '.claude', 'sessions', label);
function writeLog(root, label, lines) {
  fs.mkdirSync(sdir(root, label), { recursive: true });
  fs.writeFileSync(path.join(sdir(root, label), 'out.jsonl'), lines.join('\n') + '\n');
}
function appendLog(root, label, lines) {
  fs.appendFileSync(path.join(sdir(root, label), 'out.jsonl'), lines.join('\n') + '\n');
}
const run = (root, label, over = {}) => check({ root, label, event: 'PreToolUse', workerCap: null, projectCap: null, elapsed: 0, ...over });

test('a worker whose spend plus margin passes its cap is held, with the op line', () => {
  const root = newRoot();
  writeLog(root, 'a', [INIT, result(4.92)]); // 4.92 + 0.08192 > 5
  const r = run(root, 'a', { workerCap: 5 });
  assert.deepStrictEqual([r.decision, r.scope, r.why, r.capUsd], ['hold', 'worker', 'over-worker-cap', 5]);
  assert.strictEqual(r.op, 'cap: scope=worker spend=4.92 margin=0.08 cap=5.00 why=over-worker-cap');
});

test('a worker with room under its cap is ok', () => {
  const root = newRoot();
  writeLog(root, 'a', [INIT, result(4.00)]);
  const r = run(root, 'a', { workerCap: 5 });
  assert.deepStrictEqual([r.decision, r.why, r.op], ['ok', null, null]);
});

test('the project sum counts a removed worker (sidecar only) and the dashboard', () => {
  const root = newRoot();
  writeLog(root, 'a', [INIT, result(3.00)]);
  writeLog(root, 'gone', [INIT, result(1.00)]);
  totals(path.join(sdir(root, 'gone'), 'out.jsonl'), { statePath: path.join(sdir(root, 'gone'), 'spend-state.json') });
  fs.unlinkSync(path.join(sdir(root, 'gone'), 'out.jsonl')); // the app's --kill deletes the log
  writeLog(root, 'dashboard', [INIT, result(1.00)]);
  const r = run(root, 'a', { projectCap: 5.05 }); // 3 + 1 + 1 + 0.08192 > 5.05
  assert.deepStrictEqual([r.decision, r.scope, r.why, r.projectSpendUsd], ['hold', 'project', 'over-project-cap', 5]);
  assert.strictEqual(r.op, 'cap: scope=project spend=5.00 margin=0.08 cap=5.05 why=over-project-cap');
  assert.strictEqual(run(root, 'a', { projectCap: 6 }).decision, 'ok');
});

test('a broken neighbour log does not fail a worker that has a project cap', () => {
  const root = newRoot();
  writeLog(root, 'a', [INIT, result(1.00)]);
  fs.mkdirSync(path.join(sdir(root, 'broken'), 'out.jsonl'), { recursive: true }); // a folder where the log should be
  const r = run(root, 'a', { projectCap: 10 });
  assert.deepStrictEqual([r.decision, r.projectSpendUsd], ['ok', 1]);
});

test('each fail-closed reason holds with scope unknown and cap none', () => {
  const root = newRoot();
  writeLog(root, 'nousage', [INIT, JSON.stringify({ type: 'result', subtype: 'success' })]);
  writeLog(root, 'unpriced', [INIT, result(1, 'no-such-model')]);
  const cases = [
    ['nousage', 'no-usage', {}],
    ['unpriced', 'unpriced-model', {}],
    ['absent', 'unreadable-log', {}],
    ['nousage', 'check-failed', { table: path.join(root, 'no-table.json') }],
  ];
  for (const [label, why, extra] of cases) {
    const r = run(root, label, { workerCap: 5, ...extra });
    assert.deepStrictEqual([r.decision, r.scope, r.why, r.capUsd], ['hold', 'unknown', why, null], why);
    assert.match(r.op, new RegExp(`^cap: scope=unknown spend=\\d+\\.\\d\\d margin=\\d+\\.\\d\\d cap=none why=${why}$`));
  }
});

test('no cap at all is ok with no note and no file written', () => {
  const root = newRoot();
  const r = run(root, 'a', { event: 'UserPromptSubmit' });
  assert.deepStrictEqual([r.decision, r.note], ['ok', null]);
  assert.ok(!fs.existsSync(path.join(root, '.claude')));
});

test('the note text names spend, budget left, the binding cap and elapsed time', () => {
  const root = newRoot();
  writeLog(root, 'a', [INIT, result(1.00)]);
  // worker 20% of 5, project 1/2 of 2: the project cap binds
  const r = run(root, 'a', { event: 'UserPromptSubmit', workerCap: 5, projectCap: 2, elapsed: 3900 });
  assert.strictEqual(r.note, 'Budget: $1.00 spent, $1.00 left (project cap $2.00), 1h05m elapsed');
  const w = run(root, 'a', { event: 'UserPromptSubmit', workerCap: 5, elapsed: 90 });
  assert.strictEqual(w.note, 'Budget: $1.00 spent, $4.00 left (worker cap $5.00), 1m elapsed');
});

test('a user prompt always gets the note; a recheck never gets one or writes one', () => {
  const root = newRoot();
  writeLog(root, 'a', [INIT, result(1.00)]);
  const notes = path.join(sdir(root, 'a'), 'cap-notes.json');
  assert.ok(run(root, 'a', { event: 'UserPromptSubmit', workerCap: 5 }).note);
  assert.ok(run(root, 'a', { event: 'UserPromptSubmit', workerCap: 5 }).note);
  appendLog(root, 'a', [result(1.5)]); // 2.5 of 5: 50%
  const re = run(root, 'a', { event: 'Recheck', workerCap: 5 });
  assert.deepStrictEqual([re.decision, re.note], ['ok', null]);
  assert.ok(!fs.existsSync(notes));
});

test('the three levels fire once each on a tool call and not again', () => {
  const root = newRoot();
  writeLog(root, 'a', [INIT, result(2.00)]);
  const notes = path.join(sdir(root, 'a'), 'cap-notes.json');
  const pre = () => run(root, 'a', { event: 'PreToolUse', workerCap: 5 }).note;
  assert.strictEqual(pre(), null); // 40%
  assert.ok(!fs.existsSync(notes));
  appendLog(root, 'a', [result(0.5)]); // 2.5: 50%
  assert.match(pre(), /^Budget: \$2\.50 spent, \$2\.50 left/);
  assert.strictEqual(pre(), null);
  appendLog(root, 'a', [result(1.5)]); // 4.0: 80%
  assert.match(pre(), /^Budget: \$4\.00 spent/);
  assert.strictEqual(pre(), null);
  appendLog(root, 'a', [result(0.75)]); // 4.75: 95%
  assert.match(pre(), /^Budget: \$4\.75 spent, \$0\.25 left/);
  assert.strictEqual(pre(), null);
  assert.deepStrictEqual(JSON.parse(fs.readFileSync(notes, 'utf8')), { level: 95 });
});

test('the command line prints one JSON line and exits 0 on a hold; a usage error exits 2', () => {
  const root = newRoot();
  writeLog(root, 'a', [INIT, result(4.92)]);
  const ok = spawnSync('node', [CLI, '--root', root, '--label', 'a', '--event', 'PreToolUse', '--worker-cap', '5', '--project-cap', 'none', '--elapsed', '10'], { encoding: 'utf8' });
  assert.strictEqual(ok.status, 0);
  assert.strictEqual(ok.stdout.trim().split('\n').length, 1);
  assert.strictEqual(JSON.parse(ok.stdout).why, 'over-worker-cap');
  const bad = spawnSync('node', [CLI, '--root', root, '--label', '../x', '--event', 'PreToolUse'], { encoding: 'utf8' });
  assert.strictEqual(bad.status, 2);
  assert.strictEqual(bad.stdout, '');
});
