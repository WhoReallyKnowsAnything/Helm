'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { paginate, pageCount } = require('./paging');

const ITEMS = [1, 2, 3, 4, 5, 6, 7];

test('pages are 1-based and in order', () => {
  assert.deepEqual(paginate(ITEMS, 1, 3), [1, 2, 3]);
  assert.deepEqual(paginate(ITEMS, 2, 3), [4, 5, 6]);
  assert.deepEqual(paginate(ITEMS, 3, 3), [7]);
});

test('out-of-range and non-positive pages give an empty array', () => {
  assert.deepEqual(paginate(ITEMS, 4, 3), []);
  assert.deepEqual(paginate(ITEMS, 0, 3), []);
  assert.deepEqual(paginate(ITEMS, -1, 3), []);
});

test('empty list gives an empty array', () => {
  assert.deepEqual(paginate([], 1, 3), []);
});

test('exact fit', () => {
  assert.deepEqual(paginate([1, 2, 3, 4], 2, 2), [3, 4]);
});

test('result is an array', () => {
  assert.ok(Array.isArray(paginate([1, 2, 3], 1, 2)));
});

test('page count rounds up, zero items give zero pages', () => {
  assert.equal(pageCount(7, 3), 3);
  assert.equal(pageCount(6, 3), 2);
  assert.equal(pageCount(1, 3), 1);
  assert.equal(pageCount(0, 3), 0);
});
