'use strict';

/**
 * Greedy word wrap.
 *
 * Split `text` on any whitespace (runs of spaces, tabs and newlines count as
 * one separator, leading/trailing whitespace is ignored) and pack the words
 * into lines of at most `width` characters, joining words on a line with one
 * space. A word is moved to the next line if adding it (plus one space) would
 * exceed `width`. A word longer than `width` is placed alone on its own line
 * and is never split. Empty or whitespace-only text returns [].
 * Throws a RangeError if `width` < 1. Returns an array of strings.
 */
function wrapWords(text, width) {
  if (width < 1) throw new RangeError('width must be >= 1');
  const lines = [];
  let cur = '';
  for (const word of text.split(/\s+/).filter(Boolean)) {
    if (!cur) {
      cur = word;
    } else if (cur.length + 1 + word.length <= width) {
      cur += ' ' + word;
    } else {
      lines.push(cur);
      cur = word;
    }
  }
  if (cur) lines.push(cur);
  return lines;
}

module.exports = { wrapWords };
