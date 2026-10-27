// Finds sale photos that no sale uses: uploads abandoned before the sale was
// saved, photos left behind by a failed edit, or files a script uploaded
// without ever posting. Kept separate from index.js so it can be unit tested.

export const orphanAgeMs = 24 * 60 * 60 * 1000;

// salePhotos/{ownerId}/{saleId}/{fileName} → { ownerId, saleId }, or null.
export function parsePhotoPath(path) {
  const parts = path.split('/');
  if (parts.length !== 4 || parts[0] !== 'salePhotos') return null;
  const [, ownerId, saleId, fileName] = parts;
  if (!ownerId || !saleId || !fileName) return null;
  return { ownerId, saleId };
}

// Turns a Firebase Storage download URL back into its object path.
export function storagePathFromUrl(url) {
  try {
    const match = new URL(url).pathname.match(/\/o\/(.+)$/);
    return match ? decodeURIComponent(match[1]) : null;
  } catch {
    return null;
  }
}

/**
 * Picks which files to delete.
 *
 * @param files [{ path, createdAt: Date }]
 * @param salesById Map of saleId → sale data, or null when the sale doesn't
 *   exist. Every saleId in `files` must have an entry.
 * @param now The current time.
 * @returns the paths to delete.
 */
export function findOrphanPhotos(files, salesById, now) {
  return files
    .filter(({ path, createdAt }) => {
      if (now - createdAt < orphanAgeMs) return false;
      const parsed = parsePhotoPath(path);
      if (!parsed) return false;
      const sale = salesById.get(parsed.saleId);
      if (!sale || sale.ownerId !== parsed.ownerId) return true;
      const usedPaths = (sale.photoUrls ?? []).map(storagePathFromUrl);
      return !usedPaths.includes(path);
    })
    .map(({ path }) => path);
}
