import { after, before, beforeEach, test } from 'node:test';
import { readFile } from 'node:fs/promises';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  deleteDoc,
  doc,
  getDoc,
  serverTimestamp,
  setDoc,
  Timestamp,
  updateDoc,
} from 'firebase/firestore';

const projectId = 'demo-buymour-rules';
let testEnvironment;

function photoUrl(ownerId, fileName = 'featured.jpg') {
  return 'https://firebasestorage.googleapis.com/v0/b/'
    + 'buymour.firebasestorage.app/o/salePhotos%2F'
    + ownerId
    + '%2Fsale-1%2F'
    + fileName
    + '?alt=media';
}

function validSale(ownerId, overrides = {}) {
  return {
    title: 'Neighborhood garage sale',
    address: '123 Main Street',
    unit: 'Apt 4B',
    timeLabel: 'Oct 10, 2026 · 8:00 AM–2:00 PM',
    description: 'Furniture, tools, clothing, and household items.',
    categories: ['Furniture', 'Tools'],
    type: 'Garage sale',
    status: 'active',
    startsAt: Timestamp.fromDate(new Date('2026-10-10T14:00:00Z')),
    endsAt: Timestamp.fromDate(new Date('2026-10-10T20:00:00Z')),
    schedule: [{
      startsAt: Timestamp.fromDate(new Date('2026-10-10T14:00:00Z')),
      endsAt: Timestamp.fromDate(new Date('2026-10-10T20:00:00Z')),
    }],
    ownerId,
    pinX: 0.25,
    pinY: -0.25,
    latitude: 40.7608,
    longitude: -111.8910,
    photoUrls: [photoUrl(ownerId)],
    createdAt: serverTimestamp(),
    ...overrides,
  };
}

function dailySchedule(dayCount) {
  return Array.from({ length: dayCount }, (_, index) => ({
    startsAt: Timestamp.fromDate(new Date(Date.UTC(2026, 9, 10 + index, 14))),
    endsAt: Timestamp.fromDate(new Date(Date.UTC(2026, 9, 10 + index, 20))),
  }));
}

function ownerFirestore(ownerId = 'owner-1') {
  return testEnvironment.authenticatedContext(ownerId).firestore();
}

async function seedSale(data = {}) {
  await testEnvironment.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'sales', 'sale-1'), {
      ...validSale('owner-1', data),
      createdAt: Timestamp.fromDate(new Date('2026-10-01T12:00:00Z')),
    });
  });
}

before(async () => {
  testEnvironment = await initializeTestEnvironment({
    projectId,
    firestore: {
      rules: await readFile(new URL('../firestore.rules', import.meta.url), 'utf8'),
    },
  });
});

beforeEach(async () => {
  await testEnvironment.clearFirestore();
});

after(async () => {
  await testEnvironment.cleanup();
});

test('anyone can read a sale', async () => {
  await seedSale();
  const guest = testEnvironment.unauthenticatedContext().firestore();
  await assertSucceeds(getDoc(doc(guest, 'sales', 'sale-1')));
});

test('an authenticated owner can create a valid sale', async () => {
  const db = ownerFirestore();
  await assertSucceeds(setDoc(doc(db, 'sales', 'sale-1'), validSale('owner-1')));
});

test('an authenticated owner can create a multi-day sale', async () => {
  const db = ownerFirestore();
  const finalClose = Timestamp.fromDate(new Date('2026-10-11T19:00:00Z'));
  await assertSucceeds(setDoc(
    doc(db, 'sales', 'multi-day'),
    validSale('owner-1', {
      endsAt: finalClose,
      schedule: [
        {
          startsAt: Timestamp.fromDate(new Date('2026-10-10T14:00:00Z')),
          endsAt: Timestamp.fromDate(new Date('2026-10-10T22:00:00Z')),
        },
        {
          startsAt: Timestamp.fromDate(new Date('2026-10-11T15:00:00Z')),
          endsAt: finalClose,
        },
      ],
    }),
  ));
});

test('an authenticated owner can create up to seven sale days', async () => {
  const db = ownerFirestore();
  const sevenDays = dailySchedule(7);
  await assertSucceeds(setDoc(
    doc(db, 'sales', 'seven-day'),
    validSale('owner-1', {
      startsAt: sevenDays[0].startsAt,
      endsAt: sevenDays[6].endsAt,
      schedule: sevenDays,
    }),
  ));

  const eightDays = dailySchedule(8);
  await assertFails(setDoc(
    doc(db, 'sales', 'eight-day'),
    validSale('owner-1', {
      startsAt: eightDays[0].startsAt,
      endsAt: eightDays[7].endsAt,
      schedule: eightDays,
    }),
  ));
});

test('create accepts a legacy sale but rejects invalid daily hours', async () => {
  const db = ownerFirestore();
  const missingSchedule = validSale('owner-1');
  delete missingSchedule.schedule;
  await assertSucceeds(setDoc(doc(db, 'sales', 'missing-schedule'), missingSchedule));
  await assertFails(setDoc(
    doc(db, 'sales', 'backwards-schedule'),
    validSale('owner-1', {
      schedule: [{
        startsAt: Timestamp.fromDate(new Date('2026-10-10T20:00:00Z')),
        endsAt: Timestamp.fromDate(new Date('2026-10-10T14:00:00Z')),
      }],
    }),
  ));
});

