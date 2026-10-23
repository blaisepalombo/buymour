import { initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { logger } from 'firebase-functions';
import { onDocumentCreated } from 'firebase-functions/v2/firestore';
import { defineSecret } from 'firebase-functions/params';

import { buildReportEmail } from './report-email.js';

initializeApp();

const resendApiKey = defineSecret('RESEND_API_KEY');

const alertFrom = 'BuyMour Reports <reports@buymour.com>';
const alertTo = 'beta@buymour.com';

// Emails the team whenever a shopper reports a sale (see #94).
export const emailOnSaleReport = onDocumentCreated(
  { document: 'reports/{reportId}', secrets: [resendApiKey], retry: false },
  async (event) => {
    const report = event.data?.data();
    if (!report?.saleId) return;

    const db = getFirestore();
    const [saleSnapshot, countSnapshot] = await Promise.all([
      db.collection('sales').doc(report.saleId).get(),
      db.collection('reports').where('saleId', '==', report.saleId).count().get(),
    ]);
    const email = buildReportEmail({
      reportId: event.params.reportId,
      report,
      sale: saleSnapshot.exists ? saleSnapshot.data() : null,
      reportCount: countSnapshot.data().count,
    });

    const response = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${resendApiKey.value()}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ from: alertFrom, to: [alertTo], ...email }),
    });
    if (!response.ok) {
      logger.error('Report email failed', {
        reportId: event.params.reportId,
        status: response.status,
        body: await response.text(),
      });
      return;
    }
    logger.info('Report email sent', { reportId: event.params.reportId });
  },
);
