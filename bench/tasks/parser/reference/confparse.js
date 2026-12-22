'use strict';

const ESC = { n: '\n', t: '\t', '"': '"', '\\': '\\' };

// Own-property helpers, so a key or section named __proto__ stays plain data.
const own = (o, k) => (Object.hasOwn(o, k) ? o[k] : undefined);
const put = (o, k, v) => Object.defineProperty(o, k, { value: v, writable: true, enumerable: true, configurable: true });

function quoted(rest, n) {
  let out = '';
  let i = 1;
  while (i < rest.length) {
    const c = rest[i];
    if (c === '\\' && i + 1 < rest.length) {
      out += Object.hasOwn(ESC, rest[i + 1]) ? ESC[rest[i + 1]] : '\\' + rest[i + 1];
      i += 2;
    } else if (c === '"') {
      if (rest.slice(i + 1).trim()) throw new SyntaxError(`line ${n}: text after closing quote`);
      return out;
    } else {
      out += c;
      i += 1;
    }
  }
  throw new SyntaxError(`line ${n}: unterminated quote`);
}

/**
 * Parse a small config format into an object of sections.
 * Throws a SyntaxError whose message starts with `line N:` on malformed input.
 */
function parse(text) {
  const lines = text.split(/\r\n|\r|\n/);
  const res = {};
  put(res, '', {});
  let cur = '';
  let i = 0;
  while (i < lines.length) {
    const n = i + 1;
    const line = lines[i++].trim();
    if (!line || line[0] === '#' || line[0] === ';') continue;
    if (line[0] === '[') {
      if (!line.endsWith(']') || !line.slice(1, -1).trim()) throw new SyntaxError(`line ${n}: bad section header`);
      cur = line.slice(1, -1).trim();
      if (own(res, cur) === undefined) put(res, cur, {});
      continue;
    }
    const eq = line.indexOf('=');
    if (eq < 0) throw new SyntaxError(`line ${n}: expected key = value`);
    const key = line.slice(0, eq).trim();
    let val = line.slice(eq + 1).trim();
    if (!key) throw new SyntaxError(`line ${n}: empty key`);
    if (val.startsWith('"')) {
      val = quoted(val, n);
    } else {
      while (val.endsWith('\\') && i < lines.length) {
        val = val.slice(0, -1) + lines[i++].trimStart();
      }
    }
    const sec = own(res, cur);
    const old = own(sec, key);
    if (old === undefined) put(sec, key, val);
    else if (Array.isArray(old)) old.push(val);
    else put(sec, key, [old, val]);
  }
  if (Object.keys(res['']).length === 0) delete res[''];
  return res;
}

module.exports = { parse };
