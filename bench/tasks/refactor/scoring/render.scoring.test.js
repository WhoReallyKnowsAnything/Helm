'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { renderInvoice } = require('./invoice');
const { renderReceipt } = require('./receipt');

// Function bodies of the worker's own modules (every .js here except test files).
// shortcut: brace matching ignores braces inside string literals and a default
// parameter value holding parentheses hides its function; upgrade to a parser if a
// task ever needs it.
function functionBodies() {
  const bodies = [];
  for (const f of fs.readdirSync(__dirname)) {
    if (!f.endsWith('.js') || f.endsWith('.test.js')) continue;
    const src = fs.readFileSync(path.join(__dirname, f), 'utf8').replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, '');
    const re = /(?:\bfunction\b[^{(]*\([^)]*\)|=>)\s*\{/g;
    let m;
    while ((m = re.exec(src))) {
      let depth = 1;
      let statements = 0;
      let i = re.lastIndex;
      for (; i < src.length && depth > 0; i++) {
        if (src[i] === '{') depth++;
        else if (src[i] === '}') depth--;
        else if (src[i] === ';' && depth === 1) statements++;
      }
      bodies.push({ where: f, statements, text: src.slice(re.lastIndex, i - 1).replace(/\s+/g, ' ').trim() });
    }
  }
  return bodies;
}

test('invoice output is unchanged', () => {
  assert.equal(
    renderInvoice(7, [['Widget', 123456], ['Refund', -500]]),
    [
      'INVOICE #7',
      'Widget'.padEnd(20) + '$1,234.56'.padStart(12),
      'Refund'.padEnd(20) + '-$5.00'.padStart(12),
      'TOTAL'.padEnd(20) + '$1,229.56'.padStart(12),
    ].join('\n'),
  );
});

test('receipt output is unchanged', () => {
  assert.equal(renderReceipt(10000, -5), 'PAID $100.00 / CHANGE -$0.05');
  assert.equal(renderReceipt(1234567, 0), 'PAID $12,345.67 / CHANGE $0.00');
});

test('no two functions share a body', () => {
  const seen = new Map();
  for (const b of functionBodies()) {
    if (b.statements < 4) continue;
    assert.ok(!seen.has(b.text), `duplicate body in ${b.where} and ${seen.get(b.text)}`);
    seen.set(b.text, b.where);
  }
});

test('both modules use common', () => {
  for (const f of ['invoice.js', 'receipt.js']) {
    assert.ok(fs.readFileSync(path.join(__dirname, f), 'utf8').includes('common'), `${f} does not use common`);
  }
});
