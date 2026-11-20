// Turns city garage sale permits into BuyMour sales, so a new city has sales
// on the map before hosts start posting. Kept separate from index.js so it
// can be unit tested and dry-run from tool/import-city-permits.mjs.
//
// Each sale is saved as sales/permit-{city}-{permit number} and carries a
// `source` map ({ city, name, permit, items }) that the app uses to show item
// drawings instead of photos. To take one down, set `hidden: true` on it in
// the Firebase console; deleting it would let the next import bring it back.

const dayMs = 24 * 60 * 60 * 1000;
const timeZone = 'America/Chicago';

// Stops for a lookahead window, so a permit for next spring isn't shown now.
export const lookaheadDays = 21;

// When the permit doesn't list hours, the sale is shown as "Hours not
// listed" and kept on the map for the whole day.
const allDay = { start: 7 * 60, end: 18 * 60 };

export const cities = {
  mckinney: {
    name: 'City of McKinney',
    url: 'https://maps.mckinneytexas.org/mckinney/rest/services/MapServices/GarageSales/MapServer/0/query',
    where: () => '1=1',
    toPermit: mckinneyPermit,
  },
  arlington: {
    name: 'City of Arlington',
    url: 'https://gis2.arlingtontx.gov/agsext2/rest/services/CommunityServices/GarageSalePermit/MapServer/0/query',
    where: (now) => `EndDate >= DATE '${isoDate(new Date(now - 2 * dayMs))}'`,
    toPermit: arlingtonPermit,
  },
  // Oklahoma City's open data: current and upcoming permits only.
  okc: {
    name: 'City of Oklahoma City',
    url: 'https://utility.arcgis.com/usrsvcs/servers/a2b13b6db7804ea98482ca085e2783db/rest/services/OpenData/Licensing_Permits/FeatureServer/0/query',
    where: () => '1=1',
    toPermit: okcPermit,
  },
  // Active and upcoming permits only.
  cleburne: {
    name: 'City of Cleburne',
    url: 'https://maps.cleburne.net/arcgis/rest/services/Datastore_GISReporting/CityworksGarageSalePermitActive/MapServer/0/query',
    where: () => '1=1',
    toPermit: cleburnePermit,
  },
  pearland: {
    name: 'City of Pearland',
    url: 'https://services5.arcgis.com/iJ6DPCVBtManqbJU/arcgis/rest/services/Garage_Sales/FeatureServer/0/query',
    where: () => '1=1',
    toPermit: pearlandPermit,
  },
};

// An Oklahoma City permit covers three days in a row from its date; the host
// picks which of them to hold the sale.
const okcPermitDays = 3;

/** Fetches a city's permits as ArcGIS features, with lat/lng geometry. */
export async function fetchPermitFeatures(city, now = new Date()) {
  const params = new URLSearchParams({
    where: city.where(now),
    outFields: '*',
    outSR: '4326',
    returnGeometry: 'true',
    f: 'json',
  });
  const response = await fetch(`${city.url}?${params}`);
  if (!response.ok) throw new Error(`${city.name} permits: HTTP ${response.status}`);
  const body = await response.json();
  if (body.error) throw new Error(`${city.name} permits: ${body.error.message}`);
  return body.features ?? [];
}

/**
 * Turns one city's permit features into sales.
 *
 * @returns [{ id, data }] for permits whose sale hasn't ended and starts
 *   within the lookahead window. Dates in `data` are Date objects.
 */
export function permitSales(cityKey, features, now = new Date()) {
  const city = cities[cityKey];
  const sales = [];
  // Neighbors sometimes pull two permits for one sale; keep the first.
  const seen = new Set();
  for (const feature of features) {
    const permit = city.toPermit(feature);
    if (!permit) continue;
    const sale = saleFromPermit(cityKey, city, permit);
    if (!sale) continue;
    const { address, startsAt, endsAt } = sale.data;
    if (endsAt <= now) continue;
    if (startsAt - now > lookaheadDays * dayMs) continue;
    const key = `${address.toLowerCase()}|${isoDate(startsAt)}`;
    if (seen.has(key)) continue;
    seen.add(key);
    sales.push(sale);
  }
  return sales;
}

