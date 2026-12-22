'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { cartTotal, lineTotal } = require('./cart');

test('cart without a coupon', () => {
  assert.equal(cartTotal([]), 0);
  assert.equal(cartTotal([[1000, 2], [250, 1]]), 2250);
});

test('cart with a coupon', () => {
  assert.equal(cartTotal([[1000, 2]], 25), 1500);
  assert.equal(cartTotal([[1005, 3]], 10), 2715);
  assert.equal(cartTotal([[1000, 2]], 100), 0);
  assert.equal(cartTotal([[1000, 2]], 0), 2000);
});

test('coupon applies to every line', () => {
  assert.equal(cartTotal([[1000, 1], [500, 2]], 20), 1600);
});

test('line total rounds each unit before multiplying', () => {
  assert.equal(lineTotal(1005, 2, 10), 1810);
});
