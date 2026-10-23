// Builds the email BuyMour sends to the team when a shopper reports a sale.
// Kept free of Firebase so it can be tested on its own.

const reasonLabels = {
  spam: 'Spam or a scam',
  offensive: 'Offensive or inappropriate',
  misleading: 'Wrong or misleading details',
  over: 'The sale is over or cancelled',
  other: 'Something else',
};

const consoleBase =
  'https://console.firebase.google.com/project/buymour/firestore/databases/-default-/data';

export function consoleLink(collection, id) {
  return `${consoleBase}/~2F${collection}~2F${encodeURIComponent(id)}`;
}

export function reasonLabel(reason) {
  return reasonLabels[reason] ?? String(reason);
}

// Report notes and sale titles come from users: keep them on one line in the
// subject and escape them in HTML.
function oneLine(value, maxLength) {
  const text = String(value ?? '').replace(/\s+/g, ' ').trim();
  return text.length > maxLength ? `${text.slice(0, maxLength - 1)}…` : text;
}

function escapeHtml(value) {
  return String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

/**
 * @param {object} input
 * @param {string} input.reportId
 * @param {{saleId: string, reason: string, note?: string}} input.report
 * @param {{title?: string, address?: string, organizerName?: string, hidden?: boolean} | null} input.sale
 * @param {number} input.reportCount reports for this sale so far, this one included
 */
export function buildReportEmail({ reportId, report, sale, reportCount }) {
  const title = sale?.title ? oneLine(sale.title, 80) : 'A deleted sale';
  const label = reasonLabel(report.reason);
  const countNote = reportCount > 1 ? ` (${reportCount} reports)` : '';
  const subject = `Sale reported: ${label} · ${title}${countNote}`;

  const saleLink = consoleLink('sales', report.saleId);
  const reportLink = consoleLink('reports', reportId);
  const note = (report.note ?? '').trim();
  const rows = [
    ['Reason', label],
    ['Note', note || '(none)'],
    ['Sale', sale?.title ?? '(this sale no longer exists)'],
    ['Address', sale?.address ?? '—'],
    ['Posted by', sale?.organizerName ?? '(no public name)'],
    ['Reports on this sale', String(reportCount)],
  ];
  if (sale?.hidden) rows.push(['Status', 'Already hidden']);

  const text = [
    'A shopper reported a sale on BuyMour.',
    '',
    ...rows.map(([key, value]) => `${key}: ${value}`),
    '',
    `Open the sale: ${saleLink}`,
    `Open the report: ${reportLink}`,
    '',
    'To hide it, add a boolean field "hidden" set to true on the sale.',
  ].join('\n');

  const html = `<p>A shopper reported a sale on BuyMour.</p>
<table cellpadding="4">
${rows
  .map(
    ([key, value]) =>
      `<tr><th align="left" valign="top">${escapeHtml(key)}</th><td>${escapeHtml(value)}</td></tr>`,
  )
  .join('\n')}
</table>
<p><a href="${saleLink}">Open the sale in Firebase</a> · <a href="${reportLink}">Open the report</a></p>
<p>To hide it, add a boolean field <code>hidden</code> set to <code>true</code> on the sale.</p>`;

  return { subject, text, html };
}
