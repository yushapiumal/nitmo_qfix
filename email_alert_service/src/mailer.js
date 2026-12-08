const nodemailer = require('nodemailer');
const { config, parseEmailList } = require('./config');

let transporterInstance = null;

function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

/**
 * Returns a configured Nodemailer SMTP transporter for AWS SES (SSL port 465).
 */
function getTransporter() {
  if (transporterInstance) return transporterInstance;

  transporterInstance = nodemailer.createTransport({
    host: config.mail.host,
    port: config.mail.port,
    secure: config.mail.secure, // true for SSL port 465
    auth: {
      user: config.mail.username,
      pass: config.mail.password,
    },
  });

  return transporterInstance;
}

function formatFromHeader() {
  if (config.mail.fromName) {
    return `"${config.mail.fromName.replace(/"/g, '')}" <${config.mail.fromAddress}>`;
  }
  return config.mail.fromAddress;
}

/**
 * Builds HTML + plain text email for a single item dropping below threshold.
 */
function buildSingleItemLowStockEmail(item, threshold = config.inventory.lowStockThreshold) {
  const qty = Number(item.quantity ?? 0);
  const isOut = qty <= 0;
  const statusLabel = isOut ? 'OUT OF STOCK' : 'LOW STOCK';
  const badgeBg = isOut ? '#fef2f2' : '#fffbeb';
  const badgeColor = isOut ? '#991b1b' : '#92400e';
  const badgeBorder = isOut ? '#fecaca' : '#fde68a';

  const subject = `[${statusLabel}] ${item.name} (${item.sku}) — Qty: ${qty}`;

  const html = `
<!DOCTYPE html>
<html>
<head><meta charset="UTF-8" /></head>
<body style="margin:0;padding:24px;background:#f8fafc;font-family:Arial,Helvetica,sans-serif;color:#0f172a;">
  <div style="max-width:600px;margin:0 auto;background:#ffffff;border:1px solid #e2e8f0;border-radius:12px;overflow:hidden;">
    <div style="background:#1e3a8a;color:#ffffff;padding:20px 24px;">
      <h2 style="margin:0;font-size:18px;">Wijaya Holding — Inventory Stock Alert</h2>
      <p style="margin:6px 0 0;font-size:13px;color:#bfdbfe;">Item stock is below the minimum threshold (&lt; ${threshold})</p>
    </div>
    <div style="padding:24px;">
      <div style="margin-bottom:16px;">
        <span style="display:inline-block;padding:4px 10px;border-radius:999px;font-size:12px;font-weight:700;background:${badgeBg};color:${badgeColor};border:1px solid ${badgeBorder};">
          ${statusLabel}
        </span>
      </div>
      <table style="width:100%;border-collapse:collapse;font-size:14px;">
        <tr>
          <td style="padding:8px 0;color:#64748b;width:150px;">Item Name</td>
          <td style="padding:8px 0;font-weight:700;">${escapeHtml(item.name)}</td>
        </tr>
        <tr>
          <td style="padding:8px 0;color:#64748b;border-top:1px solid #f1f5f9;">SKU / Code</td>
          <td style="padding:8px 0;font-family:monospace;border-top:1px solid #f1f5f9;">${escapeHtml(item.sku || 'N/A')}</td>
        </tr>
        <tr>
          <td style="padding:8px 0;color:#64748b;border-top:1px solid #f1f5f9;">Current Quantity</td>
          <td style="padding:8px 0;font-weight:700;color:${badgeColor};border-top:1px solid #f1f5f9;">
            ${escapeHtml(qty)} ${escapeHtml(item.uom || '')}
          </td>
        </tr>
        <tr>
          <td style="padding:8px 0;color:#64748b;border-top:1px solid #f1f5f9;">Category</td>
          <td style="padding:8px 0;border-top:1px solid #f1f5f9;">${escapeHtml(item.category || 'Uncategorized')}</td>
        </tr>
        ${item.model ? `
        <tr>
          <td style="padding:8px 0;color:#64748b;border-top:1px solid #f1f5f9;">Model</td>
          <td style="padding:8px 0;border-top:1px solid #f1f5f9;">${escapeHtml(item.model)}</td>
        </tr>` : ''}
        ${item.location ? `
        <tr>
          <td style="padding:8px 0;color:#64748b;border-top:1px solid #f1f5f9;">Location</td>
          <td style="padding:8px 0;border-top:1px solid #f1f5f9;">${escapeHtml(item.location)}</td>
        </tr>` : ''}
        ${item.updatedBy ? `
        <tr>
          <td style="padding:8px 0;color:#64748b;border-top:1px solid #f1f5f9;">Updated By</td>
          <td style="padding:8px 0;border-top:1px solid #f1f5f9;">${escapeHtml(item.updatedBy)}</td>
        </tr>` : ''}
      </table>
    </div>
    <div style="padding:14px 24px;background:#f8fafc;border-top:1px solid #e2e8f0;font-size:12px;color:#64748b;">
      Generated automatically by Wijaya Holding Inventory Alert Service (${new Date().toLocaleString('en-LK', { timeZone: 'Asia/Colombo' })}).
    </div>
  </div>
</body>
</html>`.trim();

  const text = [
    `Wijaya Holding — ${statusLabel} Alert`,
    `Item: ${item.name}`,
    `SKU: ${item.sku || 'N/A'}`,
    `Current Quantity: ${qty} ${item.uom || ''}`.trim(),
    `Category: ${item.category || 'Uncategorized'}`,
    item.location ? `Location: ${item.location}` : null,
    item.updatedBy ? `Updated By: ${item.updatedBy}` : null,
  ]
    .filter(Boolean)
    .join('\n');

  return { subject, html, text };
}

