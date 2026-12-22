'use strict';

const SCALE = 100000; // 100 percent, in thousandths of a percent

/**
 * Return `priceCents` reduced by `percent` (0-100), rounded to the nearest
 * cent, halves rounding up. `percent` has at most three decimal places.
 */
function applyDiscount(priceCents, percent) {
  // integer arithmetic throughout: exact on halves, where floats drift
  const keptThousandths = SCALE - Math.round(percent * 1000);
  const n = priceCents * keptThousandths + SCALE / 2;
  return (n - (n % SCALE)) / SCALE;
}

module.exports = { applyDiscount };
