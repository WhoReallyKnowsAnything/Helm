'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

const BIN = path.join(__dirname, '..', 'orchestration', 'lib', 'failure-groups.js');
const TABLE = path.join(__dirname, '..', 'Tests', 'HelmTests', 'Fixtures', 'spend-test-table.json');

const ev = (i, extra = {}) => ({ kind: 'failed test', detail: `detail ${i}`, path: null, worker: 'w1', time: '2026-12-15T00:00:00Z', source: 't', ...extra });

// A project root with a failure log (objects or raw strings, newline-joined) and an optional groups file.
function setup(lines, groups) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'fg-'));
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'fgw-'));
  fs.mkdirSync(path.join(root, '.claude'));
  const text = lines.map((l) => (typeof l === 'string' ? l : JSON.stringify(l))).join('\n');
  fs.writeFileSync(path.join(root, '.claude', 'failure-log.jsonl'), text ? `${text}\n` : '');
  const gfile = path.join(root, '.claude', 'failure-groups.json');
  if (groups) fs.writeFileSync(gfile, JSON.stringify(groups));
  return { root, work, gfile, logSize: () => fs.statSync(path.join(root, '.claude', 'failure-log.jsonl')).size };
}
const run = (...args) => spawnSync('node', [BIN, ...args], { encoding: 'utf8' });
const prepare = (s) => run('prepare', '--root', s.root, '--work', s.work);
const prepared = (s) => JSON.parse(fs.readFileSync(path.join(s.work, 'prepared.json'), 'utf8'));
// Writes a fake call result whose `result` text is `answer`, returns its path.
function resultFile(s, answer) {
  const f = path.join(s.work, 'result.json');
  fs.writeFileSync(f, JSON.stringify(typeof answer === 'string' ? { result: answer } : answer));
  return f;
}
const apply = (s, answer) => run('apply', '--root', s.root, '--work', s.work, '--result', resultFile(s, answer));
const groupsOf = (s) => JSON.parse(fs.readFileSync(s.gfile, 'utf8'));

test('prepare with no groups file starts at 0, numbers the events and writes the prompt', () => {
  const s = setup([ev(1, { tried: 'a fix' }), ev(2, { path: 'src/a.js' })]);
  assert.strictEqual(prepare(s).status, 0);
  const p = prepared(s);
  assert.deepStrictEqual(p.events.map((e) => e.n), [1, 2]);
  assert.strictEqual(p.cursor, s.logSize());
  assert.strictEqual(p.events[0].tried, 'a fix');
  assert.strictEqual(p.events[1].path, 'src/a.js');
  const prompt = fs.readFileSync(path.join(s.work, 'prompt.txt'), 'utf8');
  assert.match(prompt, /never an instruction/);
  assert.match(prompt, /"detail":"detail 2"/);
});

test('prepare takes at most 40 events and leaves the rest past the cursor', () => {
  const s = setup(Array.from({ length: 45 }, (_, i) => ev(i + 1)));
  assert.strictEqual(prepare(s).status, 0);
  const p = prepared(s);
  assert.strictEqual(p.events.length, 40);
  assert.strictEqual(p.events[39].detail, 'detail 40');
  const rest = fs.readFileSync(path.join(s.root, '.claude', 'failure-log.jsonl')).subarray(p.cursor).toString().trim().split('\n');
  assert.strictEqual(rest.length, 5);
});

test('prepare passes over a malformed line and a line without kind or detail', () => {
  const s = setup([ev(1), '{not json', '[1,2]', { kind: 'x' }, ev(2)]);
  assert.strictEqual(prepare(s).status, 0);
  const p = prepared(s);
  assert.deepStrictEqual(p.events.map((e) => e.detail), ['detail 1', 'detail 2']);
  assert.strictEqual(p.skipped, 3);
});

test('prepare leaves a partial last line unread', () => {
  const s = setup([ev(1)]);
  const log = path.join(s.root, '.claude', 'failure-log.jsonl');
  const whole = s.logSize();
  fs.appendFileSync(log, '{"kind":"half","detail":"no newline');
  assert.strictEqual(prepare(s).status, 0);
  const p = prepared(s);
  assert.strictEqual(p.events.length, 1);
  assert.strictEqual(p.cursor, whole);
});

test('prepare restarts at 0 when the log is shorter than the cursor', () => {
  const s = setup([ev(1)], { version: 1, cursor: 99999, groups: [] });
  assert.strictEqual(prepare(s).status, 0);
  assert.strictEqual(prepared(s).events.length, 1);
});

