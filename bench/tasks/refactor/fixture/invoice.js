'use strict';

function money(cents, symbol = '$') {
  const sign = cents < 0 ? '-' : '';
  cents = Math.abs(cents);
  const whole = Math.floor(cents / 100);
  const frac = cents % 100;
  const parts = [];
  let s = String(whole);
  while (s.length > 3) {
    parts.unshift(s.slice(-3));
    s = s.slice(0, -3);
  }
  parts.unshift(s);
  return `${sign}${symbol}${parts.join(',')}.${String(frac).padStart(2, '0')}`;
}

function renderInvoice(number, lines) {
  const out = [`INVOICE #${number}`];
  let total = 0;
  for (const [name, cents] of lines) {
    out.push(name.padEnd(20) + money(cents).padStart(12));
    total += cents;
  }
  out.push('TOTAL'.padEnd(20) + money(total).padStart(12));
  return out.join('\n');
}

module.exports = { renderInvoice };