test('an unauthenticated visitor cannot create a sale', async () => {
  const db = testEnvironment.unauthenticatedContext().firestore();
  await assertFails(setDoc(doc(db, 'sales', 'sale-1'), validSale('owner-1')));
});

test('a user cannot create a sale for another owner', async () => {
  const db = ownerFirestore('attacker');
  await assertFails(setDoc(doc(db, 'sales', 'sale-1'), validSale('owner-1')));
});

test('create rejects unknown fields and invalid sale types', async () => {
  const db = ownerFirestore();
  await assertFails(setDoc(
    doc(db, 'sales', 'extra-field'),
    validSale('owner-1', { admin: true }),
  ));
  await assertFails(setDoc(
    doc(db, 'sales', 'bad-type'),
    validSale('owner-1', { type: 'Fake sale' }),
  ));
});

test('create rejects invalid category elements', async () => {
  const db = ownerFirestore();
  await assertFails(setDoc(
    doc(db, 'sales', 'non-string-category'),
    validSale('owner-1', { categories: ['Tools', 42] }),
  ));
  await assertFails(setDoc(
    doc(db, 'sales', 'long-category'),
    validSale('owner-1', { categories: ['x'.repeat(41)] }),
  ));
  await assertFails(setDoc(
    doc(db, 'sales', 'duplicate-category'),
    validSale('owner-1', { categories: ['Tools', 'Tools'] }),
  ));
});

test('create rejects invalid photo URL elements', async () => {
  const db = ownerFirestore();
  await assertFails(setDoc(
    doc(db, 'sales', 'non-string-photo'),
    validSale('owner-1', { photoUrls: [42] }),
  ));
  await assertFails(setDoc(
    doc(db, 'sales', 'external-photo'),
    validSale('owner-1', { photoUrls: ['https://example.com/photo.jpg'] }),
  ));
  await assertFails(setDoc(
    doc(db, 'sales', 'other-owner-photo'),
    validSale('owner-1', { photoUrls: [photoUrl('owner-2')] }),
  ));
});

test('create accepts ten photos and rejects an eleventh', async () => {
  const db = ownerFirestore();
  const tenPhotos = Array.from(
    { length: 10 },
    (_, index) => photoUrl('owner-1', `photo-${index}.jpg`),
  );
  await assertSucceeds(setDoc(
    doc(db, 'sales', 'ten-photos'),
    validSale('owner-1', { photoUrls: tenPhotos }),
  ));
  await assertFails(setDoc(
    doc(db, 'sales', 'eleven-photos'),
    validSale('owner-1', {
      photoUrls: [...tenPhotos, photoUrl('owner-1', 'photo-10.jpg')],
    }),
  ));
});

test('create accepts a full ten-photo multi-day listing', async () => {
  const db = ownerFirestore();
  const photos = Array.from(
    { length: 10 },
    (_, index) => photoUrl('owner-1', `full-photo-${index}.jpg`),
  );
  const schedule = dailySchedule(3);
  await assertSucceeds(setDoc(
    doc(db, 'sales', 'full-listing'),
    validSale('owner-1', {
      title: '🔥 🔥 THIS IS THE ESTATE SALE YOU DO NOT WANT TO MISS! 🔥 🔥',
      description: '🔥'.repeat(100) + ' A full imported sale description. ',
      categories: ['Tools', 'Furniture', 'Collectibles', 'Clothing', 'Household'],
      type: 'Estate sale',
      startsAt: schedule[0].startsAt,
      endsAt: schedule[2].endsAt,
      schedule,
      photoUrls: photos,
    }),
  ));
});

test('an owner can make a valid update', async () => {
  await seedSale();
  const db = ownerFirestore();
  await assertSucceeds(updateDoc(doc(db, 'sales', 'sale-1'), {
    title: 'Updated neighborhood sale',
  }));
});

test('an owner can update a legacy sale without daily hours', async () => {
  const legacySale = validSale('owner-1');
  delete legacySale.schedule;
  await testEnvironment.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'sales', 'sale-1'), {
      ...legacySale,
      createdAt: Timestamp.fromDate(new Date('2026-10-01T12:00:00Z')),
    });
  });
  const db = ownerFirestore();
  await assertSucceeds(updateDoc(doc(db, 'sales', 'sale-1'), {
    title: 'Updated legacy sale',
  }));
});

test('updates receive the same field validation as creates', async () => {
  await seedSale();
  const db = ownerFirestore();
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), { title: 'x' }));
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), { type: 'Fake sale' }));
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), {
    photoUrls: ['https://example.com/photo.jpg'],
  }));
});

test('a non-owner cannot update or delete a sale', async () => {
  await seedSale();
  const db = ownerFirestore('attacker');
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), { title: 'Stolen sale' }));
  await assertFails(deleteDoc(doc(db, 'sales', 'sale-1')));
});

test('an owner cannot transfer ownership or change creation time', async () => {
  await seedSale();
  const db = ownerFirestore();
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), { ownerId: 'owner-2' }));
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), {
    createdAt: Timestamp.now(),
  }));
});

test('an ended sale cannot be reactivated', async () => {
  await seedSale({ status: 'ended' });
  const db = ownerFirestore();
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), { status: 'active' }));
});

test('an owner can end and delete a sale', async () => {
  await seedSale();
  const db = ownerFirestore();
  await assertSucceeds(updateDoc(doc(db, 'sales', 'sale-1'), { status: 'ended' }));
  await assertSucceeds(deleteDoc(doc(db, 'sales', 'sale-1')));
});