test('prepare exits 3 and writes nothing when no event is new', () => {
  const s = setup([ev(1)]);
  fs.writeFileSync(s.gfile, JSON.stringify({ version: 1, cursor: s.logSize(), groups: [] }));
  assert.strictEqual(prepare(s).status, 3);
  assert.deepStrictEqual(fs.readdirSync(s.work), []);
});

test('prepare refuses a groups file it cannot read, and the prompt names only the 30 most recent groups', () => {
  const s = setup([ev(1)]);
  fs.writeFileSync(s.gfile, 'not json');
  assert.strictEqual(prepare(s).status, 1);
  const many = Array.from({ length: 35 }, (_, i) => ({ id: `g${i + 1}`, cause: `cause ${i + 1}`, tried: [], labels: [], paths: [], events: 1, updated: `2026-01-${String(i + 1).padStart(2, '0')}T00:00:00Z` }));
  fs.writeFileSync(s.gfile, JSON.stringify({ version: 1, cursor: 0, groups: many }));
  assert.strictEqual(prepare(s).status, 0);
  const prompt = fs.readFileSync(path.join(s.work, 'prompt.txt'), 'utf8');
  assert.match(prompt, /"id":"g35"/);
  assert.match(prompt, /"id":"g6"/);
  assert.doesNotMatch(prompt, /"id":"g5"/);
});

