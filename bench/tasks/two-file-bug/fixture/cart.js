'use strict';
const { applyDiscount } = require('./prices');

function lineTotal(unitCents, qty, percentOff = 0) {
  return applyDiscount(unitCents, percentOff) * qty;
}

/**
 * `lines` is an array of [unitCents, qty]. `coupon` is a percent off as a
 * number 0-100, or null/undefined. Returns the total in cents.
 */
function cartTotal(lines, coupon = null) {
  const pct = (coupon || 0) / 100;
  return lines.reduce((sum, [unit, qty]) => sum + lineTotal(unit, qty, pct), 0);
}

module.exports = { lineTotal, cartTotal };
