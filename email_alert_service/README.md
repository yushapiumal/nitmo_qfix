# Wijaya Holding — Low-Stock Email Alert Service (Node.js)

Node.js backend service that scans Firebase Realtime Database (`vijaya_holding/items`) for items with `quantity < 5` and sends email alerts via **AWS SES SMTP (SSL port 465)**.

## Safety Default
- `DRY_RUN=true` is enabled by default in `.env` so **no email is sent accidentally**.
- `.env` is listed in `.gitignore` so SMTP credentials are never committed to Git.

## Setup
```bash
cd email_alert_service
npm install
```

### Configure Recipient Email (`MAIL_TO`)
Edit `email_alert_service/.env` and set:
```env
MAIL_TO=recipient@example.com
# Set to false ONLY when you are ready to send real emails:
DRY_RUN=false
```
If you have deployed the locked `database.rules.json`, also set:
```env
FIREBASE_AUTH_EMAIL=wijayaadmin@gmail.com
FIREBASE_AUTH_PASSWORD=your_firebase_password
```

## Usage

### 1. Preview Low-Stock Items (No Email Sent)
```bash
npm run preview
```

### 2. Start Backend API Server
```bash
npm start
```
Endpoints:
- `GET /health` — check server configuration & `dryRun` status
- `GET /api/low-stock/preview` — returns JSON list of all items with `quantity < 5` (never sends email)
- `POST /api/low-stock/send-summary` — sends one HTML table summary email for all items `< 5`
- `POST /api/low-stock/alert-item` — sends an instant alert email for a single item dropping `< 5`
- `POST /api/low-stock/send-per-item` — sends individual emails per low-stock item (capped by `maxEmails`)

### 3. Send One-Time Summary Report from CLI
```bash
npm run send-report
```
(Only actually sends when `DRY_RUN=false` and `MAIL_TO` is set in `.env`.)

### 4. Automatic Daily 9:00 AM Consolidated Reorder Email
Configured in `.env` to combine **all items with `quantity < 5` into ONE single email** every morning at **9:00 AM (`Asia/Colombo`)**:
```env
ENABLE_SCHEDULER=true
CRON_SCHEDULE=0 9 * * *
CRON_TIMEZONE=Asia/Colombo
MAIL_TO=oshangeekiyanage87@gmail.com
MAIL_CC=viraj.abayarathna@gmail.com,piumal0713@gmail.com
```

Keep the service running in the background on your server/machine (e.g. with PM2):
```bash
npx pm2 start src/index.js --name wijaya-reorder-email
npx pm2 save
```

### 5. Cloud 9:00 AM Cron via GitHub Actions (No Server Needed — 100% Free)
A workflow is already configured at `.github/workflows/daily-reorder-email.yml` (`cron: '30 3 * * *'` = **9:00 AM `Asia/Colombo`**).

Add these 5 repository secrets in GitHub (**Settings → Secrets and variables → Actions → New repository secret**):
- `MAIL_USERNAME`
- `MAIL_PASSWORD`
- `FIREBASE_API_KEY`
- `FIREBASE_AUTH_EMAIL`
- `FIREBASE_AUTH_PASSWORD`

Then push to `main`. You can safely test it anytime from the **Actions** tab → **Daily Reorder Email (9:00 AM Sri Lanka)** → **Run workflow** (with `dry_run` checked by default).


