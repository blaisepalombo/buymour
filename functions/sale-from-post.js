// Turns the text and photos of a sale post (read on the admin's phone) into a
// clean BuyMour draft with Claude. Only the import accounts below may call it.

// The accounts allowed to import posts come from the IMPORT_ADMIN_EMAILS
// secret (comma-separated), so no personal email is in the code. The app
// checks hashes of the same emails (lib/post_import.dart).
export function parseAdminEmails(value) {
  return new Set(
    String(value ?? '')
      .split(',')
      .map((email) => email.trim().toLowerCase())
      .filter(Boolean),
  );
}

export const saleTypes = [
  'Garage sale',
  'Yard sale',
  'Estate sale',
  'Community sale',
  'Moving sale',
  'Church sale',
  'Other',
];

export const saleTags = [
  'Tools',
  'Electronics',
  'Furniture',
  'Antiques',
  'Collectibles',
  'Clothing',
  'Baby/kids',
  'Automotive',
  'Sporting goods',
  'Household',
];

export const maxPostTextLength = 20000;
export const maxPostImages = 4;
const maxImageBase64Length = 2_000_000; // about 1.5 MB per photo
const imageTypes = new Set(['image/jpeg', 'image/png', 'image/webp', 'image/gif']);

export const draftSchema = {
  type: 'object',
  properties: {
    isSale: {
      type: 'boolean',
      description: 'False when the post is not a garage, yard, estate, or similar sale.',
    },
    title: { type: 'string', description: 'Short listing title, at most 60 characters.' },
    description: { type: 'string', description: 'Clean listing description.' },
    saleType: { type: 'string', enum: saleTypes },
    tags: { type: 'array', items: { type: 'string', enum: saleTags } },
    address: {
      type: 'string',
      description: 'Street address with city and state, or an empty string if the post has none.',
    },
    area: {
      type: 'string',
      description:
        'When there is no street address: the neighborhood and city, or just the city, with the state. Otherwise an empty string.',
    },
    days: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          date: { type: 'string', description: 'YYYY-MM-DD' },
          start: { type: 'string', description: '24-hour HH:MM, or an empty string if the hours are not given' },
          end: { type: 'string', description: '24-hour HH:MM, or an empty string if the hours are not given' },
        },
        required: ['date', 'start', 'end'],
        additionalProperties: false,
      },
    },
    missing: {
      type: 'array',
      description: 'Plain-language notes on anything the post did not say clearly.',
      items: { type: 'string' },
    },
  },
  required: ['isSale', 'title', 'description', 'saleType', 'tags', 'address', 'area', 'days', 'missing'],
  additionalProperties: false,
};

export const systemPrompt = `You turn a garage sale post that someone saw on social media into a clean listing for BuyMour, a garage sale map app.

The input is the visible text of a web page (it may include menus, comments, and other posts around the sale) and sometimes photos from the post, such as a flyer.

Rules:
- Use only facts from the post or its photos. Never invent an address, a date, a time, or an item.
- Ignore comments, ads, and other posts on the page. Use the main sale post.
- Write the title and description in your own words; do not copy the post's wording. The description is 2 to 4 short sentences about what is for sale and anything a shopper needs to know (cash only, early birds, parking). Plain text, no emoji, no hashtags, no phone numbers, and no names of private people.
- Pick the closest sale type and up to 4 tags from the allowed lists, based on the items mentioned or shown.
- Resolve dates like "this Saturday" against today's date. When a post has no year, use the next upcoming date. Use 24-hour times.
- Many posts share the address or hours later ("address TBA", "times TBD"). If the hours are not given for a day, keep the day with empty start and end. If there is no street address, leave address empty and put the neighborhood or city in area. Never guess a street address.
- If something is unclear or absent (address, hours, dates), add a short note to missing.
- If the post is not a sale, set isSale to false and leave the other fields empty.`;

