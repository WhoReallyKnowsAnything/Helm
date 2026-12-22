'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { cartTotal } = require('./cart');

test('no coupon', () => {
  assert.equal(cartTotal([[1000, 2], [250, 1]]), 2250);
});

test('coupon rounding', () => {
  // 10% off 1005 = 904.5 -> 905 (half up); x3 = 2715
  assert.equal(cartTotal([[1005, 3]], 10), 2715);
});
