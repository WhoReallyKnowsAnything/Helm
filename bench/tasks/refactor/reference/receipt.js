'use strict';
const { formatMoney } = require('./common');

function renderReceipt(paidCents, changeCents) {
  return `PAID ${formatMoney(paidCents)} / CHANGE ${formatMoney(changeCents)}`;
}

module.exports = { renderReceipt };
