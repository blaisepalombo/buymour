import { initializeApp } from 'firebase-admin/app';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { getStorage } from 'firebase-admin/storage';
import { logger } from 'firebase-functions';
import { onDocumentCreated } from 'firebase-functions/v2/firestore';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import Anthropic from '@anthropic-ai/sdk';
import { defineSecret } from 'firebase-functions/params';

import { cities, fetchPermitFeatures, permitSales } from './city-permits.js';
import { findOrphanPhotos, parsePhotoPath } from './photo-cleanup.js';
import { buildReportEmail } from './report-email.js';
import { RequestError, draftFromPost, nextQuickPostUsage, readRequest } from './sale-from-post.js';

initializeApp();

const resendApiKey = defineSecret('RESEND_API_KEY');
const anthropicApiKey = defineSecret('ANTHROPIC_API_KEY');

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

// Once a day, copies the garage sale permits that the cities in
// city-permits.js (McKinney, Arlington, Cleburne, Pearland, Oklahoma City)
// publish into sales, and ends imported sales whose permit has disappeared.
// Merging keeps anything set by hand, like `hidden` or `source.postUrl`.
export const importCityPermits = onSchedule(
  { schedule: 'every day 04:00', timeZone: 'America/Chicago', retryCount: 0 },
  async () => {
    const db = getFirestore();
    const now = new Date();
    for (const cityKey of Object.keys(cities)) {
      let sales;
      try {
        const features = await fetchPermitFeatures(cities[cityKey], now);
        sales = permitSales(cityKey, features, now);
      } catch (error) {
        logger.error('Could not fetch city permits', { cityKey, error: String(error) });
        continue;
      }

      const refs = sales.map(({ id }) => db.collection('sales').doc(id));
      const existing = refs.length > 0 ? await db.getAll(...refs) : [];
      const writes = sales.map(({ data }, index) => (batch) =>
        batch.set(
          refs[index],
          existing[index].exists
            ? data
            : { ...data, createdAt: FieldValue.serverTimestamp() },
          { merge: true },
        ),
      );

      const importedIds = new Set(sales.map(({ id }) => id));
      const active = await db
        .collection('sales')
        .where('source.city', '==', cityKey)
        .where('status', '==', 'active')
        .get();
      let ended = 0;
      for (const doc of active.docs) {
        if (importedIds.has(doc.id) || doc.data().endsAt.toDate() <= now) continue;
        writes.push((batch) => batch.update(doc.ref, { status: 'ended' }));
        ended++;
      }

      for (let start = 0; start < writes.length; start += 400) {
        const batch = db.batch();
        for (const write of writes.slice(start, start + 400)) write(batch);
        await batch.commit();
      }
      logger.info('City permits imported', {
        cityKey,
        imported: sales.length,
        added: existing.filter((snapshot) => !snapshot.exists).length,
        ended,
      });
    }
  },
);

// Quick post: a host describes their sale in their own words (and maybe adds
// photos), and Claude turns it into a draft they review before posting.
// Each account gets a few a day, counted in quickPostUsage/{uid}, which the
// rules keep away from clients.
export const draftSaleFromPost = onCall(
  {
    secrets: [anthropicApiKey],
    // Each call costs Claude usage, so only the real BuyMour apps may call it.
    enforceAppCheck: true,
    timeoutSeconds: 120,
    memory: '512MiB',
    maxInstances: 2,
  },
  async (request) => {
    try {
      const input = readRequest(request.auth, request.data);
      await useQuickPost(request.auth.uid);
      const client = new Anthropic({ apiKey: anthropicApiKey.value() });
      const draft = await draftFromPost(client, input);
      logger.info('Drafted a Quick post', {
        isSale: draft.isSale,
        days: draft.days.length,
        hasAddress: draft.address !== '',
      });
      return draft;
    } catch (error) {
      if (error instanceof RequestError) throw new HttpsError(error.code, error.message);
      logger.error('Could not draft a Quick post', { error: String(error) });
      throw new HttpsError('unavailable', 'Could not reach Claude. Try again in a minute.');
    }
  },
);

/** Counts a Quick post for this account, or throws once today's are used. */
async function useQuickPost(uid) {
  const db = getFirestore();
  const ref = db.collection('quickPostUsage').doc(uid);
  const today = new Date().toLocaleDateString('en-CA', { timeZone: 'America/Chicago' });
  const allowed = await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    const next = nextQuickPostUsage(snapshot.exists ? snapshot.data() : null, today);
    if (next) transaction.set(ref, next);
    return next != null;
  });
  if (!allowed) {
    throw new RequestError(
      'resource-exhausted',
      "You've used today's Quick posts. Fill in the form, or try again tomorrow.",
    );
  }
}
