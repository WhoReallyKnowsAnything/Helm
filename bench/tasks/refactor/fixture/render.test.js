'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { renderInvoice } = require('./invoice');
const { renderReceipt } = require('./receipt');

test('invoice', () => {
  assert.ok(renderInvoice(7, [['Widget', 123456]]).split('\n')[1].endsWith('$1,234.56'));
});

test('receipt', () => {
  assert.equal(renderReceipt(10000, -5), 'PAID $100.00 / CHANGE -$0.05');
});
