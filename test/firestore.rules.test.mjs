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
  writeBatch,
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

function ownerFirestore(ownerId = 'owner-1', token = {}) {
  return testEnvironment.authenticatedContext(ownerId, {
    email: `${ownerId}@example.com`,
    email_verified: true,
    ...token,
  }).firestore();
}

function anonymousFirestore(uid = 'owner-1') {
  return testEnvironment.authenticatedContext(uid, {
    firebase: { sign_in_provider: 'anonymous' },
  }).firestore();
}

const organizerName = 'Pat Seller';

async function seedProfile(uid, profile) {
  await testEnvironment.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', uid), profile);
  });
}

function minutesAgo(minutes) {
  return Timestamp.fromMillis(Date.now() - minutes * 60 * 1000);
}

// Posts the way the app does: the sale plus the owner's posting stamp in one
// batch. By default it starts from a fresh profile so validation tests don't
// trip the rate limit.
async function postSale(db, saleId, sale, {
  uid = sale.ownerId,
  profile = { displayName: organizerName },
  stamp,
} = {}) {
  if (profile) await seedProfile(uid, profile);
  const batch = writeBatch(db);
  batch.set(doc(db, 'users', uid), stamp ?? {
    lastPostAt: serverTimestamp(),
    lastSaleId: saleId,
    windowStart: serverTimestamp(),
    postsInWindow: 1,
  }, { merge: true });
  batch.set(doc(db, 'sales', saleId), { organizerName, ...sale });
  return batch.commit();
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
  await assertSucceeds(postSale(db, 'sale-1', validSale('owner-1')));
});

