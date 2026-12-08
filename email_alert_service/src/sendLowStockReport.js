#!/usr/bin/env node
/**
 * Standalone CLI runner to scan Firebase RTDB for items with quantity < 5
 * and either preview them (--dry-run) or send the summary email via AWS SES SMTP.
 *
 * Usage:
 *   npm run preview                     # Never sends an email; shows count & preview
 *   npm run send-report                 # Sends only if DRY_RUN=false and MAIL_TO is set in .env
 *   node src/sendLowStockReport.js --to=someone@example.com --dry-run
 */

const fs = require('fs');
const path = require('path');
const { config } = require('./config');
const { fetchLowStockItems } = require('./firebaseClient');
const { buildLowStockSummaryEmail, sendEmail } = require('./mailer');

function parseArgs(argv) {
  const args = {
    dryRun: config.server.dryRun,
    to: null,
    threshold: config.inventory.lowStockThreshold,
    saveHtml: false,
    sample: false,
  };
  for (const arg of argv.slice(2)) {
    if (arg === '--dry-run') {
      args.dryRun = true;
    } else if (arg === '--send') {
      args.dryRun = false;
    } else if (arg === '--save-html') {
      args.saveHtml = true;
      args.dryRun = true;
    } else if (arg === '--sample') {
      args.sample = true;
    } else if (arg.startsWith('--to=')) {
      args.to = arg.slice('--to='.length);
    } else if (arg.startsWith('--threshold=')) {
      const n = Number.parseInt(arg.slice('--threshold='.length), 10);
      if (Number.isFinite(n) && n > 0) args.threshold = n;
    }
  }
  return args;
}

async function main() {
  const { dryRun, to, threshold, saveHtml, sample } = parseArgs(process.argv);

  let items;
  if (sample) {
    items = [
      { key: 's1', sku: 'CAP-LG-25UF-01', name: 'Start Capacitor 25uF 450V', category: 'Capacitors', location: 'Rack A1', uom: 'pcs', quantity: 0 },
      { key: 's2', sku: 'REL-OM-12V-02', name: 'Omron Relay 12V DC 10A', category: 'Relays', location: 'Rack B2', uom: 'pcs', quantity: 2 },
      { key: 's3', sku: 'FUS-CER-15A-03', name: 'Ceramic Fuse 15A', category: 'Fuses', location: 'Rack C4', uom: 'pcs', quantity: 4 },
    ];
    console.log(`Using ${items.length} sample item(s) for offline template preview...`);
  } else {
    console.log(`Scanning Firebase RTDB for items with quantity < ${threshold}...`);
    items = await fetchLowStockItems(threshold);
    console.log(`Found ${items.length} item(s) below quantity ${threshold}.`);
  }

  if (items.length === 0) {
    console.log('Nothing to alert.');
    return;
  }

  const { subject, html, text } = buildLowStockSummaryEmail(items, threshold);

  if (saveHtml) {
    const outPath = path.resolve(__dirname, '..', 'preview_reorder_email.html');
    const banner = `
      <div style="max-width:900px;margin:0 auto 16px;padding:12px 16px;background:#0f172a;color:#e2e8f0;border-radius:10px;font-family:Arial,sans-serif;font-size:13px;line-height:1.6;">
        <div style="font-weight:700;color:#38bdf8;margin-bottom:4px;">LOCAL EMAIL TEMPLATE PREVIEW (NO EMAIL SENT)</div>
        <div><strong>From:</strong> ${config.mail.fromName ? `${config.mail.fromName} &lt;${config.mail.fromAddress}&gt;` : config.mail.fromAddress}</div>
        <div><strong>To:</strong> ${to || config.mail.to.join(', ') || '(not set)'}</div>
        <div><strong>CC:</strong> ${config.mail.cc.join(', ') || '(none)'}</div>
        <div><strong>Subject:</strong> ${subject}</div>
      </div>`;
    const previewHtml = html.replace(/(<body[^>]*>)/i, `$1${banner}`);
    fs.writeFileSync(outPath, previewHtml, 'utf-8');
    console.log(`\nSaved local HTML preview (NO EMAIL SENT):\n  ${outPath}`);
    return;
  }

  if (dryRun) {
    console.log('\n--- DRY RUN (NO EMAIL SENT) ---');
    console.log('From:', config.mail.fromAddress);
    console.log('To:', to || config.mail.to.join(', ') || '(not set yet — set MAIL_TO in .env)');
    console.log('CC:', config.mail.cc.join(', '));
    console.log('Subject:', subject);
    console.log('\nTop 15 low-stock items:');
    items.slice(0, 15).forEach((it, i) => {
      console.log(`  ${i + 1}. [${it.sku}] ${it.name} — Qty: ${it.quantity} (${it.category})`);
    });
    if (items.length > 15) {
      console.log(`  ... and ${items.length - 15} more item(s).`);
    }
    return;
  }

  const result = await sendEmail({ to, subject, html, text, dryRun: false });
  console.log('Email sent successfully:', {
    messageId: result.messageId,
    to: result.to,
    cc: result.cc,
    subject: result.subject,
  });
}

main().catch((err) => {
  console.error('Error:', err.message);
  process.exit(1);
});
