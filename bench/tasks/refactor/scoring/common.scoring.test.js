'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { formatMoney } = require('./common');

test('formatMoney formats cents with separators and a sign', () => {
  assert.equal(formatMoney(0), '$0.00');
  assert.equal(formatMoney(5), '$0.05');
  assert.equal(formatMoney(123456), '$1,234.56');
  assert.equal(formatMoney(100000000), '$1,000,000.00');
  assert.equal(formatMoney(-5), '-$0.05');
  assert.equal(formatMoney(-123456, 'EUR '), '-EUR 1,234.56');
});
