'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { parse } = require('./confparse');

test('simple', () => {
  assert.deepEqual(parse('a = 1\nb = two'), { '': { a: '1', b: 'two' } });
});
