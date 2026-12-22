'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { wrapWords } = require('./textutil');

test('basic wrap', () => {
  assert.deepEqual(wrapWords('aaa bbb ccc', 7), ['aaa bbb', 'ccc']);
});

test('a word that exactly fits stays on the line', () => {
  assert.deepEqual(wrapWords('aaa bbb', 7), ['aaa bbb']);
  assert.deepEqual(wrapWords('aaa bbb', 6), ['aaa', 'bbb']);
});

test('a word longer than the width sits alone and is not split', () => {
  assert.deepEqual(wrapWords('hi extraordinarily ok', 5), ['hi', 'extraordinarily', 'ok']);
});

test('whitespace runs collapse and the ends are ignored', () => {
  assert.deepEqual(wrapWords('  a \t b\n\nc  ', 10), ['a b c']);
});

test('empty or whitespace-only text gives an empty array', () => {
  assert.deepEqual(wrapWords('', 5), []);
  assert.deepEqual(wrapWords(' \n\t ', 5), []);
});

test('width below 1 throws a RangeError', () => {
  assert.throws(() => wrapWords('a', 0), RangeError);
  assert.throws(() => wrapWords('a', -3), RangeError);
});

test('width one puts each word on its own line', () => {
  assert.deepEqual(wrapWords('a b c', 1), ['a', 'b', 'c']);
});

test('many lines, none longer than the width', () => {
  const out = wrapWords('the quick brown fox jumps over the lazy dog', 10);
  assert.deepEqual(out, ['the quick', 'brown fox', 'jumps over', 'the lazy', 'dog']);
  assert.ok(out.every((line) => line.length <= 10));
});
