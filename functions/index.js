import { initializeApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { getStorage } from 'firebase-admin/storage';
import { logger } from 'firebase-functions';
import { onDocumentCreated } from 'firebase-functions/v2/firestore';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import { defineSecret } from 'firebase-functions/params';

import { findOrphanPhotos, parsePhotoPath } from './photo-cleanup.js';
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

// Once a day, deletes sale photos more than a day old that no sale uses, so
// abandoned or scripted uploads don't pile up in Storage (see #85).
export const deleteOrphanPhotos = onSchedule(
  { schedule: 'every day 03:00', timeZone: 'America/Denver', retryCount: 0 },
  async () => {
    const [storageFiles] = await getStorage()
      .bucket()
      .getFiles({ prefix: 'salePhotos/' });
    const files = storageFiles.map((file) => ({
      file,
      path: file.name,
      createdAt: new Date(file.metadata.timeCreated),
    }));

    const db = getFirestore();
    const saleIds = [
      ...new Set(files.map(({ path }) => parsePhotoPath(path)?.saleId).filter(Boolean)),
    ];
    const salesById = new Map();
    for (let start = 0; start < saleIds.length; start += 100) {
      const refs = saleIds
        .slice(start, start + 100)
        .map((saleId) => db.collection('sales').doc(saleId));
      const snapshots = await db.getAll(...refs);
      for (const snapshot of snapshots) {
        salesById.set(snapshot.id, snapshot.exists ? snapshot.data() : null);
      }
    }

    const orphanPaths = new Set(findOrphanPhotos(files, salesById, new Date()));
    let deleted = 0;
    for (const { file, path } of files) {
      if (!orphanPaths.has(path)) continue;
      try {
        await file.delete({ ignoreNotFound: true });
        deleted++;
      } catch (error) {
        logger.error('Could not delete orphan photo', { path, error: String(error) });
      }
    }
    logger.info('Orphan photo cleanup finished', {
      checked: files.length,
      deleted,
    });
  },
);