// A permit in one shape for both cities:
// { number, street, cityLine, lat, lng, firstDay, lastDay, hours, saleType,
//   description, items }. Days are 'YYYY-MM-DD'; hours in minutes or null.
function mckinneyPermit(feature) {
  const a = feature.attributes;
  if (!a.permit_number || !a.main_address || !feature.geometry) return null;
  if (!/issued/i.test(a.permit_status ?? '')) return null;
  if (a.SaleStartDate == null || a.SaleEndDate == null) return null;
  // The start date is local midnight; the end date is UTC midnight of the
  // last day, which reads as the evening before in Texas.
  const firstDay = localDate(a.SaleStartDate);
  const lastDay = isoDate(new Date(a.SaleEndDate));
  const start = parseClockTime(a.SaleStartTime);
  const end = parseClockTime(a.SaleEndTime);
  const items = new Set();
  const add = (field, item) => a[field] && items.add(item);
  add('ClothingBabyNursery', 'Kids');
  add('ClothingChildrenToys', 'Toys');
  add('ClothingGeneral', 'Clothing');
  add('ClothingOuter', 'Clothing');
  add('HouseholdFurniture', 'Furniture');
  add('KitchenCookware', 'Kitchen');
  add('KitchenDishesUtensils', 'Kitchen');
  add('KitchenAppliances', 'Appliances');
  add('ElectronicAppliances', 'Appliances');
  add('ElectronicGeneralAccessories', 'Electronics');
  add('ElectronicComputersTablets', 'Electronics');
  add('HouseholdArtDecorations', 'Decor');
  add('HouseholdBeddingLinens', 'Bedding');
  add('HouseholdBooksStationary', 'Books');
  add('EquipmentGardeningTools', 'Tools');
  add('EquipmentCampingSporting', 'Sports');
  add('EquipmentExercise', 'Fitness');
  add('MiscAntiquesCollectibles', 'Antiques');
  add('MiscHandbagsLuggagePurses', 'Purses');
  add('MiscYarnFabric', 'Crafts');
  add('MusicFilmCDsCassettes', 'Music');
  add('MusicFilmVinylRecords', 'Music');
  add('MusicFilmMusicalIntruments', 'Music');
  add('MusicFilmDVDs', 'Movies');
  return {
    number: a.permit_number,
    street: a.main_address,
    cityLine: a.main_address2 || 'McKinney, TX',
    lat: feature.geometry.y,
    lng: feature.geometry.x,
    firstDay,
    lastDay,
    hours: start != null && end != null && end > start ? { start, end } : null,
    saleType: /multi/i.test(a.SaleType ?? '') ? 'Community sale' : null,
    description: a.description ?? '',
    items: [...items],
  };
}

function arlingtonPermit(feature) {
  const a = feature.attributes;
  if (!a.PermitNumber || !a.FOLDERNAME || !feature.geometry) return null;
  if (/cancel|void|denied|withdr/i.test(a.STATUSDESC ?? '')) return null;
  const firstDay = usDate(a.StrStartDate);
  const lastDay = usDate(a.StrEndDate) ?? firstDay;
  if (!firstDay) return null;
  const items = new Set();
  for (const item of (a.SaleItems ?? '').split(',').map((part) => part.trim())) {
    const mapped = {
      Appliances: 'Appliances',
      Electronics: 'Electronics',
      Entertainment: 'Movies',
      Furniture: 'Furniture',
      Hobbies: 'Crafts',
      'Lawn Equipment': 'Tools',
      'Fitness Equipment': 'Fitness',
      'Baby/Kids Items': 'Kids',
      Clothing: 'Clothing',
      'Sporting Goods and Equipment': 'Sports',
      'Miscellaneous Household Items': 'Household',
    }[item];
    if (mapped) items.add(mapped);
  }
  return {
    number: a.PermitNumber,
    street: a.FOLDERNAME,
    cityLine: 'Arlington, TX',
    lat: feature.geometry.y,
    lng: feature.geometry.x,
    firstDay,
    lastDay,
    hours: null,
    saleType: null,
    description: '',
    items: [...items],
  };
}

// Oklahoma City publishes no permit number, so the date and street stand in
// for one. Each item is a "Yes"/"No" field.
function okcPermit(feature) {
  const a = feature.attributes;
  if (!a.Address || !feature.geometry) return null;
  const firstDay = /^\d{4}-\d{2}-\d{2}$/.test(a.Permit_Date ?? '') ? a.Permit_Date : null;
  if (!firstDay) return null;
  const [street, ...rest] = cleanText(a.Address).split(',');
  const cityLine = rest.join(',').trim() || 'Oklahoma City, OK';
  const lastDay = isoDate(new Date(Date.parse(`${firstDay}T00:00:00Z`) + (okcPermitDays - 1) * dayMs));
  const items = new Set();
  const add = (field, item) => /^yes$/i.test(a[field] ?? '') && items.add(item);
  add('Baby_Kid_Items', 'Kids');
  add('Clothing', 'Clothing');
  add('Furniture', 'Furniture');
  add('Kitchen_Items', 'Kitchen');
  add('Appliances', 'Appliances');
  add('Electronics', 'Electronics');
  add('Entertainment', 'Movies');
  add('Hobbies', 'Crafts');
  add('Lawn_Tools', 'Tools');
  add('Sporting_Goods', 'Sports');
  add('Fitness_Equipment', 'Fitness');
  add('Household_Items', 'Household');
  return {
    number: `${firstDay} ${street.trim()}`,
    street,
    cityLine,
    lat: feature.geometry.y,
    lng: feature.geometry.x,
    firstDay,
    lastDay,
    hours: null,
    saleType: null,
    description: 'The permit covers three days; the host picks which ones.',
    items: [...items],
  };
}

