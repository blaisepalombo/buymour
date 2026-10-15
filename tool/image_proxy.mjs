import dns from 'node:dns/promises';
import http from 'node:http';
import net from 'node:net';

const host = '127.0.0.1';
const port = Number(process.env.BUYMOUR_IMAGE_PROXY_PORT || 6304);
const maxBytes = 10 * 1024 * 1024;
const allowedOrigins = new Set([
  'http://127.0.0.1:6302',
  'http://localhost:6302',
]);

function isPrivateAddress(address) {
  if (net.isIPv4(address)) {
    const [a, b] = address.split('.').map(Number);
    return a === 0 || a === 10 || a === 127 ||
      (a === 169 && b === 254) ||
      (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) || a >= 224;
  }
  const normalized = address.toLowerCase();
  return normalized === '::1' || normalized.startsWith('fc') ||
    normalized.startsWith('fd') || normalized.startsWith('fe8') ||
    normalized.startsWith('fe9') || normalized.startsWith('fea') ||
    normalized.startsWith('feb');
}

async function validateRemoteUrl(rawUrl) {
  const url = new URL(rawUrl);
  if (url.protocol !== 'https:' && url.protocol !== 'http:') {
    throw new Error('Only web image URLs are supported.');
  }
  if (!url.hostname || url.username || url.password) {
    throw new Error('Invalid image URL.');
  }
  const addresses = await dns.lookup(url.hostname, { all: true });
  if (!addresses.length || addresses.some(({ address }) => isPrivateAddress(address))) {
    throw new Error('Private network addresses are not allowed.');
  }
  return url;
}

async function fetchImage(rawUrl, redirectCount = 0) {
  if (redirectCount > 4) throw new Error('Too many redirects.');
  const url = await validateRemoteUrl(rawUrl);
  const response = await fetch(url, {
    redirect: 'manual',
    headers: {
      Accept: 'image/avif,image/webp,image/png,image/jpeg,image/gif,*/*;q=0.5',
      'User-Agent': 'BuyMour private listing importer',
    },
    signal: AbortSignal.timeout(12000),
  });

  if (response.status >= 300 && response.status < 400) {
    const location = response.headers.get('location');
    if (!location) throw new Error('Image redirect had no destination.');
    return fetchImage(new URL(location, url).toString(), redirectCount + 1);
  }
  if (!response.ok) throw new Error(`Image source returned ${response.status}.`);

  const contentType = (response.headers.get('content-type') || '')
    .split(';')[0].trim().toLowerCase();
  if (!contentType.startsWith('image/')) {
    throw new Error('The dropped link did not point to an image.');
  }
  const declaredSize = Number(response.headers.get('content-length') || 0);
  if (declaredSize > maxBytes) throw new Error('Image is larger than 10 MB.');

  const chunks = [];
  let total = 0;
  for await (const chunk of response.body) {
    total += chunk.length;
    if (total > maxBytes) throw new Error('Image is larger than 10 MB.');
    chunks.push(chunk);
  }
  return { bytes: Buffer.concat(chunks), contentType };
}

const server = http.createServer(async (request, response) => {
  const origin = request.headers.origin;
  if (origin && allowedOrigins.has(origin)) {
    response.setHeader('Access-Control-Allow-Origin', origin);
    response.setHeader('Vary', 'Origin');
  }
  response.setHeader('Cache-Control', 'no-store');
  if (request.method === 'OPTIONS') {
    response.writeHead(204, {
      'Access-Control-Allow-Methods': 'GET, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type',
    });
    response.end();
    return;
  }

  try {
    const requestUrl = new URL(request.url, `http://${host}:${port}`);
    if (request.method !== 'GET' || requestUrl.pathname !== '/image') {
      response.writeHead(404).end('Not found');
      return;
    }
    if (origin && !allowedOrigins.has(origin)) {
      response.writeHead(403).end('Origin not allowed');
      return;
    }
    const remoteUrl = requestUrl.searchParams.get('url');
    if (!remoteUrl) throw new Error('Missing image URL.');
    const image = await fetchImage(remoteUrl);
    response.writeHead(200, {
      'Content-Type': image.contentType,
      'Content-Length': image.bytes.length,
    });
    response.end(image.bytes);
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Could not fetch image.';
    response.writeHead(422, { 'Content-Type': 'text/plain; charset=utf-8' });
    response.end(message);
  }
});

server.listen(port, host, () => {
  console.log(`BuyMour image proxy listening at http://${host}:${port}`);
});
