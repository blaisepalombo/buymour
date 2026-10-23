// Seeds the local Firestore emulator with BuyMour's sample sales, moved to
// the coming days, for screenshots and demos. The samples live in
// tool/demo-sales.json (copied from production before they were removed
// there on October 23, 2026); their photos are still in production Storage.
// Never writes to production.
//
// Usage:
//   npx firebase-tools emulators:start --only firestore,auth --project buymour
//   node tool/seed-demo-sales.mjs
//   flutter run -d web-server --dart-define=BUYMOUR_USE_EMULATORS=true

import { readFile } from 'node:fs/promises';

const project = 'buymour';
const emulator = `http://127.0.0.1:8080/v1/projects/${project}/databases/(default)/documents`;
const dayMs = 24 * 60 * 60 * 1000;

const samples = JSON.parse(
  await readFile(new URL('./demo-sales.json', import.meta.url), 'utf8'),
);
if (samples.length === 0) throw new Error('No sample sales found.');

// Spread the samples over the next few days, starting tomorrow.
const today = new Date();
today.setHours(0, 0, 0, 0);

const shiftTimestamp = (value, offsetMs) => ({
  timestampValue: new Date(Date.parse(value.timestampValue) + offsetMs).toISOString(),
});

for (const [index, doc] of samples.entries()) {
  const fields = structuredClone(doc.fields);
  const originalStart = new Date(fields.startsAt.timestampValue);
  const originalDay = new Date(originalStart);
  originalDay.setHours(0, 0, 0, 0);
  const targetDay = today.getTime() + (1 + (index % 4)) * dayMs;
  const offset = targetDay - originalDay.getTime();

  fields.startsAt = shiftTimestamp(fields.startsAt, offset);
  fields.endsAt = shiftTimestamp(fields.endsAt, offset);
  fields.status = { stringValue: 'active' };
  for (const entry of fields.schedule?.arrayValue?.values ?? []) {
    const day = entry.mapValue.fields;
    day.startsAt = shiftTimestamp(day.startsAt, offset);
    day.endsAt = shiftTimestamp(day.endsAt, offset);
  }

  const { id } = doc;
  const write = await fetch(`${emulator}/sales/${id}`, {
    method: 'PATCH',
    // The emulator treats "owner" as an admin token and skips security rules.
    headers: { Authorization: 'Bearer owner', 'Content-Type': 'application/json' },
    body: JSON.stringify({ fields }),
  });
  if (!write.ok) throw new Error(`Could not seed ${id}: ${write.status} ${await write.text()}`);
  console.log(`Seeded ${id}: ${fields.title.stringValue}`);
}
