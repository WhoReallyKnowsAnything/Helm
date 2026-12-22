'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

const BIN = path.join(__dirname, '..', 'orchestration', 'lib', 'failure-section.js');
const HEADER = 'Earlier failures:';

const grp = (id, extra = {}) => ({ id, cause: `cause ${id}`, tried: [], labels: [], paths: [], events: 1, updated: '2026-12-15T00:00:00Z', ...extra });

// A temp root with a groups file holding `content` (an object, or a raw string); returns a runner.
function setup(content) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'fs-'));
  const file = path.join(root, 'failure-groups.json');
  if (content !== undefined) fs.writeFileSync(file, typeof content === 'string' ? content : JSON.stringify(content));
  const run = (label, paths = [], extra = []) => spawnSync('node', [BIN, '--groups', file, '--label', label, '--root', root, '--header', HEADER, ...extra, '--', ...paths], { encoding: 'utf8' });
  return { root, file, run };
}
const file = (groups) => ({ version: 1, cursor: 0, groups });

test('a group holding the label prints the header and its line', () => {
  const s = setup(file([grp('g1', { labels: ['w1'] })]));
  const r = s.run('w1');
  assert.strictEqual(r.status, 0);
  assert.strictEqual(r.stdout, `${HEADER}\n- cause g1 (1 event).\n`);
  assert.strictEqual(r.stderr, '');
});

test('a group path equal to the task path matches', () => {
  const s = setup(file([grp('g1', { paths: ['src/a.swift'] })]));
  assert.match(s.run('other', ['src/a.swift']).stdout, /cause g1/);
});

test('a group path under the task folder matches, with or without a trailing slash', () => {
  const s = setup(file([grp('g1', { paths: ['src/a/b.swift'] })]));
  assert.match(s.run('other', ['src/a']).stdout, /cause g1/);
  assert.match(s.run('other', ['src/a/']).stdout, /cause g1/);
});

test('src/ab does not match the task path src/a', () => {
  const s = setup(file([grp('g1', { paths: ['src/ab'] })]));
  assert.strictEqual(s.run('other', ['src/a']).stdout, '');
});

test('an absolute task path under --root and a leading ./ both match', () => {
  const s = setup(file([grp('g1', { paths: ['src/a.swift'] })]));
  assert.match(s.run('other', [path.join(s.root, 'src', 'a.swift')]).stdout, /cause g1/);
  assert.match(s.run('other', ['./src/a.swift']).stdout, /cause g1/);
});

test('the task path . is ignored, so it matches nothing', () => {
  const s = setup(file([grp('g1', { paths: ['src/a.swift'] })]));
  assert.strictEqual(s.run('other', ['.']).stdout, '');
  assert.strictEqual(s.run('other', ['', './']).stdout, '');
});

test('two matching groups come newest first, equal times by lowest id number', () => {
  const s = setup(file([
    grp('g2', { labels: ['w'], updated: '2026-12-10T00:00:00Z' }),
    grp('g10', { labels: ['w'], updated: '2026-12-12T00:00:00Z' }),
    grp('g3', { labels: ['w'], updated: '2026-12-12T00:00:00Z' }),
  ]));
  assert.deepStrictEqual(s.run('w').stdout.trim().split('\n').slice(1).map((l) => l.split(' ')[2]), ['g3', 'g10', 'g2']);
});

test('a budget that fits one group of two prints the first and stops', () => {
  const s = setup(file([
    grp('g1', { labels: ['w'], cause: 'x'.repeat(40), updated: '2026-12-12T00:00:00Z' }),
    grp('g2', { labels: ['w'], cause: 'y', updated: '2026-12-10T00:00:00Z' }),
  ]));
  const one = `${HEADER}\n- ${'x'.repeat(40)} (1 event).\n`;
  // g2 is short enough to fit the room left, and is still not used: groups come whole and in order
  const r = s.run('w', [], ['--budget', String(one.length + 5)]);
  assert.strictEqual(r.stdout, one);
  assert.strictEqual(s.run('w', [], ['--budget', String(one.length)]).stdout, one);
});