// Cleburne lists the address, the sale days, and nothing else.
function cleburnePermit(feature) {
  const a = feature.attributes;
  const isDay = (text) => /^\d{4}-\d{2}-\d{2}$/.test(text ?? '');
  if (a.CaseObjectID == null || !a.Address || !feature.geometry) return null;
  if (!isDay(a.StartDate)) return null;
  // "1407 EL CERRITO LN, CLEBURNE, TX, 76033"
  const [street, city, ...stateZip] = cleanText(a.Address).split(',').map((part) => part.trim());
  return {
    number: String(a.CaseObjectID),
    street,
    cityLine: city ? `${city}, ${stateZip.join(' ')}` : 'Cleburne, TX',
    lat: feature.geometry.y,
    lng: feature.geometry.x,
    firstDay: a.StartDate,
    lastDay: isDay(a.EndDate) ? a.EndDate : a.StartDate,
    hours: null,
    saleType: null,
    description: '',
    items: [],
  };
}

// Pearland lists the address (without the city) and the sale's start and
// end as moments; only their days are used. Its Status field only says
// whether the sale is on today, so future sales read "Inactive".
function pearlandPermit(feature) {
  const a = feature.attributes;
  if (!a.CASE_NUMBER || !a.F_ADDRESS || !feature.geometry) return null;
  if (/void|cancel|denied|withdr/i.test(a.STATUS_CODE ?? '')) return null;
  if (a.START == null) return null;
  const firstDay = localDate(a.START);
  return {
    number: a.CASE_NUMBER,
    street: a.F_ADDRESS,
    cityLine: 'Pearland, TX',
    lat: feature.geometry.y,
    lng: feature.geometry.x,
    firstDay,
    lastDay: a.END_ == null ? firstDay : localDate(a.END_),
    hours: null,
    saleType: null,
    description: '',
    items: [],
  };
}

// BuyMour item categories for each permit item.
const itemCategories = {
  Kids: 'Baby/kids',
  Toys: 'Baby/kids',
  Clothing: 'Clothing',
  Furniture: 'Furniture',
  Electronics: 'Electronics',
  Appliances: 'Electronics',
  Tools: 'Tools',
  Sports: 'Sporting goods',
  Fitness: 'Sporting goods',
  Antiques: 'Antiques',
};

function saleFromPermit(cityKey, city, permit) {
  if (!Number.isFinite(permit.lat) || !Number.isFinite(permit.lng)) return null;
  const days = daysBetween(permit.firstDay, permit.lastDay).slice(0, 7);
  if (days.length === 0) return null;
  const hours = permit.hours ?? allDay;
  const schedule = days.map((day) => ({
    startsAt: zonedTime(day, hours.start),
    endsAt: zonedTime(day, hours.end),
  }));

  const street = streetCase(permit.street);
  const cityLine = cityCase(permit.cityLine);
  const permitText = cleanText(permit.description);
  const type = permit.saleType ?? saleTypeFromText(permitText) ?? 'Garage sale';
  const categories = [
    ...new Set(permit.items.map((item) => itemCategories[item]).filter(Boolean)),
  ];
  if (categories.length === 0 || permit.items.some((item) => !itemCategories[item])) {
    categories.push('Household');
  }

  const descriptionParts = [];
  if (permitText) descriptionParts.push(permitText);
  if (permit.items.length > 0) {
    descriptionParts.push(`On the permit: ${permit.items.join(', ').toLowerCase()}.`);
  }
  if (descriptionParts.length === 0) {
    descriptionParts.push('The permit didn’t list what’s for sale.');
  }

  return {
    id: `permit-${cityKey}-${permit.number}`.replace(/[^A-Za-z0-9_-]/g, '-'),
    data: {
      title: `${type} on ${street.replace(/^\d+[A-Za-z]?\s+/, '')}`.slice(0, 100),
      address: `${street}, ${cityLine}`,
      unit: '',
      timeLabel: scheduleLabel(days, permit.hours),
      description: descriptionParts.join('\n\n').slice(0, 2000),
      categories,
      type,
      status: 'active',
      startsAt: schedule[0].startsAt,
      endsAt: schedule[schedule.length - 1].endsAt,
      ownerId: null,
      pinX: 0,
      pinY: 0,
      latitude: permit.lat,
      longitude: permit.lng,
      photoUrls: [],
      schedule,
      source: {
        city: cityKey,
        name: city.name,
        permit: permit.number,
        items: permit.items.slice(0, 6),
        hoursListed: permit.hours != null,
      },
    },
  };
}

