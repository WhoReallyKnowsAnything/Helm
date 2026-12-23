'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { parseLine, readEvents } = require('../orchestration/lib/out-log-events.js');

const FIX = path.join(__dirname, '..', 'Tests', 'HelmTests', 'Fixtures');
const scratch = () => fs.mkdtempSync(path.join(os.tmpdir(), 'oleve-'));

test('parses the four kinds spend reads', () => {
  const lines = fs.readFileSync(path.join(FIX, 'spend-in-turn.jsonl'), 'utf8').split('\n').filter(Boolean);
  assert.deepStrictEqual(lines.map((l) => parseLine(l).kind), [
    'init', 'message_start', 'message_delta', 'result', 'message_start', 'message_delta', 'message_start', 'message_delta',
  ]);
  assert.strictEqual(parseLine(lines[2]).obj.event.usage.output_tokens, 100);
});

test('parses a helm_cost line, and gives null when it has no model or no usage object', () => {
  const lines = fs.readFileSync(path.join(FIX, 'spend-helm-cost.jsonl'), 'utf8').split('\n').filter(Boolean);
  const cost = parseLine(lines[2]);
  assert.deepStrictEqual([cost.kind, cost.obj.model, cost.obj.usage.inputTokens, cost.obj.label], ['helm_cost', 'claude-haiku-5-5', 20000, 'worker-a']);
  for (const bad of [
    '{"type":"helm_cost","source":"failure-grouping","model":"claude-haiku-5-5"}',
    '{"type":"helm_cost","source":"failure-grouping","model":"claude-haiku-5-5","usage":7}',
    '{"type":"helm_cost","source":"failure-grouping","usage":{"inputTokens":1}}',
    '{"type":"helm_cost","model":"claude-haiku-5-5","usage":{"inputTokens":1}}',
    '{"type":"helm_cost","source":"other","model":"claude-haiku-5-5","usage":{"inputTokens":1}}',
    '{"type":"assistant","note":"\\"type\\":\\"helm_cost\\"","message":{"type":"helm_cost"}}',
  ]) assert.strictEqual(parseLine(bad), null, bad);
});

test('skips other lines and never throws on junk', () => {
  const assistant = '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"hi"}]}}';
  const quoted = '{"type":"user","message":{"content":"the text \\"type\\":\\"result\\" inside a prompt"}}';
  // the substring is really there, but the line is not that kind
  const wrongType = '{"type":"assistant","nested":{"type":"result"},"e":{"type":"message_delta"}}';
  for (const l of [assistant, quoted, wrongType, '', '{"type":"result"', 'not json "type":"result"']) {
    assert.strictEqual(parseLine(l), null, l);
  }
});

const said = (l) => parseLine(l, { text: true });
const line = (o) => JSON.stringify(o);

test('with text asked for, gives the text of user, assistant and result lines', () => {
  for (const [l, role, text] of [
    [line({ type: 'user', message: { role: 'user', content: 'do it' } }), 'user', 'do it'],
    [line({ type: 'user', message: { content: [{ type: 'text', text: 'a' }, { type: 'text', text: 'b' }] } }), 'user', 'a\nb'],
    [line({ type: 'assistant', message: { content: [{ type: 'thinking', thinking: 'hm' }, { type: 'text', text: 'done' }] } }), 'assistant', 'done'],
    [line({ type: 'result', result: 'all done' }), 'result', 'all done'],
    [line({ type: 'user', message: { content: [{ type: 'tool_result', content: 'SECRET' }, { type: 'text', text: 'and this' }] } }), 'user', 'and this'],
  ]) assert.deepStrictEqual(said(l), { kind: 'text', role, text }, l);
});

test('with text asked for, every other line gives null', () => {
  for (const l of [
    line({ type: 'user', message: { content: [{ type: 'tool_result', content: [{ type: 'text', text: 'body' }] }] } }),
    line({ type: 'assistant', message: { content: [{ type: 'tool_use', name: 'Bash', input: { command: 'ls' } }] } }),
    line({ type: 'assistant', message: { content: [{ type: 'thinking', thinking: 'hm' }] } }),
    line({ type: 'stream_event', event: { type: 'content_block_delta', delta: { type: 'text_delta', text: 'par' } } }),
    line({ type: 'system', subtype: 'init', model: 'm' }),
    line({ type: 'result', subtype: 'error_max_turns' }),
    '{"type":"user","message":',
    'null',
    '',
  ]) assert.strictEqual(said(l), null, l);
});

