'use strict';

/**
 * Return the items on `page` (1-based) with `size` items per page.
 * Out-of-range pages return an empty array.
 */
function paginate(items, page, size) {
  if (page < 1) return [];
  const start = (page - 1) * size;
  return Array.from(items).slice(start, start + size);
}

/** Number of pages needed for `total` items at `size` per page. */
function pageCount(total, size) {
  return Math.ceil(total / size);
}

module.exports = { paginate, pageCount };
