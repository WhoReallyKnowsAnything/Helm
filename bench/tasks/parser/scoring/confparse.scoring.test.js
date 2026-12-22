'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { parse } = require('./confparse');

function err(text, n) {
  assert.throws(
    () => parse(text),
    (e) => e instanceof SyntaxError && e.message.startsWith(`line ${n}:`),
    `expected a SyntaxError starting 'line ${n}:' for ${JSON.stringify(text)}`,
  );
}

test('basic keys and the global section', () => {
  assert.deepEqual(parse('a = 1\nb = two'), { '': { a: '1', b: 'two' } });
  assert.deepEqual(parse('g=1\n[s]\nk=2'), { '': { g: '1' }, s: { k: '2' } });
});

test('sections merge when reopened', () => {
  assert.deepEqual(parse('[x]\na=1\n[y]\nb=2\n[x]\nc=3'), { x: { a: '1', c: '3' }, y: { b: '2' } });
});

test('empty section and empty input', () => {
  assert.deepEqual(parse('[s]'), { s: {} });
  assert.deepEqual(parse(''), {});
  assert.deepEqual(parse('\n  \n# c\n'), {});
});

test('split at the first equals only', () => {
  assert.deepEqual(parse('u = a=b=c'), { '': { u: 'a=b=c' } });
});

test('whitespace is stripped', () => {
  assert.deepEqual(parse('  [ sec ]  \n  k  =   v w   '), { sec: { k: 'v w' } });
});

test('comments are whole lines only', () => {
  assert.deepEqual(parse('# hi\n  ; there\na = 1 # not a comment'), { '': { a: '1 # not a comment' } });
});

test('empty value is the empty string', () => {
  assert.deepEqual(parse('a =\nb='), { '': { a: '', b: '' } });
});

test('quoted values', () => {
  assert.deepEqual(parse('a = "  x y  "'), { '': { a: '  x y  ' } });
  assert.deepEqual(parse('a = "l1\\nl2\\t\\"q\\" \\\\ end"'), { '': { a: 'l1\nl2\t"q" \\ end' } });
  assert.deepEqual(parse('a = ""'), { '': { a: '' } });
  assert.deepEqual(parse('a = "x"   '), { '': { a: 'x' } });
  assert.deepEqual(parse('a = "p=q # r"'), { '': { a: 'p=q # r' } });
});

test('line continuation', () => {
  assert.deepEqual(parse('a = one \\\n   two\\\nthree\nb=1'), { '': { a: 'one twothree', b: '1' } });
});

test('duplicate keys become arrays', () => {
  assert.deepEqual(parse('k=1\nk=2\nk=3\nz=9'), { '': { k: ['1', '2', '3'], z: '9' } });
  assert.deepEqual(parse('[a]\nk=1\n[b]\nk=2'), { a: { k: '1' }, b: { k: '2' } });
});

test('CRLF line endings', () => {
  assert.deepEqual(parse('a=1\r\n[s]\r\nb=2\r\n'), { '': { a: '1' }, s: { b: '2' } });
});

test('errors carry the line number', () => {
  err('a=1\nnonsense', 2);
  err('\n\n= v', 3);
  err('a=1\n[open', 2);
  err('[]', 1);
  err('x=1\ny = "abc', 2);
  err('# c\n\nz = "a" b', 3);
});

test('errors after a continuation count physical lines', () => {
  err('a = x\\\ny\n\nbad', 4);
});
