const { config } = require('./config');

let cachedIdToken = null;
let tokenExpiresAt = 0;

/**
 * Signs in to Firebase Auth via REST API (when FIREBASE_AUTH_EMAIL / PASSWORD are set)
 * so RTDB requests continue to work after hardened database.rules.json is deployed.
 */
async function getFirebaseIdToken(forceRefresh = false) {
  const { apiKey, authEmail, authPassword } = config.firebase;
  if (!apiKey || !authEmail || !authPassword) {
    return null;
  }

  const now = Date.now();
  if (!forceRefresh && cachedIdToken && now < tokenExpiresAt - 60_000) {
    return cachedIdToken;
  }

  const res = await fetch(
    `https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=${encodeURIComponent(apiKey)}`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        email: authEmail,
        password: authPassword,
        returnSecureToken: true,
      }),
    }
  );

  if (!res.ok) {
    const errText = await res.text();
    throw new Error(`Firebase Auth failed (${res.status}): ${errText}`);
  }

  const data = await res.json();
  cachedIdToken = data.idToken;
  const expiresInSec = Number.parseInt(data.expiresIn || '3600', 10);
  tokenExpiresAt = now + expiresInSec * 1000;
  return cachedIdToken;
}

/**
 * Parses numeric stock quantity from an item record (supports both `quantity` and `itemQuantity`).
 */
function parseItemQuantity(item) {
  if (!item || typeof item !== 'object') return 0;
  const raw = item.quantity !== undefined && item.quantity !== null && String(item.quantity).trim() !== ''
    ? item.quantity
    : item.itemQuantity;

  if (typeof raw === 'number' && Number.isFinite(raw)) {
    return raw;
  }
  const cleaned = String(raw ?? '0').replace(/[^0-9.-]/g, '');
  const parsed = Number.parseFloat(cleaned);
  return Number.isFinite(parsed) ? parsed : 0;
}

/**
 * Fetches all items from Firebase Realtime Database (`vijaya_holding/items`).
 */
async function fetchAllItems() {
  const buildUrl = async (forceRefresh = false) => {
    const token = await getFirebaseIdToken(forceRefresh);
    const url = new URL(`${config.firebase.dbUrl}/${config.inventory.itemsPath}.json`);
    if (token) {
      url.searchParams.set('auth', token);
    }
    return url.toString();
  };

  let res = await fetch(await buildUrl(false));
  if (res.status === 401 && config.firebase.authEmail) {
    res = await fetch(await buildUrl(true));
  }

  if (!res.ok) {
    throw new Error(`Failed to fetch items from Firebase RTDB (HTTP ${res.status})`);
  }

  const data = await res.json();
  if (!data || typeof data !== 'object') {
    return [];
  }

  const items = [];
  for (const [key, val] of Object.entries(data)) {
    if (!val || typeof val !== 'object') continue;
    const qty = parseItemQuantity(val);
    items.push({
      key,
      sku: String(val.sku || val.item_code || '').trim() || 'N/A',
      name: String(val.item_name || val.itemName || 'Unnamed Item').trim(),
      category: String(val.category || 'Uncategorized').trim(),
      model: String(val.model || val.itemModel || '').trim(),
      location: String(val.location || '').trim(),
      uom: String(val.uom || '').trim(),
      quantity: qty,
      price: String(val.price || val.itemRetailPrice || '').trim(),
      updatedAt: val.updated_at || val.timestamp || val.created_at || null,
      updatedBy: String(val.updated_by || val.user || '').trim(),
    });
  }

  return items;
}

/**
 * Returns all items whose stock quantity is strictly below `threshold` (default: 5),
 * sorted from lowest quantity (0 / out of stock) upward.
 */
async function fetchLowStockItems(threshold = config.inventory.lowStockThreshold) {
  const allItems = await fetchAllItems();
  return allItems
    .filter((item) => item.quantity < threshold)
    .sort((a, b) => a.quantity - b.quantity || a.name.localeCompare(b.name));
}

module.exports = {
  fetchAllItems,
  fetchLowStockItems,
  parseItemQuantity,
};
