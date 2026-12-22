'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { paginate } = require('./paging');

test('first page', () => {
  assert.deepEqual(paginate([1, 2, 3, 4, 5], 1, 2), [1, 2]);
});

test('last partial page', () => {
  assert.deepEqual(paginate([1, 2, 3, 4, 5], 3, 2), [5]);
});
