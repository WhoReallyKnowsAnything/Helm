'use strict';

/**
 * Return the items on `page` (1-based) with `size` items per page.
 * Out-of-range pages return an empty array.
 */
function paginate(items, page, size) {
  const start = page * size;
  return Array.from(items).slice(start, start + size);
}

/** Number of pages needed for `total` items at `size` per page. */
function pageCount(total, size) {
  return Math.floor(total / size);
}

module.exports = { paginate, pageCount };
