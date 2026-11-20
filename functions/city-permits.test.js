import assert from 'node:assert/strict';
import test from 'node:test';

import {
  cityCase,
  parseClockTime,
  permitSales,
  streetCase,
  zonedTime,
} from './city-permits.js';

const now = new Date('2026-10-30T12:00:00Z');

const mckinneyFeature = (overrides = {}) => ({
  attributes: {
    permit_number: 'GSALE2026-10-00960',
    permit_status: 'Issued',
    main_address: '3500 CORRAL CREEK DR',
    main_address2: 'MCKINNEY, TX 75070',
    description: 'Family Garage Sale - kitchen items, decor, toys',
    SaleType: 'Single Family Sale',
    // Nov 6 local midnight to UTC midnight of Nov 7 (the city's format).
    SaleStartDate: Date.parse('2026-11-06T06:00:00Z'),
    SaleEndDate: Date.parse('2026-11-07T00:00:00Z'),
    SaleStartTime: '8am',
    SaleEndTime: '12pm',
    KitchenDishesUtensils: 'Dishes & Utensils',
    ClothingChildrenToys: 'Children Wear & Toys',
    HouseholdFurniture: 'Furniture',
    ...overrides,
  },
  geometry: { x: -96.7, y: 33.2 },
});

test('reads clock times', () => {
  assert.equal(parseClockTime('8am'), 8 * 60);
  assert.equal(parseClockTime('12pm'), 12 * 60);
  assert.equal(parseClockTime('12am'), 0);
  assert.equal(parseClockTime('8:30 PM'), 20 * 60 + 30);
  assert.equal(parseClockTime('No Start Time Provided'), null);
});

test('tidies street and city names', () => {
  assert.equal(streetCase('1418 MARSHALLDALE DRIVE'), '1418 Marshalldale Drive');
  assert.equal(streetCase('601 W LELAND AVE'), '601 W Leland Ave');
  assert.equal(streetCase('9420 N MCKINLEY AVE'), '9420 N McKinley Ave');
  assert.equal(cityCase('MCKINNEY, TX 75070'), 'McKinney, TX 75070');
});

test('times are Texas time, across daylight saving', () => {
  assert.equal(zonedTime('2026-10-30', 8 * 60).toISOString(), '2026-10-30T13:00:00.000Z');
  assert.equal(zonedTime('2026-11-07', 8 * 60).toISOString(), '2026-11-07T14:00:00.000Z');
});

test('a McKinney permit becomes a sale', () => {
  const [sale] = permitSales('mckinney', [mckinneyFeature()], now);
  assert.equal(sale.id, 'permit-mckinney-GSALE2026-10-00960');
  const { data } = sale;
  assert.equal(data.title, 'Garage sale on Corral Creek Dr');
  assert.equal(data.address, '3500 Corral Creek Dr, McKinney, TX 75070');
  assert.equal(data.schedule.length, 2);
  assert.equal(data.startsAt.toISOString(), '2026-11-06T14:00:00.000Z');
  assert.equal(data.endsAt.toISOString(), '2026-11-07T18:00:00.000Z');
  assert.equal(data.timeLabel, 'Nov 6–7 · 8 AM–12 PM');
  assert.deepEqual(data.source.items, ['Toys', 'Furniture', 'Kitchen']);
  assert.deepEqual(data.categories, ['Baby/kids', 'Furniture', 'Household']);
  assert.equal(data.ownerId, null);
  assert.deepEqual(data.photoUrls, []);
});

test('the permit text picks the sale type', () => {
  const [sale] = permitSales(
    'mckinney',
    [mckinneyFeature({ description: 'Moving sale, everything must go' })],
    now,
  );
  assert.equal(sale.data.type, 'Moving sale');
});

test('says when the permit has no hours', () => {
  const [sale] = permitSales(
    'mckinney',
    [mckinneyFeature({ SaleStartTime: 'No Start Time Provided' })],
    now,
  );
  assert.equal(sale.data.timeLabel, 'Nov 6–7 · Hours not listed');
  assert.equal(sale.data.source.hoursListed, false);
  assert.doesNotMatch(sale.data.description, /hours|guess/i);
  // Kept on the map all day, since nobody knows when it closes.
  assert.equal(sale.data.endsAt.toISOString(), '2026-11-08T00:00:00.000Z');
});

test('skips ended, far-off, unissued, and repeated permits', () => {
  const sales = permitSales(
    'mckinney',
    [
      mckinneyFeature({
        SaleStartDate: Date.parse('2026-10-24T05:00:00Z'),
        SaleEndDate: Date.parse('2026-10-25T00:00:00Z'),
      }),
      mckinneyFeature({
        permit_number: 'FAR',
        SaleStartDate: Date.parse('2027-05-29T05:00:00Z'),
        SaleEndDate: Date.parse('2027-05-30T00:00:00Z'),
      }),
      mckinneyFeature({ permit_number: 'VOID', permit_status: 'Void' }),
      mckinneyFeature({ permit_number: 'A' }),
      mckinneyFeature({ permit_number: 'B' }),
    ],
    now,
  );
  assert.deepEqual(
    sales.map(({ id }) => id),
    ['permit-mckinney-A'],
  );
});

test('an Arlington permit becomes a sale', () => {
  const [sale] = permitSales(
    'arlington',
    [
      {
        attributes: {
          PermitNumber: 'GS26-001',
          STATUSDESC: 'Active',
          FOLDERNAME: '2030 S CENTER STREET',
          StrStartDate: '11/07/2026',
          StrEndDate: '11/08/2026',
          SaleItems: 'Furniture,Lawn Equipment,Miscellaneous Household Items',
        },
        geometry: { x: -97.1, y: 32.7 },
      },
    ],
    now,
  );
  assert.equal(sale.data.address, '2030 S Center Street, Arlington, TX');
  assert.deepEqual(sale.data.source.items, ['Furniture', 'Tools', 'Household']);
  assert.deepEqual(sale.data.categories, ['Furniture', 'Tools', 'Household']);
  assert.equal(sale.data.schedule.length, 2);
});

test('an Oklahoma City permit becomes a three-day sale', () => {
  const okcFeature = (overrides = {}) => ({
    attributes: {
      ObjectID: 36,
      Address: '1801 NW 42ND ST, Oklahoma City, OK  73118',
      Permit_Date: '2026-11-06',
      Baby_Kid_Items: 'Yes',
      Clothing: 'Yes',
      Furniture: 'No',
      Lawn_Tools: 'Yes',
      Household_Items: 'Yes',
      ...overrides,
    },
    geometry: { x: -97.54, y: 35.52 },
  });
  const sales = permitSales(
    'okc',
    [okcFeature(), okcFeature({ Permit_Date: 'soon' }), okcFeature({ Address: '' })],
    now,
  );
  assert.equal(sales.length, 1);
  const [{ id, data }] = sales;
  assert.equal(id, 'permit-okc-2026-11-06-1801-NW-42ND-ST');
  assert.equal(data.address, '1801 NW 42nd St, Oklahoma City, OK 73118');
  assert.equal(data.schedule.length, 3);
  assert.equal(data.timeLabel, 'Nov 6–8 · Hours not listed');
  assert.deepEqual(data.source.items, ['Kids', 'Clothing', 'Tools', 'Household']);
  assert.deepEqual(data.categories, ['Baby/kids', 'Clothing', 'Tools', 'Household']);
  assert.match(data.description, /three days/);
});
