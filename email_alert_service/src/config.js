const path = require('path');
const dotenv = require('dotenv');

dotenv.config({ path: path.resolve(__dirname, '..', '.env') });

function parseEmailList(raw) {
  if (!raw) return [];
  if (Array.isArray(raw)) {
    return raw.map((e) => String(e).trim()).filter(Boolean);
  }
  return String(raw)
    .split(',')
    .map((e) => e.trim())
    .filter(Boolean);
}

function parseBool(raw, defaultValue = false) {
  if (raw === undefined || raw === null || raw === '') return defaultValue;
  return String(raw).trim().toLowerCase() === 'true';
}

const port = Number.parseInt(process.env.MAIL_PORT || '465', 10);
const encryption = (process.env.MAIL_ENCRYPTION || 'ssl').trim().toLowerCase();

const config = {
  server: {
    port: Number.parseInt(process.env.PORT || '3001', 10),
    dryRun: parseBool(process.env.DRY_RUN, true),
    apiSecret: (process.env.ALERT_API_SECRET || '').trim(),
  },
  inventory: {
    lowStockThreshold: Number.parseInt(process.env.LOW_STOCK_THRESHOLD || '5', 10),
    itemsPath: (process.env.FIREBASE_ITEMS_PATH || 'vijaya_holding/items').replace(/^\/+|\/+$/g, ''),
  },
  scheduler: {
    enabled: parseBool(process.env.ENABLE_SCHEDULER, false),
    cronSchedule: (process.env.CRON_SCHEDULE || '0 9 * * *').trim(),
    timezone: (process.env.CRON_TIMEZONE || 'Asia/Colombo').trim(),
  },
  mail: {
    driver: (process.env.MAIL_DRIVER || 'smtp').trim(),
    host: (process.env.MAIL_HOST || 'email-smtp.us-east-1.amazonaws.com').trim(),
    port: Number.isNaN(port) ? 465 : port,
    secure: encryption === 'ssl' || port === 465,
    username: (process.env.MAIL_USERNAME || '').trim(),
    password: (process.env.MAIL_PASSWORD || '').trim(),
    fromAddress: (process.env.MAIL_ADDRESS || 'rype3-dtaas-platform@rype3.com').trim(),
    fromName: (process.env.MAIL_NAME || '').trim(),
    to: parseEmailList(process.env.MAIL_TO),
    cc: parseEmailList(process.env.MAIL_CC),
  },
  firebase: {
    dbUrl: (process.env.FIREBASE_DB_URL || 'https://queuefix-d8ec5-default-rtdb.firebaseio.com').replace(/\/+$/, ''),
    apiKey: (process.env.FIREBASE_API_KEY || '').trim(),
    authEmail: (process.env.FIREBASE_AUTH_EMAIL || '').trim(),
    authPassword: (process.env.FIREBASE_AUTH_PASSWORD || '').trim(),
  },
};

module.exports = { config, parseEmailList };