test('an authenticated owner can create a multi-day sale', async () => {
  const db = ownerFirestore();
  const finalClose = Timestamp.fromDate(new Date('2026-10-11T19:00:00Z'));
  await assertSucceeds(postSale(db, 'multi-day', validSale('owner-1', {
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
  await assertSucceeds(postSale(db, 'seven-day', validSale('owner-1', {
      startsAt: sevenDays[0].startsAt,
      endsAt: sevenDays[6].endsAt,
      schedule: sevenDays,
    }),
  ));

  const eightDays = dailySchedule(8);
  await assertFails(postSale(db, 'eight-day', validSale('owner-1', {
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
  await assertSucceeds(postSale(db, 'missing-schedule', missingSchedule));
  await assertFails(postSale(db, 'backwards-schedule', validSale('owner-1', {
      schedule: [{
        startsAt: Timestamp.fromDate(new Date('2026-10-10T20:00:00Z')),
        endsAt: Timestamp.fromDate(new Date('2026-10-10T14:00:00Z')),
      }],
    }),
  ));
});

test('an unauthenticated visitor cannot create a sale', async () => {
  const db = testEnvironment.unauthenticatedContext().firestore();
  await assertFails(postSale(db, 'sale-1', validSale('owner-1')));
});

test('a user cannot create a sale for another owner', async () => {
  const db = ownerFirestore('attacker');
  await assertFails(postSale(db, 'sale-1', validSale('owner-1')));
});

test('create rejects unknown fields and invalid sale types', async () => {
  const db = ownerFirestore();
  await assertFails(postSale(db, 'extra-field', validSale('owner-1', { admin: true }),
  ));
  await assertFails(postSale(db, 'bad-type', validSale('owner-1', { type: 'Fake sale' }),
  ));
});

test('create rejects invalid category elements', async () => {
  const db = ownerFirestore();
  await assertFails(postSale(db, 'non-string-category', validSale('owner-1', { categories: ['Tools', 42] }),
  ));
  await assertFails(postSale(db, 'long-category', validSale('owner-1', { categories: ['x'.repeat(41)] }),
  ));
  await assertFails(postSale(db, 'duplicate-category', validSale('owner-1', { categories: ['Tools', 'Tools'] }),
  ));
});

test('create rejects invalid photo URL elements', async () => {
  const db = ownerFirestore();
  await assertFails(postSale(db, 'non-string-photo', validSale('owner-1', { photoUrls: [42] }),
  ));
  await assertFails(postSale(db, 'external-photo', validSale('owner-1', { photoUrls: ['https://example.com/photo.jpg'] }),
  ));
  await assertFails(postSale(db, 'other-owner-photo', validSale('owner-1', { photoUrls: [photoUrl('owner-2')] }),
  ));
});

test('create accepts ten photos and rejects an eleventh', async () => {
  const db = ownerFirestore();
  const tenPhotos = Array.from(
    { length: 10 },
    (_, index) => photoUrl('owner-1', `photo-${index}.jpg`),
  );
  await assertSucceeds(postSale(db, 'ten-photos', validSale('owner-1', { photoUrls: tenPhotos }),
  ));
  await assertFails(postSale(db, 'eleven-photos', validSale('owner-1', {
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
  await assertSucceeds(postSale(db, 'full-listing', validSale('owner-1', {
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

test('a sale can say the address and hours come later', async () => {
  const db = ownerFirestore();
  await assertSucceeds(postSale(db, 'later', validSale('owner-1', {
    address: 'Stonebridge Ranch, McKinney, TX',
    addressLater: true,
    hoursLater: true,
  })));
  await assertFails(postSale(db, 'bad-flag', validSale('owner-1', { hoursLater: 'yes' })));

  await seedSale({ addressLater: true });
  const owner = ownerFirestore();
  await assertSucceeds(updateDoc(doc(owner, 'sales', 'sale-1'), {
    address: '123 Main Street, McKinney, TX',
    addressLater: false,
  }));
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

test('anonymous and unverified accounts cannot post a sale', async () => {
  await assertFails(postSale(anonymousFirestore(), 'anon', validSale('owner-1')));
  await assertFails(postSale(
    ownerFirestore('owner-1', { email_verified: false }),
    'unverified',
    validSale('owner-1'),
  ));
});

test('a sale cannot be posted without the profile posting stamp', async () => {
  await seedProfile('owner-1', { displayName: organizerName });
  const db = ownerFirestore();
  await assertFails(setDoc(
    doc(db, 'sales', 'unstamped'),
    { organizerName, ...validSale('owner-1') },
  ));
});

test('the organizer name must match the profile', async () => {
  const db = ownerFirestore();
  await assertFails(postSale(
    db,
    'wrong-name',
    validSale('owner-1', { organizerName: 'Someone Else' }),
  ));
  await assertFails(postSale(
    db,
    'no-name',
    validSale('owner-1', { organizerName: 'Pat Seller' }),
    { profile: {} },
  ));
});

test('posting is limited to one sale a minute', async () => {
  const db = ownerFirestore();
  await assertSucceeds(postSale(db, 'first', validSale('owner-1')));
  await assertFails(postSale(db, 'second', validSale('owner-1'), {
    profile: null,
    stamp: {
      lastPostAt: serverTimestamp(),
      lastSaleId: 'second',
      postsInWindow: 2,
    },
  }));

  await seedProfile('owner-1', {
    displayName: organizerName,
    lastPostAt: minutesAgo(2),
    lastSaleId: 'first',
    windowStart: minutesAgo(2),
    postsInWindow: 1,
  });
  await assertSucceeds(postSale(db, 'later', validSale('owner-1'), {
    profile: null,
    stamp: {
      lastPostAt: serverTimestamp(),
      lastSaleId: 'later',
      postsInWindow: 2,
    },
  }));
});

test('posting is limited to ten sales a day', async () => {
  const db = ownerFirestore();
  const busyProfile = (postsInWindow) => ({
    displayName: organizerName,
    lastPostAt: minutesAgo(5),
    lastSaleId: 'earlier',
    windowStart: minutesAgo(60),
    postsInWindow,
  });
  const nextStamp = (saleId, postsInWindow) => ({
    lastPostAt: serverTimestamp(),
    lastSaleId: saleId,
    postsInWindow,
  });

  await seedProfile('owner-1', busyProfile(9));
  await assertSucceeds(postSale(db, 'tenth', validSale('owner-1'), {
    profile: null,
    stamp: nextStamp('tenth', 10),
  }));

  await seedProfile('owner-1', busyProfile(10));
  await assertFails(postSale(db, 'eleventh', validSale('owner-1'), {
    profile: null,
    stamp: nextStamp('eleventh', 11),
  }));
  // The window can't be restarted early.
  await assertFails(postSale(db, 'restart', validSale('owner-1'), {
    profile: null,
    stamp: {
      lastPostAt: serverTimestamp(),
      lastSaleId: 'restart',
      windowStart: serverTimestamp(),
      postsInWindow: 1,
    },
  }));

  await seedProfile('owner-1', {
    ...busyProfile(10),
    windowStart: minutesAgo(25 * 60),
  });
  await assertSucceeds(postSale(db, 'next-day', validSale('owner-1'), {
    profile: null,
  }));
});

test('profiles are private and validate the display name', async () => {
  const db = ownerFirestore();
  await assertSucceeds(setDoc(doc(db, 'users', 'owner-1'), {
    displayName: organizerName,
  }));
  await assertSucceeds(getDoc(doc(db, 'users', 'owner-1')));
  await assertFails(getDoc(doc(ownerFirestore('owner-2'), 'users', 'owner-1')));
  await assertFails(setDoc(doc(ownerFirestore('owner-2'), 'users', 'owner-1'), {
    displayName: 'Hijacked',
  }));

  await assertFails(setDoc(doc(db, 'users', 'owner-1'), { displayName: 'P' }));
  await assertFails(setDoc(doc(db, 'users', 'owner-1'), {
    displayName: 'x'.repeat(41),
  }));
  await assertFails(setDoc(doc(db, 'users', 'owner-1'), {
    displayName: ' Padded ',
  }));
  await assertFails(setDoc(doc(db, 'users', 'owner-1'), {
    displayName: organizerName,
    isAdmin: true,
  }));
});

test('posting fields cannot be rolled back to dodge the limit', async () => {
  await seedProfile('owner-1', {
    displayName: organizerName,
    lastPostAt: minutesAgo(0.2),
    lastSaleId: 'recent',
    windowStart: minutesAgo(60),
    postsInWindow: 10,
  });
  const db = ownerFirestore();
  await assertFails(updateDoc(doc(db, 'users', 'owner-1'), {
    lastPostAt: minutesAgo(30),
  }));
  await assertFails(updateDoc(doc(db, 'users', 'owner-1'), { postsInWindow: 0 }));
  await assertSucceeds(updateDoc(doc(db, 'users', 'owner-1'), {
    displayName: 'Pat S.',
  }));
});

test('an anonymous pilot owner can still edit and delete an old sale', async () => {
  await seedSale();
  const db = anonymousFirestore('owner-1');
  await assertSucceeds(updateDoc(doc(db, 'sales', 'sale-1'), {
    title: 'Updated pilot sale',
  }));
  await assertSucceeds(deleteDoc(doc(db, 'sales', 'sale-1')));
});

test('updating the organizer name must match the profile', async () => {
  await seedSale();
  await seedProfile('owner-1', { displayName: organizerName });
  const db = ownerFirestore();
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), {
    organizerName: 'Someone Else',
  }));
  await assertSucceeds(updateDoc(doc(db, 'sales', 'sale-1'), { organizerName }));
});

function reportFor(uid, overrides = {}) {
  return {
    saleId: 'sale-1',
    reporterId: uid,
    reason: 'spam',
    note: 'Asked me to pay a deposit by Venmo.',
    createdAt: serverTimestamp(),
    ...overrides,
  };
}

test('anyone signed in, even anonymously, can report a sale once', async () => {
  await seedSale();
  const shopper = anonymousFirestore('shopper-1');
  await assertSucceeds(setDoc(
    doc(shopper, 'reports', 'sale-1_shopper-1'),
    reportFor('shopper-1'),
  ));
  // A second report from the same person can't overwrite the first.
  await assertFails(setDoc(
    doc(shopper, 'reports', 'sale-1_shopper-1'),
    reportFor('shopper-1', { reason: 'other' }),
  ));
});

test('reports are private and must be well formed', async () => {
  await seedSale();
  const shopper = anonymousFirestore('shopper-1');
  const reportsAs = (db, id, data) => setDoc(doc(db, 'reports', id), data);

  await assertFails(reportsAs(
    testEnvironment.unauthenticatedContext().firestore(),
    'sale-1_nobody',
    reportFor('nobody'),
  ));
  await assertFails(reportsAs(shopper, 'sale-1_someone-else', reportFor('someone-else')));
  await assertFails(reportsAs(shopper, 'sale-1_shopper-1', reportFor('shopper-1', { reason: 'boring' })));
  await assertFails(reportsAs(shopper, 'sale-1_shopper-1', reportFor('shopper-1', { note: 'x'.repeat(501) })));
  await assertFails(reportsAs(shopper, 'sale-1_shopper-1', reportFor('shopper-1', { extra: true })));
  await assertFails(reportsAs(
    shopper,
    'missing_shopper-1',
    reportFor('shopper-1', { saleId: 'missing' }),
  ));

  await assertSucceeds(reportsAs(shopper, 'sale-1_shopper-1', reportFor('shopper-1')));
  await assertFails(getDoc(doc(shopper, 'reports', 'sale-1_shopper-1')));
  await assertFails(getDoc(doc(ownerFirestore(), 'reports', 'sale-1_shopper-1')));
  await assertFails(deleteDoc(doc(shopper, 'reports', 'sale-1_shopper-1')));
});

test('only BuyMour can hide a sale, and owners cannot unhide it', async () => {
  const db = ownerFirestore();
  await assertFails(postSale(db, 'pre-hidden', validSale('owner-1', { hidden: false })));

  await seedSale({ hidden: true });
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), { hidden: false }));
  await assertSucceeds(updateDoc(doc(db, 'sales', 'sale-1'), {
    title: 'Still hidden sale',
  }));
  await assertSucceeds(deleteDoc(doc(db, 'sales', 'sale-1')));

  await seedSale();
  await assertFails(updateDoc(doc(db, 'sales', 'sale-1'), { hidden: true }));
});

test('shoppers, even guests, can save sales privately', async () => {
  await seedSale();
  const shopper = anonymousFirestore('shopper-1');
  const save = (db, uid, saleId, data = { savedAt: serverTimestamp() }) =>
    setDoc(doc(db, 'users', uid, 'savedSales', saleId), data);

  await assertSucceeds(save(shopper, 'shopper-1', 'sale-1'));
  // Saving again, as when saves move to a new account, is fine.
  await assertSucceeds(save(shopper, 'shopper-1', 'sale-1'));
  await assertSucceeds(getDoc(doc(shopper, 'users', 'shopper-1', 'savedSales', 'sale-1')));

  // Nobody else can read, write, or delete someone's saves.
  const other = anonymousFirestore('shopper-2');
  await assertFails(getDoc(doc(other, 'users', 'shopper-1', 'savedSales', 'sale-1')));
  await assertFails(save(other, 'shopper-1', 'sale-1'));
  await assertFails(deleteDoc(doc(other, 'users', 'shopper-1', 'savedSales', 'sale-1')));
  await assertFails(save(testEnvironment.unauthenticatedContext().firestore(), 'shopper-1', 'sale-1'));

  // Only a server timestamp, and only for sales that exist.
  await assertFails(save(shopper, 'shopper-1', 'sale-1', { savedAt: serverTimestamp(), note: 'x' }));
  await assertFails(save(shopper, 'shopper-1', 'sale-1', { savedAt: Timestamp.fromDate(new Date('2020-01-01')) }));
  await assertFails(save(shopper, 'shopper-1', 'missing-sale'));

  await assertSucceeds(deleteDoc(doc(shopper, 'users', 'shopper-1', 'savedSales', 'sale-1')));
});

test('Quick post counts are server-only', async () => {
  const host = ownerFirestore('owner-1', { email_verified: true });
  await assertFails(getDoc(doc(host, 'quickPostUsage', 'owner-1')));
  await assertFails(setDoc(doc(host, 'quickPostUsage', 'owner-1'), { day: '2026-11-20', count: 0 }));
  await assertFails(deleteDoc(doc(host, 'quickPostUsage', 'owner-1')));
});