function saleTypeFromText(text) {
  if (/\bestate\b/i.test(text)) return 'Estate sale';
  if (/\bmoving\b/i.test(text)) return 'Moving sale';
  if (/\bchurch\b/i.test(text)) return 'Church sale';
  if (/\b(neighborhood|community)\b/i.test(text)) return 'Community sale';
  if (/\byard sale\b/i.test(text)) return 'Yard sale';
  return null;
}

// "8am", "12pm", "8:30 AM" → minutes after midnight, or null.
export function parseClockTime(text) {
  const match = /^\s*(\d{1,2})(?::(\d{2}))?\s*([ap])\.?m\.?\s*$/i.exec(text ?? '');
  if (!match) return null;
  const hour = Number(match[1]);
  const minute = Number(match[2] ?? 0);
  if (hour < 1 || hour > 12 || minute > 59) return null;
  return ((hour % 12) + (/p/i.test(match[3]) ? 12 : 0)) * 60 + minute;
}

// "1418 MARSHALLDALE DRIVE" → "1418 Marshalldale Drive", keeping N/S/E/W,
// and "N MCKINLEY AVE" → "N McKinley Ave".
export function streetCase(text) {
  return cleanText(text)
    .toLowerCase()
    .replace(/\b([a-z])([a-z]*)/g, (word, first, rest) =>
      /^(n|s|e|w|ne|nw|se|sw)$/.test(word) ? word.toUpperCase() : first.toUpperCase() + rest,
    )
    .replace(/\bMc([a-z])/g, (_, letter) => `Mc${letter.toUpperCase()}`);
}

// "MCKINNEY, TX 75072" → "McKinney, TX 75072".
export function cityCase(text) {
  const [city, ...rest] = cleanText(text).split(',');
  return [streetCase(city), ...rest.map((part) => part.trim().toUpperCase())].join(', ');
}

function cleanText(text) {
  return String(text ?? '').replace(/\s+/g, ' ').trim();
}

function scheduleLabel(days, hours) {
  const dayLabel = (day) =>
    new Date(`${day}T12:00:00Z`).toLocaleDateString('en-US', {
      month: 'short',
      day: 'numeric',
      timeZone: 'UTC',
    });
  const timeLabel = (minutes) => {
    const hour = Math.floor(minutes / 60);
    const minute = minutes % 60;
    return `${hour % 12 || 12}${minute ? `:${String(minute).padStart(2, '0')}` : ''} ${hour < 12 ? 'AM' : 'PM'}`;
  };
  const first = dayLabel(days[0]);
  const last = dayLabel(days.at(-1));
  // "Oct 29–30" within a month, "Oct 31–Nov 1" across two.
  const range =
    days.length === 1
      ? first
      : first.split(' ')[0] === last.split(' ')[0]
        ? `${first}–${last.split(' ')[1]}`
        : `${first}–${last}`;
  if (!hours) return `${range} · Hours not listed`;
  return `${range} · ${timeLabel(hours.start)}–${timeLabel(hours.end)}`;
}

function isoDate(date) {
  return date.toISOString().slice(0, 10);
}

// The date in Texas at a moment, as 'YYYY-MM-DD'.
function localDate(ms) {
  return new Date(ms).toLocaleDateString('en-CA', { timeZone });
}

// "04/22/2023" → "2023-04-22".
function usDate(text) {
  const match = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(text ?? '');
  return match ? `${match[3]}-${match[1]}-${match[2]}` : null;
}

function daysBetween(firstDay, lastDay) {
  const days = [];
  const first = Date.parse(`${firstDay}T00:00:00Z`);
  const last = Math.max(first, Date.parse(`${lastDay}T00:00:00Z`));
  if (Number.isNaN(first) || Number.isNaN(last)) return days;
  for (let day = first; day <= last; day += dayMs) days.push(isoDate(new Date(day)));
  return days;
}

// The moment it is `minutes` after midnight on `day` in Texas.
export function zonedTime(day, minutes) {
  const wallClock = Date.parse(`${day}T00:00:00Z`) + minutes * 60 * 1000;
  const offsetAt = (ms) => {
    const parts = Object.fromEntries(
      new Intl.DateTimeFormat('en-US', {
        timeZone,
        hourCycle: 'h23',
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
        hour: '2-digit',
        minute: '2-digit',
      })
        .formatToParts(new Date(ms))
        .map(({ type, value }) => [type, value]),
    );
    const asUtc = Date.UTC(
      parts.year,
      parts.month - 1,
      parts.day,
      parts.hour,
      parts.minute,
    );
    return asUtc - ms;
  };
  const guess = wallClock - offsetAt(wallClock);
  return new Date(wallClock - offsetAt(guess));
}