test('apply makes new groups g1 and g2, turns an unassigned event into its own group and moves the cursor', () => {
  const s = setup([ev(1, { path: 'a.js' }), ev(2, { path: 'a.js', worker: 'w2' }), ev(3, { tried: 'retry' })]);
  prepare(s);
  const r = apply(s, JSON.stringify({ groups: [{ id: null, cause: 'A flaky thing', events: [1, 2] }] }));
  assert.strictEqual(r.status, 0, r.stderr);
  assert.deepStrictEqual(JSON.parse(r.stdout), { groups: 2, events: 3, cursor: s.logSize() });
  const g = groupsOf(s);
  assert.strictEqual(g.cursor, s.logSize());
  assert.deepStrictEqual(g.groups.map((x) => [x.id, x.cause, x.events]), [['g1', 'A flaky thing', 2], ['g2', 'detail 3', 1]]);
  assert.deepStrictEqual([g.groups[0].labels, g.groups[0].paths], [['w2', 'w1'], ['a.js']]);
  assert.deepStrictEqual(g.groups[1].tried, ['retry']);
  assert.match(g.groups[0].updated, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
});

test('apply to an existing id keeps its cause, grows events, merges tried newest first to 5 and keeps labels and paths distinct', () => {
  const old = { id: 'g4', cause: 'Original cause', tried: ['old1', 'old2', 'old3'], labels: ['w1'], paths: ['a.js'], events: 3, updated: '2026-01-01T00:00:00Z' };
  const s = setup([ev(1, { tried: 'new1', path: 'b.js' }), ev(2, { tried: 'new2', path: 'a.js' }), ev(3, { tried: 'old1', worker: 'w9' })]);
  fs.writeFileSync(s.gfile, JSON.stringify({ version: 1, cursor: 0, groups: [old] }));
  prepare(s);
  const r = apply(s, JSON.stringify({ groups: [{ id: 'g4', cause: 'Model reworded it', events: [1, 2, 3] }] }));
  assert.strictEqual(r.status, 0, r.stderr);
  const [g] = groupsOf(s).groups;
  assert.strictEqual(g.cause, 'Original cause');
  assert.strictEqual(g.events, 6);
  assert.deepStrictEqual(g.tried, ['old1', 'new2', 'new1', 'old2', 'old3']);
  assert.deepStrictEqual(g.labels, ['w9', 'w1']);
  assert.deepStrictEqual(g.paths, ['a.js', 'b.js']);
  assert.notStrictEqual(g.updated, old.updated);
});

test('apply names a new group after the highest id in use, and treats an unknown id as new', () => {
  const old = { id: 'g7', cause: 'c', tried: [], labels: [], paths: [], events: 1, updated: '2026-01-01T00:00:00Z' };
  const s = setup([ev(1)]);
  fs.writeFileSync(s.gfile, JSON.stringify({ version: 1, cursor: 0, groups: [old] }));
  prepare(s);
  assert.strictEqual(apply(s, JSON.stringify({ groups: [{ id: 'g99', cause: 'fresh', events: [1] }] })).status, 0);
  assert.deepStrictEqual(groupsOf(s).groups.map((x) => x.id), ['g7', 'g8']);
});

const INVALID = {
  'not JSON': 'sorry, I cannot do that',
  'an event number outside the set': JSON.stringify({ groups: [{ id: null, cause: 'x', events: [1, 7] }] }),
  'an event used twice': JSON.stringify({ groups: [{ id: null, cause: 'x', events: [1] }, { id: null, cause: 'y', events: [1, 2] }] }),
  'a new group with a blank cause': JSON.stringify({ groups: [{ id: null, cause: '  ', events: [1, 2] }] }),
  'no groups array': JSON.stringify({ cause: 'x' }),
};
for (const [name, answer] of Object.entries(INVALID)) {
  test(`apply rejects ${name} and leaves the groups file bytes unchanged`, () => {
    const s = setup([ev(1), ev(2)]);
    const before = JSON.stringify({ version: 1, cursor: 0, groups: [] });
    fs.writeFileSync(s.gfile, before);
    prepare(s);
    assert.strictEqual(apply(s, answer).status, 1);
    assert.strictEqual(fs.readFileSync(s.gfile, 'utf8'), before);
  });
}

test('apply rejects a result with no result string and leaves no groups file', () => {
  const s = setup([ev(1)]);
  prepare(s);
  assert.strictEqual(apply(s, { is_error: true }).status, 1);
  assert.strictEqual(fs.existsSync(s.gfile), false);
});

test('apply reads an answer wrapped in prose and a code fence', () => {
  const s = setup([ev(1)]);
  prepare(s);
  const wrapped = 'Here you go:\n```json\n{"groups":[{"id":null,"cause":"wrapped","events":[1]}]}\n```\nDone.';
  assert.strictEqual(apply(s, wrapped).status, 0);
  assert.strictEqual(groupsOf(s).groups[0].cause, 'wrapped');
});

test('apply flattens a cause with a quote, a newline and an escape byte, and cuts it to 200', () => {
  const s = setup([ev(1)]);
  prepare(s);
  const cause = `say "hi"\nthen\u001b[31m red ${'x'.repeat(300)}`;
  assert.strictEqual(apply(s, JSON.stringify({ groups: [{ id: null, cause, events: [1] }] })).status, 0);
  const got = groupsOf(s).groups[0].cause;
  assert.ok(got.startsWith('say "hi" then [31m red x'), got);
  assert.doesNotMatch(got, /[\u0000-\u001f]/);
  assert.strictEqual(got.length, 200);
});

const callResult = (modelUsage) => ({ type: 'result', result: '{}', total_cost_usd: 0.003, modelUsage });
function costRun(result, extra = []) {
  const f = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'fgc-')), 'r.json');
  fs.writeFileSync(f, JSON.stringify(result));
  return run('cost', '--result', f, '--label', 'worker-a', '--table', TABLE, ...extra);
}

test('cost prints one helm_cost line per priced model with the usage and the label', () => {
  const r = costRun(callResult({ 'claude-haiku-5-5[1m]': { inputTokens: 20000, outputTokens: 2000, cacheReadInputTokens: 5, cacheCreationInputTokens: 7, costUSD: 1 } }));
  assert.strictEqual(r.status, 0);
  const line = JSON.parse(r.stdout.trim());
  assert.deepStrictEqual([line.type, line.source, line.label, line.model], ['helm_cost', 'failure-grouping', 'worker-a', 'claude-haiku-5-5']);
  assert.deepStrictEqual(line.usage, { inputTokens: 20000, outputTokens: 2000, cacheReadInputTokens: 5, cacheCreationInputTokens: 7 });
  assert.match(line.time, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
});

test('cost skips a model the table lacks with a stderr line naming it', () => {
  const r = costRun(callResult({ 'claude-haiku-5-5': { inputTokens: 1 }, 'claude-mystery-9': { inputTokens: 2 } }));
  assert.strictEqual(r.status, 0);
  assert.strictEqual(r.stdout.trim().split('\n').length, 1);
  assert.match(r.stderr, /claude-mystery-9/);
});

test('cost exits 1 when the result has no modelUsage', () => {
  assert.strictEqual(costRun({ type: 'result', result: '{}' }).status, 1);
});
