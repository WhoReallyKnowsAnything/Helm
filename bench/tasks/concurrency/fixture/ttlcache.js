'use strict';

/** Cache whose entries expire `ttl` milliseconds after they were computed. */
class TTLCache {
  constructor(ttl, clock = Date.now) {
    this.ttl = ttl;
    this.clock = clock;
    this._data = new Map(); // key -> { value, storedAt }
  }

  /** Returns a promise for the cached value, calling `loader(key)` (sync or async) when absent or expired. */
  async getOrCompute(key, loader) {
    const entry = this._data.get(key);
    if (entry !== undefined && this.clock() - entry.storedAt < this.ttl) return entry.value;
    const value = await loader(key);
    this._data.set(key, { value, storedAt: this.clock() });
    return value;
  }

  invalidate(key) {
    this._data.delete(key);
  }
}

module.exports = { TTLCache };