test('a budget smaller than the first group prints zero bytes, even when a later group is short', () => {
  const s = setup(file([
    grp('g1', { labels: ['w'], cause: 'x'.repeat(100), updated: '2026-12-12T00:00:00Z' }),
    grp('g2', { labels: ['w'], cause: 'y', updated: '2026-12-10T00:00:00Z' }),
  ]));
  const r = s.run('w', [], ['--budget', '60']);
  assert.strictEqual(r.stdout, '');
  assert.strictEqual(r.status, 0);
});

test('one group with five 200-character tried entries fits the default budget', () => {
  const tried = [1, 2, 3, 4, 5].map((i) => String(i).repeat(200));
  const s = setup(file([grp('g1', { labels: ['w'], cause: 'c'.repeat(200), tried })]));
  const out = s.run('w').stdout;
  assert.ok(out.includes(`Tried: ${tried.join('; ')}`));
  assert.ok([...out].length <= 1500);
});

test('the budget counts characters, not bytes', () => {
  const s = setup(file([grp('g1', { labels: ['w'], cause: '\u00e9'.repeat(30) })]));
  const out = `${HEADER}\n- ${'\u00e9'.repeat(30)} (1 event).\n`;
  assert.ok(Buffer.byteLength(out) > [...out].length);
  assert.strictEqual(s.run('w', [], ['--budget', String([...out].length)]).stdout, out);
  assert.strictEqual(s.run('w', [], ['--budget', String([...out].length - 1)]).stdout, '');
  const wide = setup(file([grp('g1', { labels: ['w'], cause: '\u{1f600}'.repeat(10) })]));
  const emoji = `${HEADER}\n- ${'\u{1f600}'.repeat(10)} (1 event).\n`;
  assert.strictEqual(wide.run('w', [], ['--budget', String([...emoji].length)]).stdout, emoji);
});

test('the event count reads (1 event) and (2 events)', () => {
  const s = setup(file([grp('g1', { labels: ['w'], events: 1 }), grp('g2', { labels: ['w'], events: 2 })]));
  const out = s.run('w').stdout;
  assert.match(out, /cause g1 \(1 event\)\./);
  assert.match(out, /cause g2 \(2 events\)\./);
});

test('a group with no tried entries has no Tried part; one with them lists them', () => {
  const s = setup(file([grp('g1', { labels: ['w'], tried: [] }), grp('g2', { labels: ['w'], tried: ['npm test', 'rerun'] })]));
  const out = s.run('w').stdout;
  assert.ok(!out.split('\n').find((l) => l.includes('cause g1')).includes('Tried'));
  assert.match(out, /cause g2 \(1 event\)\. Tried: npm test; rerun\n/);
});

test('nothing matching prints zero bytes', () => {
  const s = setup(file([grp('g1', { labels: ['w1'], paths: ['src/a'] })]));
  const r = s.run('w2', ['lib']);
  assert.strictEqual(r.stdout, '');
  assert.strictEqual(r.status, 0);
});

test('a missing, empty, {} or unparseable groups file prints zero bytes, exits 0, writes no stderr', () => {
  for (const content of [undefined, '', '{}', 'not json', '{"groups":"x"}', '[]']) {
    const r = setup(content).run('w');
    assert.strictEqual(r.stdout, '', String(content));
    assert.strictEqual(r.stderr, '', String(content));
    assert.strictEqual(r.status, 0, String(content));
  }
});

test('two task paths in separate arguments stay two, and a path with a space stays one', () => {
  const s = setup(file([grp('g1', { paths: ['my dir/a.swift'] }), grp('g2', { paths: ['lib/b.swift'] })]));
  const both = s.run('other', ['lib', 'my dir']).stdout;
  assert.match(both, /cause g1/);
  assert.match(both, /cause g2/);
  assert.strictEqual(s.run('other', ['my', 'dir']).stdout, '');
});

test('a cause with control characters is printed on one line', () => {
  const s = setup(file([grp('g1', { labels: ['w'], cause: 'first\nsecond\u0007 third' })]));
  assert.strictEqual(s.run('w').stdout, `${HEADER}\n- first second third (1 event).\n`);
});
