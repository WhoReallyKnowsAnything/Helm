'use strict';

/** Cache whose entries expire `ttl` milliseconds after they were computed. */
class TTLCache {
  constructor(ttl, clock = Date.now) {
    this.ttl = ttl;
    this.clock = clock;
    this._data = new Map(); // key -> { value, storedAt }
    this._inflight = new Map(); // key -> promise of the loader run in progress
  }

  /** Returns a promise for the cached value, calling `loader(key)` (sync or async) when absent or expired. */
  getOrCompute(key, loader) {
    const entry = this._data.get(key);
    if (entry !== undefined && this.clock() - entry.storedAt < this.ttl) return Promise.resolve(entry.value);
    let pending = this._inflight.get(key);
    if (pending === undefined) {
      // The record goes away on success and on failure, so an error is never left behind.
      pending = (async () => loader(key))()
        .then((value) => {
          this._data.set(key, { value, storedAt: this.clock() });
          return value;
        })
        .finally(() => this._inflight.delete(key));
      this._inflight.set(key, pending);
    }
    return pending;
  }

  invalidate(key) {
    this._data.delete(key);
  }
}

module.exports = { TTLCache };