/**
 * Builds HTML + plain text summary report email for all items with quantity < threshold.
 */
function buildLowStockSummaryEmail(items, threshold = config.inventory.lowStockThreshold) {
  const outOfStockCount = items.filter((i) => i.quantity <= 0).length;
  const lowStockCount = items.length - outOfStockCount;
  const dateLabel = new Date().toLocaleDateString('en-LK', {
    timeZone: 'Asia/Colombo',
    year: 'numeric',
    month: 'short',
    day: '2-digit',
  });

  const subject = `[Daily Reorder Alert] ${items.length} Item(s) Below Qty ${threshold} — ${dateLabel}`;

  const rowsHtml = items
    .map((item, idx) => {
      const isOut = item.quantity <= 0;
      const qtyColor = isOut ? '#991b1b' : '#92400e';
      const qtyBg = isOut ? '#fef2f2' : '#fffbeb';
      const statusText = isOut ? 'OUT OF STOCK' : 'REORDER';
      return `
        <tr style="border-top:1px solid #e2e8f0;background:${idx % 2 === 0 ? '#ffffff' : '#f8fafc'};">
          <td style="padding:10px 12px;font-size:13px;color:#64748b;">${idx + 1}</td>
          <td style="padding:10px 12px;font-size:13px;font-family:monospace;color:#334155;">${escapeHtml(item.sku)}</td>
          <td style="padding:10px 12px;font-size:13px;font-weight:600;color:#0f172a;">${escapeHtml(item.name)}</td>
          <td style="padding:10px 12px;font-size:13px;color:#475569;">${escapeHtml(item.category)}</td>
          <td style="padding:10px 12px;font-size:13px;color:#475569;">${escapeHtml(item.location || '—')}</td>
          <td style="padding:10px 12px;font-size:13px;text-align:center;">
            <span style="display:inline-block;padding:2px 8px;border-radius:999px;font-weight:700;background:${qtyBg};color:${qtyColor};">
              ${escapeHtml(item.quantity)}${item.uom ? ' ' + escapeHtml(item.uom) : ''}
            </span>
          </td>
          <td style="padding:10px 12px;font-size:11px;text-align:center;font-weight:700;color:${qtyColor};">
            ${statusText}
          </td>
        </tr>`;
    })
    .join('');

  const html = `
<!DOCTYPE html>
<html>
<head><meta charset="UTF-8" /></head>
<body style="margin:0;padding:24px;background:#f8fafc;font-family:Arial,Helvetica,sans-serif;color:#0f172a;">
  <div style="max-width:900px;margin:0 auto;background:#ffffff;border:1px solid #e2e8f0;border-radius:12px;overflow:hidden;">
    <div style="background:#1e3a8a;color:#ffffff;padding:20px 24px;">
      <h2 style="margin:0;font-size:19px;">Wijaya Holding — Daily Reorder Inventory Report</h2>
      <p style="margin:6px 0 0;font-size:13px;color:#bfdbfe;">
        All items requiring reorder (quantity below ${threshold}) as of ${escapeHtml(dateLabel)}
      </p>
    </div>

    <div style="padding:20px 24px;">
      <table style="width:100%;border-collapse:separate;border-spacing:10px 0;">
        <tr>
          <td style="background:#eff6ff;border:1px solid #bfdbfe;border-radius:8px;padding:12px;text-align:center;">
            <div style="font-size:11px;color:#1d4ed8;font-weight:700;text-transform:uppercase;">Total Reorder Items</div>
            <div style="font-size:22px;font-weight:800;color:#1e3a8a;margin-top:4px;">${items.length}</div>
          </td>
          <td style="background:#fef2f2;border:1px solid #fecaca;border-radius:8px;padding:12px;text-align:center;">
            <div style="font-size:11px;color:#991b1b;font-weight:700;text-transform:uppercase;">Out of Stock (0)</div>
            <div style="font-size:22px;font-weight:800;color:#991b1b;margin-top:4px;">${outOfStockCount}</div>
          </td>
          <td style="background:#fffbeb;border:1px solid #fde68a;border-radius:8px;padding:12px;text-align:center;">
            <div style="font-size:11px;color:#92400e;font-weight:700;text-transform:uppercase;">Low Stock (1–${threshold - 1})</div>
            <div style="font-size:22px;font-weight:800;color:#92400e;margin-top:4px;">${lowStockCount}</div>
          </td>
        </tr>
      </table>
    </div>

    <div style="padding:0 24px 24px;overflow-x:auto;">
      <table style="width:100%;border-collapse:collapse;border:1px solid #e2e8f0;border-radius:8px;">
        <thead>
          <tr style="background:#f1f5f9;text-align:left;">
            <th style="padding:10px 12px;font-size:12px;color:#475569;">#</th>
            <th style="padding:10px 12px;font-size:12px;color:#475569;">SKU</th>
            <th style="padding:10px 12px;font-size:12px;color:#475569;">Item Name</th>
            <th style="padding:10px 12px;font-size:12px;color:#475569;">Category</th>
            <th style="padding:10px 12px;font-size:12px;color:#475569;">Location</th>
            <th style="padding:10px 12px;font-size:12px;color:#475569;text-align:center;">Qty</th>
            <th style="padding:10px 12px;font-size:12px;color:#475569;text-align:center;">Status</th>
          </tr>
        </thead>
        <tbody>
          ${rowsHtml}
        </tbody>
      </table>
    </div>

    <div style="padding:14px 24px;background:#f8fafc;border-top:1px solid #e2e8f0;font-size:12px;color:#64748b;">
      Generated automatically at 9:00 AM by Wijaya Holding Inventory Reorder Service (${new Date().toLocaleString('en-LK', { timeZone: 'Asia/Colombo' })}).
    </div>
  </div>
</body>
</html>`.trim();

  const textLines = [
    `Wijaya Holding — Daily Reorder Report (${items.length} items < ${threshold})`,
    `Out of Stock: ${outOfStockCount} | Low Stock: ${lowStockCount}`,
    '',
    ...items.map(
      (item, idx) =>
        `${idx + 1}. [${item.sku}] ${item.name} — Qty: ${item.quantity}${item.uom ? ' ' + item.uom : ''} (${item.category})`
    ),
  ];

  return { subject, html, text: textLines.join('\n') };
}

