'use strict';
const { formatMoney } = require('./common');

function renderInvoice(number, lines) {
  const out = [`INVOICE #${number}`];
  let total = 0;
  for (const [name, cents] of lines) {
    out.push(name.padEnd(20) + formatMoney(cents).padStart(12));
    total += cents;
  }
  out.push('TOTAL'.padEnd(20) + formatMoney(total).padStart(12));
  return out.join('\n');
}

module.exports = { renderInvoice };
