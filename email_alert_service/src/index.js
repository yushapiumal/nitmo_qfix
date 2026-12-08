const express = require('express');
const cors = require('cors');
const cron = require('node-cron');
const { config } = require('./config');
const { fetchLowStockItems, parseItemQuantity } = require('./firebaseClient');
const {
  buildSingleItemLowStockEmail,
  buildLowStockSummaryEmail,
  sendEmail,
} = require('./mailer');

const app = express();
app.use(cors());
app.use(express.json({ limit: '1mb' }));

// Tracks recently alerted item keys to prevent duplicate spam on rapid stock updates
const recentItemAlerts = new Map();
const ITEM_ALERT_COOLDOWN_MS = 60 * 60 * 1000; // 1 hour

function requireApiKey(req, res, next) {
  if (!config.server.apiSecret) {
    return next();
  }
  const provided = String(req.headers['x-api-key'] || '').trim();
  if (provided !== config.server.apiSecret) {
    return res.status(401).json({ ok: false, error: 'Unauthorized: invalid x-api-key header' });
  }
  return next();
}

function resolveThreshold(raw) {
  if (raw === undefined || raw === null || raw === '') {
    return config.inventory.lowStockThreshold;
  }
  const parsed = Number.parseInt(String(raw), 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : config.inventory.lowStockThreshold;
}

function resolveDryRun(raw) {
  if (raw === undefined || raw === null) return config.server.dryRun;
  if (typeof raw === 'boolean') return raw;
  return String(raw).trim().toLowerCase() === 'true';
}

/**
 * GET /health
 * Returns service status without exposing credentials.
 */
app.get('/health', (_req, res) => {
  res.json({
    ok: true,
    service: 'wijaya-low-stock-email-service',
    dryRun: config.server.dryRun,
    lowStockThreshold: config.inventory.lowStockThreshold,
    smtpHost: config.mail.host,
    smtpPort: config.mail.port,
    fromAddress: config.mail.fromAddress,
    recipientConfigured: config.mail.to.length > 0,
    ccCount: config.mail.cc.length,
    schedulerEnabled: config.scheduler.enabled,
  });
});

/**
 * GET /api/low-stock/preview?threshold=5
 * Lists all items currently below threshold WITHOUT sending any email.
 */
app.get('/api/low-stock/preview', requireApiKey, async (req, res) => {
  try {
    const threshold = resolveThreshold(req.query.threshold);
    const items = await fetchLowStockItems(threshold);
    res.json({
      ok: true,
      threshold,
      count: items.length,
      outOfStockCount: items.filter((i) => i.quantity <= 0).length,
      items,
    });
  } catch (err) {
    console.error('Preview error:', err.message);
    res.status(500).json({ ok: false, error: err.message });
  }
});

/**
 * GET /api/low-stock/preview-email?threshold=5(&sample=true)
 * Renders the exact Daily Reorder Alert HTML email in the browser WITHOUT sending any email.
 */
app.get('/api/low-stock/preview-email', requireApiKey, async (req, res) => {
  try {
    const threshold = resolveThreshold(req.query.threshold);
    const useSample = String(req.query.sample || '').toLowerCase() === 'true';

    const items = useSample
      ? [
          { key: 's1', sku: 'CAP-LG-25UF-01', name: 'Start Capacitor 25uF 450V', category: 'Capacitors', location: 'Rack A1', uom: 'pcs', quantity: 0 },
          { key: 's2', sku: 'REL-OM-12V-02', name: 'Omron Relay 12V DC 10A', category: 'Relays', location: 'Rack B2', uom: 'pcs', quantity: 2 },
          { key: 's3', sku: 'FUS-CER-15A-03', name: 'Ceramic Fuse 15A', category: 'Fuses', location: 'Rack C4', uom: 'pcs', quantity: 4 },
        ]
      : await fetchLowStockItems(threshold);

    const { subject, html } = buildLowStockSummaryEmail(items, threshold);
    const headerBanner = `
      <div style="max-width:900px;margin:0 auto 16px;padding:12px 16px;background:#0f172a;color:#e2e8f0;border-radius:10px;font-family:Arial,sans-serif;font-size:13px;line-height:1.6;">
        <div style="font-weight:700;color:#38bdf8;margin-bottom:4px;">LOCAL EMAIL TEMPLATE PREVIEW (NO EMAIL SENT)</div>
        <div><strong>From:</strong> ${config.mail.fromName ? `${config.mail.fromName} &lt;${config.mail.fromAddress}&gt;` : config.mail.fromAddress}</div>
        <div><strong>To:</strong> ${config.mail.to.join(', ') || '(not set)'}</div>
        <div><strong>CC:</strong> ${config.mail.cc.join(', ') || '(none)'}</div>
        <div><strong>Subject:</strong> ${subject}</div>
      </div>`;

    const previewPage = html.replace('<body', '<body').replace(/(<body[^>]*>)/i, `$1${headerBanner}`);
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.send(previewPage);
  } catch (err) {
    console.error('Preview email error:', err.message);
    res.status(500).send(`<pre>Error generating email preview: ${err.message}</pre>`);
  }
});

/**
 * POST /api/low-stock/send-summary
 * Fetches all items with quantity < threshold (default 5) and sends one summary report email.
 * Body (optional): { to, cc, threshold, dryRun }
 */
app.post('/api/low-stock/send-summary', requireApiKey, async (req, res) => {
  try {
    const threshold = resolveThreshold(req.body?.threshold);
    const dryRun = resolveDryRun(req.body?.dryRun);
    const items = await fetchLowStockItems(threshold);

    if (items.length === 0) {
      return res.json({
        ok: true,
        sent: false,
        message: `No items found with quantity below ${threshold}.`,
        count: 0,
      });
    }

    const { subject, html, text } = buildLowStockSummaryEmail(items, threshold);
    const result = await sendEmail({
      to: req.body?.to,
      cc: req.body?.cc,
      subject,
      html,
      text,
      dryRun,
    });

    res.json({
      ok: true,
      threshold,
      itemCount: items.length,
      ...result,
    });
  } catch (err) {
    console.error('Send summary error:', err.message);
    res.status(500).json({ ok: false, error: err.message });
  }
});

/**
 * POST /api/low-stock/alert-item
 * Instant single-item alert endpoint (for Flutter app or Web Dashboard when stock drops < 5).
 * Body: { key, sku, item_name|name, quantity, previous_qty, category, model, location, uom, updated_by, to, cc, dryRun, force }
 */
app.post('/api/low-stock/alert-item', requireApiKey, async (req, res) => {
  try {
    const body = req.body || {};
    const threshold = resolveThreshold(body.threshold);
    const dryRun = resolveDryRun(body.dryRun);
    const force = body.force === true;

    const quantity = parseItemQuantity(body);
    if (quantity >= threshold) {
      return res.json({
        ok: true,
        sent: false,
        skipped: true,
        reason: `Quantity (${quantity}) is not below threshold (${threshold}).`,
      });
    }

    const itemKey = String(body.key || body._key || body.sku || body.name || body.item_name || '').trim();
    const now = Date.now();
    if (!force && itemKey) {
      const lastSentAt = recentItemAlerts.get(itemKey);
      if (lastSentAt && now - lastSentAt < ITEM_ALERT_COOLDOWN_MS) {
        return res.json({
          ok: true,
          sent: false,
          skipped: true,
          reason: 'Alert already triggered recently for this item (cooldown active).',
        });
      }
    }

    const item = {
      key: itemKey,
      sku: String(body.sku || body.item_code || 'N/A').trim(),
      name: String(body.item_name || body.name || 'Unnamed Item').trim(),
      category: String(body.category || 'Uncategorized').trim(),
      model: String(body.model || '').trim(),
      location: String(body.location || '').trim(),
      uom: String(body.uom || '').trim(),
      quantity,
      updatedBy: String(body.updated_by || body.updatedBy || body.user || '').trim(),
    };

    const { subject, html, text } = buildSingleItemLowStockEmail(item, threshold);
    const result = await sendEmail({
      to: body.to,
      cc: body.cc,
      subject,
      html,
      text,
      dryRun,
    });

    if (itemKey && result.sent) {
      recentItemAlerts.set(itemKey, now);
    }

    res.json({
      ok: true,
      item,
      ...result,
    });
  } catch (err) {
    console.error('Alert item error:', err.message);
    res.status(500).json({ ok: false, error: err.message });
  }
});

/**
 * POST /api/low-stock/send-per-item
 * Sends an individual email for each low-stock item (< threshold), up to `maxEmails` (default 20)
 * to prevent accidental inbox flooding.
 */
app.post('/api/low-stock/send-per-item', requireApiKey, async (req, res) => {
  try {
    const threshold = resolveThreshold(req.body?.threshold);
    const dryRun = resolveDryRun(req.body?.dryRun);
    const maxEmails = Math.min(
      Math.max(Number.parseInt(String(req.body?.maxEmails || '20'), 10) || 20, 1),
      100
    );

    const items = await fetchLowStockItems(threshold);
    if (items.length === 0) {
      return res.json({
        ok: true,
        sentCount: 0,
        totalLowStock: 0,
        message: `No items found with quantity below ${threshold}.`,
      });
    }

    const batch = items.slice(0, maxEmails);
    const results = [];

    for (const item of batch) {
      const { subject, html, text } = buildSingleItemLowStockEmail(item, threshold);
      const r = await sendEmail({
        to: req.body?.to,
        cc: req.body?.cc,
        subject,
        html,
        text,
        dryRun,
      });
      results.push({ key: item.key, sku: item.sku, name: item.name, quantity: item.quantity, ...r });
    }

    res.json({
      ok: true,
      dryRun,
      threshold,
      totalLowStock: items.length,
      processedCount: batch.length,
      truncated: items.length > batch.length,
      results,
    });
  } catch (err) {
    console.error('Send per-item error:', err.message);
    res.status(500).json({ ok: false, error: err.message });
  }
});

// Optional scheduled daily low-stock report (OFF by default unless ENABLE_SCHEDULER=true)
if (config.scheduler.enabled) {
  if (!cron.validate(config.scheduler.cronSchedule)) {
    console.error(`Invalid CRON_SCHEDULE: ${config.scheduler.cronSchedule}`);
  } else {
    cron.schedule(
      config.scheduler.cronSchedule,
      async () => {
        try {
          const items = await fetchLowStockItems(config.inventory.lowStockThreshold);
          if (items.length === 0) {
            console.log('[Scheduler] No low-stock items found.');
            return;
          }
          const { subject, html, text } = buildLowStockSummaryEmail(
            items,
            config.inventory.lowStockThreshold
          );
          const result = await sendEmail({ subject, html, text });
          console.log('[Scheduler] Low-stock report result:', {
            sent: result.sent,
            dryRun: result.dryRun,
            itemCount: items.length,
            subject: result.subject,
          });
        } catch (err) {
          console.error('[Scheduler] Failed to process low-stock report:', err.message);
        }
      },
      { timezone: config.scheduler.timezone }
    );
    console.log(
      `[Scheduler] Enabled (${config.scheduler.cronSchedule}, tz=${config.scheduler.timezone}, dryRun=${config.server.dryRun})`
    );
  }
}

if (require.main === module) {
  app.listen(config.server.port, () => {
    console.log(`Daily Reorder Email Service listening on http://localhost:${config.server.port}`);
    console.log(
      `Mode: DRY_RUN=${config.server.dryRun} | Threshold: qty < ${config.inventory.lowStockThreshold}`
    );
    console.log(
      `Recipients: To=${config.mail.to.join(', ') || '(none)'} | CC=${config.mail.cc.join(', ') || '(none)'}`
    );
  });
}

module.exports = app;