test('with text asked for, sub-agent lines and injected messages give null', () => {
  const note = '<task-notification>\n<summary>Done</summary>\n</task-notification>';
  for (const l of [
    line({ type: 'user', parent_tool_use_id: 'toolu_1', message: { content: [{ type: 'text', text: 'brief' }] } }),
    line({ type: 'assistant', parent_tool_use_id: 'toolu_1', message: { content: [{ type: 'text', text: 'sub' }] } }),
    line({ type: 'user', isSynthetic: true, isReplay: true, message: { content: 'skill body' } }),
    line({ type: 'user', isReplay: true, message: { content: note } }),
  ]) assert.strictEqual(said(l), null, l);
  // the shapes real typed input arrives in stay
  for (const text of ['hi', 'what is <task-notification> for?']) {
    const l = line({ type: 'user', isReplay: true, parent_tool_use_id: null, message: { content: text } });
    assert.strictEqual(said(l).text, text, l);
  }
});

test('text is off unless asked for, in the parser and the reader', () => {
  const result = line({ type: 'result', result: 'r' });
  const user = line({ type: 'user', message: { content: 'u' } });
  assert.strictEqual(parseLine(user), null);
  assert.strictEqual(parseLine(result).kind, 'result');
  const f = path.join(scratch(), 'out.jsonl');
  fs.writeFileSync(f, user + '\n' + result + '\n');
  assert.deepStrictEqual(readEvents(f).events.map((e) => e.kind), ['result']);
  assert.deepStrictEqual(readEvents(f, 0, 0, { text: true }).events.map((e) => e.role), ['user', 'result']);
});

test('a partial last line stays unread until its newline arrives', () => {
  const f = path.join(scratch(), 'out.jsonl');
  const line = fs.readFileSync(path.join(FIX, 'spend-in-turn.jsonl'), 'utf8').split('\n')[3];
  fs.writeFileSync(f, line.slice(0, 40));
  const a = readEvents(f, 0);
  assert.deepStrictEqual([a.events.length, a.offset, a.reset], [0, 0, false]);
  fs.appendFileSync(f, line.slice(40) + '\n');
  const b = readEvents(f, a.offset, a.ino);
  assert.deepStrictEqual([b.events.length, b.events[0].kind, b.offset], [1, 'result', Buffer.byteLength(line) + 1]);
  assert.strictEqual(readEvents(f, b.offset, b.ino).events.length, 0);
});

test('a file shorter than the offset, or a new file, sets reset and reads from 0', () => {
  const dir = scratch();
  const f = path.join(dir, 'out.jsonl');
  const init = '{"type":"system","subtype":"init","model":"m"}\n';
  fs.writeFileSync(f, init + init);
  const a = readEvents(f, 0);
  assert.strictEqual(a.events.length, 2);
  fs.writeFileSync(f, init);
  const b = readEvents(f, a.offset, a.ino);
  assert.deepStrictEqual([b.reset, b.events.length, b.offset], [true, 1, init.length]);
  // replaced by a longer file at the same path: size alone would miss it
  const g = path.join(dir, 'other.jsonl');
  fs.writeFileSync(g, init + init + init);
  fs.renameSync(g, f);
  const c = readEvents(f, b.offset, b.ino);
  assert.deepStrictEqual([c.reset, c.events.length], [true, 3]);
});

test('a missing file is an error value, an empty file is not', () => {
  const dir = scratch();
  assert.strictEqual(readEvents(path.join(dir, 'gone.jsonl'), 0).error, 'ENOENT');
  const f = path.join(dir, 'empty.jsonl');
  fs.writeFileSync(f, '');
  const r = readEvents(f, 0);
  assert.strictEqual(r.error, undefined);
  assert.deepStrictEqual([r.events.length, r.offset], [0, 0]);
});

test('lines longer than one read chunk come through whole', () => {
  const f = path.join(scratch(), 'big.jsonl');
  const big = '{"type":"system","subtype":"init","model":"m","pad":"' + 'x'.repeat(3 * 1024 * 1024) + '"}\n';
  fs.writeFileSync(f, big + big);
  const r = readEvents(f, 0);
  assert.deepStrictEqual([r.events.length, r.offset], [2, Buffer.byteLength(big) * 2]);
});
