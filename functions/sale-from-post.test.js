import assert from 'node:assert/strict';
import { test } from 'node:test';

import { buildContent, cleanDraft, draftFromPost, parseAdminEmails, readRequest } from './sale-from-post.js';

const admins = parseAdminEmails(' BuyMour@gmail.com, ,');
const read = (auth, data) => readRequest(auth, data, admins);
const admin = { token: { email: 'buymour@gmail.com', email_verified: true } };
const postText = 'Huge garage sale Saturday 8-2 at 123 Main St, McKinney TX. Tools, baby clothes, couch.';

test('only the verified admin account can import', () => {
  assert.throws(() => read(null, { text: postText }), /admin/);
  assert.throws(
    () => read({ token: { email: 'someone@gmail.com', email_verified: true } }, { text: postText }),
    /admin/,
  );
  assert.throws(
    () => read({ token: { email: 'buymour@gmail.com', email_verified: false } }, { text: postText }),
    /admin/,
  );
  assert.equal(read(admin, { text: postText }).text, postText);
});

test('admin emails come from a comma-separated list, and none means no one', () => {
  assert.deepEqual([...admins], ['buymour@gmail.com']);
  assert.equal(parseAdminEmails(undefined).size, 0);
  assert.throws(() => readRequest(admin, { text: postText }), /admin/);
});

test('rejects pages with almost no text and drops bad images', () => {
  assert.throws(() => read(admin, { text: 'Log in' }), /not enough text/);
  const input = read(admin, {
    text: postText,
    today: '2026-11-10',
    images: [
      { mimeType: 'image/jpeg', data: 'abc' },
      { mimeType: 'text/html', data: 'abc' },
      { mimeType: 'image/png', data: '' },
      { mimeType: 'image/png', data: 'x'.repeat(3_000_000) },
    ],
  });
  assert.equal(input.images.length, 1);
  assert.equal(input.today, '2026-11-10');
});

test('sends photos before the page text', () => {
  const content = buildContent({
    text: postText,
    today: '2026-11-10',
    sourceUrl: 'https://facebook.com/share/p/1',
    images: [{ mimeType: 'image/jpeg', data: 'abc' }],
  });
  assert.equal(content[0].type, 'image');
  assert.match(content[1].text, /Today is 2026-11-10/);
  assert.match(content[1].text, /<page_text>/);
});

test('cleanDraft keeps only values the app understands', () => {
  const draft = cleanDraft({
    isSale: true,
    title: '  Big family garage sale  ',
    description: 'Tools and furniture.',
    saleType: 'Flea market',
    tags: ['Tools', 'Tools', 'Pets', 'Furniture'],
    address: '123 Main St, McKinney, TX',
    area: 'McKinney, TX',
    days: [
      { date: '2026-11-15', start: '09:00', end: '12:00' },
      { date: '2026-11-14', start: '08:00', end: '14:00' },
      { date: '2026-11-14', start: '09:00', end: '12:00' },
      { date: 'Saturday', start: '08:00', end: '12:00' },
    ],
    missing: ['No end date', ''],
  });
  assert.equal(draft.title, 'Big family garage sale');
  assert.equal(draft.saleType, 'Garage sale');
  assert.deepEqual(draft.tags, ['Tools', 'Furniture']);
  assert.deepEqual(draft.days, [
    { date: '2026-11-14', start: '08:00', end: '14:00' },
    { date: '2026-11-15', start: '09:00', end: '12:00' },
  ]);
  assert.equal(draft.hoursLater, false);
  // A street address wins over the area.
  assert.equal(draft.area, '');
  assert.equal(draft.addressLater, false);
  assert.deepEqual(draft.missing, ['No end date']);
});

test('cleanDraft marks hours and address as coming later', () => {
  const draft = cleanDraft({
    isSale: true,
    title: 'Estate sale',
    description: 'Whole house.',
    saleType: 'Estate sale',
    tags: [],
    address: '',
    area: 'Stonebridge Ranch, McKinney, TX',
    days: [
      { date: '2026-11-14', start: '08:00', end: '14:00' },
      { date: '2026-11-15', start: '', end: '' },
    ],
    missing: [],
  });
  assert.equal(draft.addressLater, true);
  assert.equal(draft.area, 'Stonebridge Ranch, McKinney, TX');
  assert.equal(draft.hoursLater, true);
  assert.deepEqual(draft.days, [
    { date: '2026-11-14', start: '', end: '' },
    { date: '2026-11-15', start: '', end: '' },
  ]);
  // No address and no area: nothing to place, so not "coming later".
  assert.equal(cleanDraft({ address: '', area: '' }).addressLater, false);
});

test('draftFromPost parses the structured reply and handles refusals', async () => {
  const reply = (stopReason, text) => ({
    beta: {
      messages: {
        create: async (params) => {
          assert.equal(params.model, 'claude-sonnet-5-5');
          assert.equal(params.output_config.format.type, 'json_schema');
          return { stop_reason: stopReason, content: [{ type: 'text', text }] };
        },
      },
    },
  });
  const input = read(admin, { text: postText, today: '2026-11-10' });
  const draft = await draftFromPost(
    reply('end_turn', JSON.stringify({ isSale: true, title: 'Sale', description: 'Stuff', saleType: 'Yard sale', tags: [], address: '', days: [], missing: [] })),
    input,
  );
  assert.equal(draft.saleType, 'Yard sale');
  await assert.rejects(draftFromPost(reply('refusal', ''), input), /could not read/);
  await assert.rejects(draftFromPost(reply('end_turn', 'not json'), input), /unexpected/);
});
