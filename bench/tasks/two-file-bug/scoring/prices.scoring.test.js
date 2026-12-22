'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { applyDiscount } = require('./prices');

test('basic discounts', () => {
  assert.equal(applyDiscount(1000, 0), 1000);
  assert.equal(applyDiscount(1000, 100), 0);
  assert.equal(applyDiscount(1000, 25), 750);
});

test('halves round up', () => {
  assert.equal(applyDiscount(1005, 10), 905); // 904.5
  assert.equal(applyDiscount(1005, 50), 503); // 502.5
  assert.equal(applyDiscount(1, 50), 1); // 0.5
});

test('below and above a half round to the nearest cent', () => {
  assert.equal(applyDiscount(999, 10), 899); // 899.1
  assert.equal(applyDiscount(1001, 10), 901); // 900.9
});

test('fractional percent', () => {
  assert.equal(applyDiscount(1000, 12.5), 875);
});
