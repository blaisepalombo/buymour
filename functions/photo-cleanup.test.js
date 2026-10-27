import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
  findOrphanPhotos,
  orphanAgeMs,
  parsePhotoPath,
  storagePathFromUrl,
} from './photo-cleanup.js';

const now = new Date('2026-10-27T12:00:00Z');
const old = new Date(now - orphanAgeMs - 1);
const fresh = new Date(now - orphanAgeMs + 60_000);

function downloadUrl(path) {
  return `https://firebasestorage.googleapis.com/v0/b/buymour.firebasestorage.app/o/${encodeURIComponent(path)}?alt=media&token=abc`;
}

test('reads the owner and sale from a photo path', () => {
  assert.deepEqual(parsePhotoPath('salePhotos/u1/s1/1-0.jpg'), {
    ownerId: 'u1',
    saleId: 's1',
  });
  assert.equal(parsePhotoPath('salePhotos/u1/1-0.jpg'), null);
  assert.equal(parsePhotoPath('other/u1/s1/1-0.jpg'), null);
});

test('turns a download URL back into its path', () => {
  const path = 'salePhotos/u1/s1/1-0.jpg';
  assert.equal(storagePathFromUrl(downloadUrl(path)), path);
  assert.equal(storagePathFromUrl('not a url'), null);
});

test('keeps photos a sale uses and anything less than a day old', () => {
  const used = 'salePhotos/u1/s1/1-0.jpg';
  const files = [
    { path: used, createdAt: old },
    { path: 'salePhotos/u1/s2/1-0.jpg', createdAt: fresh },
  ];
  const sales = new Map([
    ['s1', { ownerId: 'u1', photoUrls: [downloadUrl(used)] }],
    ['s2', null],
  ]);
  assert.deepEqual(findOrphanPhotos(files, sales, now), []);
});

test('deletes old photos whose sale is gone, unused, or owned by someone else', () => {
  const files = [
    { path: 'salePhotos/u1/never-saved/1-0.jpg', createdAt: old },
    { path: 'salePhotos/u1/s1/2-0.jpg', createdAt: old },
    { path: 'salePhotos/intruder/s1/3-0.jpg', createdAt: old },
  ];
  const sales = new Map([
    ['never-saved', null],
    ['s1', { ownerId: 'u1', photoUrls: [downloadUrl('salePhotos/u1/s1/1-0.jpg')] }],
  ]);
  assert.deepEqual(
    findOrphanPhotos(files, sales, now),
    files.map(({ path }) => path),
  );
});

test('leaves files outside the sale photo layout alone', () => {
  const files = [{ path: 'salePhotos/stray.jpg', createdAt: old }];
  assert.deepEqual(findOrphanPhotos(files, new Map(), now), []);
});