/** Checks the request and returns clean input, or throws a message to show. */
export function readRequest(auth, data, adminEmails = new Set()) {
  const email = auth?.token?.email?.toLowerCase();
  if (!auth || !email || auth.token.email_verified !== true || !adminEmails.has(email)) {
    throw new RequestError('permission-denied', 'Only the BuyMour admin account can import posts.');
  }
  const text = typeof data?.text === 'string' ? data.text.trim() : '';
  if (text.length < 20) {
    throw new RequestError('invalid-argument', 'There was not enough text on that page to read a sale.');
  }
  const today = typeof data?.today === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(data.today)
    ? data.today
    : new Date().toISOString().slice(0, 10);
  const sourceUrl = typeof data?.sourceUrl === 'string' ? data.sourceUrl.slice(0, 500) : '';
  const images = (Array.isArray(data?.images) ? data.images : [])
    .filter((image) =>
      image &&
      imageTypes.has(image.mimeType) &&
      typeof image.data === 'string' &&
      image.data.length > 0 &&
      image.data.length <= maxImageBase64Length)
    .slice(0, maxPostImages);
  return { text: text.slice(0, maxPostTextLength), today, sourceUrl, images };
}

export class RequestError extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

/** The user message: photos first, then the page text. */
export function buildContent({ text, today, sourceUrl, images }) {
  return [
    ...images.map((image) => ({
      type: 'image',
      source: { type: 'base64', media_type: image.mimeType, data: image.data },
    })),
    {
      type: 'text',
      text: `Today is ${today}.${sourceUrl ? ` The post's link: ${sourceUrl}` : ''}\n\n<page_text>\n${text}\n</page_text>`,
    },
  ];
}

const datePattern = /^\d{4}-\d{2}-\d{2}$/;
const timePattern = /^([01]\d|2[0-3]):[0-5]\d$/;

/** Keeps only values the app can use, whatever the model returned. */
export function cleanDraft(raw) {
  const draft = raw && typeof raw === 'object' ? raw : {};
  const text = (value, max) => (typeof value === 'string' ? value.trim().slice(0, max) : '');
  const datedDays = (Array.isArray(draft.days) ? draft.days : [])
    .filter((day) => day && datePattern.test(day.date))
    .sort((a, b) => a.date.localeCompare(b.date))
    .filter((day, index, all) => index === 0 || all[index - 1].date !== day.date)
    .slice(0, 7);
  const hasHours = (day) =>
    timePattern.test(day.start) && timePattern.test(day.end) && day.end > day.start;
  // If any day is missing its hours, the hours come later for the whole sale.
  const hoursLater = datedDays.length > 0 && !datedDays.every(hasHours);
  const days = datedDays.map(({ date, start, end }) =>
    hoursLater ? { date, start: '', end: '' } : { date, start, end });
  const address = text(draft.address, 200);
  const area = address ? '' : text(draft.area, 200);
  return {
    isSale: draft.isSale === true,
    title: text(draft.title, 80),
    description: text(draft.description, 2000),
    saleType: saleTypes.includes(draft.saleType) ? draft.saleType : 'Garage sale',
    tags: [...new Set((Array.isArray(draft.tags) ? draft.tags : []).filter((tag) => saleTags.includes(tag)))].slice(0, 4),
    address,
    area,
    addressLater: address === '' && area !== '',
    hoursLater,
    days,
    missing: (Array.isArray(draft.missing) ? draft.missing : [])
      .filter((note) => typeof note === 'string' && note.trim())
      .map((note) => note.trim().slice(0, 200))
      .slice(0, 5),
  };
}

/** Asks Claude for the draft. `client` is an Anthropic SDK client. */
export async function draftFromPost(client, input) {
  const response = await client.beta.messages.create({
    model: 'claude-sonnet-5-5',
    max_tokens: 4000,
    betas: ['server-side-fallback-2026-07-01'],
    fallbacks: 'default',
    system: systemPrompt,
    output_config: {
      effort: 'low',
      format: { type: 'json_schema', schema: draftSchema },
    },
    messages: [{ role: 'user', content: buildContent(input) }],
  });
  if (response.stop_reason === 'refusal') {
    throw new RequestError('failed-precondition', 'Claude could not read that post. Try another one.');
  }
  if (response.stop_reason === 'max_tokens') {
    throw new RequestError('internal', 'That post was too long to read. Try again.');
  }
  const textBlock = response.content.find((block) => block.type === 'text');
  let parsed;
  try {
    parsed = JSON.parse(textBlock?.text ?? '');
  } catch {
    throw new RequestError('internal', 'Claude sent back something unexpected. Try again.');
  }
  return cleanDraft(parsed);
}
