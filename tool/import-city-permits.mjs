// Dry run of the nightly city permit import (importCityPermits in
// functions/index.js): fetches the permits and prints the sales it would
// save. Never writes anything.
//
// Usage:
//   node tool/import-city-permits.mjs            # summary
//   node tool/import-city-permits.mjs --json     # every sale, in full

import { cities, fetchPermitFeatures, permitSales } from '../functions/city-permits.js';

const now = new Date();
const showJson = process.argv.includes('--json');
const all = [];
for (const cityKey of Object.keys(cities)) {
  const features = await fetchPermitFeatures(cities[cityKey], now);
  const sales = permitSales(cityKey, features, now);
  all.push(...sales);
  console.log(`${cities[cityKey].name}: ${features.length} permits, ${sales.length} upcoming sales`);
  if (showJson) continue;
  for (const { data } of sales) {
    console.log(`  ${data.timeLabel.padEnd(28)} ${data.type.padEnd(15)} ${data.address}`);
    console.log(`  ${''.padEnd(28)} ${data.source.items.join(', ') || '(no items listed)'}`);
  }
}
if (showJson) console.log(JSON.stringify(all, null, 2));
