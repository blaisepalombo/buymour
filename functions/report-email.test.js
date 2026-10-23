import assert from 'node:assert/strict';
import { test } from 'node:test';

import { buildReportEmail, consoleLink } from './report-email.js';

const sale = {
  title: 'Maple Street Garage Sale',
  address: '50 W Main St, Rexburg, ID 83440',
  organizerName: 'Pat',
};

test('the email names the reason, note, sale, and links to it', () => {
  const email = buildReportEmail({
    reportId: 'sale-1_shopper-1',
    report: { saleId: 'sale-1', reason: 'spam', note: 'Wants a deposit first' },
    sale,
    reportCount: 1,
  });

  assert.equal(email.subject, 'Sale reported: Spam or a scam · Maple Street Garage Sale');
  assert.match(email.text, /Note: Wants a deposit first/);
  assert.match(email.text, /Address: 50 W Main St/);
  assert.match(email.text, /Posted by: Pat/);
  assert.ok(email.text.includes(consoleLink('sales', 'sale-1')));
  assert.ok(email.html.includes(consoleLink('reports', 'sale-1_shopper-1')));
});

test('repeat reports show the running count in the subject', () => {
  const email = buildReportEmail({
    reportId: 'sale-1_shopper-3',
    report: { saleId: 'sale-1', reason: 'over' },
    sale,
    reportCount: 3,
  });
  assert.match(email.subject, /\(3 reports\)$/);
  assert.match(email.text, /Note: \(none\)/);
});

test('user text is escaped in HTML and kept to one line in the subject', () => {
  const email = buildReportEmail({
    reportId: 'r1',
    report: { saleId: 'sale-1', reason: 'other', note: '<script>alert(1)</script>' },
    sale: { ...sale, title: 'Big\nsale\r\nBcc: someone@example.com' },
    reportCount: 1,
  });
  assert.ok(!email.subject.includes('\n') && !email.subject.includes('\r'));
  assert.ok(!email.html.includes('<script>'));
  assert.ok(email.html.includes('&lt;script&gt;'));
});

test('a report on a deleted sale still sends something useful', () => {
  const email = buildReportEmail({
    reportId: 'r2',
    report: { saleId: 'gone', reason: 'misleading' },
    sale: null,
    reportCount: 1,
  });
  assert.match(email.subject, /A deleted sale/);
  assert.match(email.text, /no longer exists/);
});
