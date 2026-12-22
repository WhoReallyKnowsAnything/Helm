'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { wrapWords } = require('./textutil');

test('basic wrap', () => {
  assert.deepEqual(wrapWords('aaa bbb ccc', 7), ['aaa bbb', 'ccc']);
});
