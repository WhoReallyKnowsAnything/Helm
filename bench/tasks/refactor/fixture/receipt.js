'use strict';

function fmt(cents, symbol = '$') {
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

function renderReceipt(paidCents, changeCents) {
  return `PAID ${fmt(paidCents)} / CHANGE ${fmt(changeCents)}`;
}

module.exports = { renderReceipt };