/**
 * Sends an email via AWS SES SMTP.
 * When `dryRun` is true (default in .env), logs and returns a preview without sending any email.
 */
async function sendEmail({ to, cc, subject, html, text, dryRun = config.server.dryRun }) {
  const recipients = parseEmailList(to && to.length ? to : config.mail.to);
  const ccList = parseEmailList(cc !== undefined ? cc : config.mail.cc);

  if (recipients.length === 0) {
    throw new Error(
      'No recipient email configured. Set MAIL_TO in email_alert_service/.env or pass `to` in the request.'
    );
  }

  const mailOptions = {
    from: formatFromHeader(),
    to: recipients.join(', '),
    cc: ccList.length > 0 ? ccList.join(', ') : undefined,
    subject,
    text,
    html,
  };

  if (dryRun) {
    return {
      sent: false,
      dryRun: true,
      from: mailOptions.from,
      to: recipients,
      cc: ccList,
      subject: mailOptions.subject,
      previewText: text.slice(0, 500),
    };
  }

  if (!config.mail.username || !config.mail.password) {
    throw new Error('SMTP credentials (MAIL_USERNAME / MAIL_PASSWORD) are missing in .env.');
  }

  const transporter = getTransporter();
  const info = await transporter.sendMail(mailOptions);

  return {
    sent: true,
    dryRun: false,
    messageId: info.messageId,
    accepted: info.accepted,
    rejected: info.rejected,
    to: recipients,
    cc: ccList,
    subject: mailOptions.subject,
  };
}

module.exports = {
  getTransporter,
  buildSingleItemLowStockEmail,
  buildLowStockSummaryEmail,
  sendEmail,
};
