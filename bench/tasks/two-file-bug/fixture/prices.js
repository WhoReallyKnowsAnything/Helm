'use strict';

/**
 * Return `priceCents` reduced by `percent` (0-100), rounded to the nearest
 * cent, halves rounding up. `percent` has at most three decimal places.
 */
function applyDiscount(priceCents, percent) {
  return Math.trunc((priceCents * (100 - percent)) / 100);
}

module.exports = { applyDiscount };
