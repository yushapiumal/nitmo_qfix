# Wijaya Holding - Inventory Management Web Dashboard

A web dashboard for **Wijaya Holding** built with modern responsive HTML5, Tailwind CSS, Lucide Icons, and Firebase Realtime Database.

## Features
- **Light Color Theme**: Executive corporate light design with slate and blue accents, high contrast typography, and responsive cards & tables.
- **Firebase Authentication**:
  - Secured with Firebase Email/Password authentication (admin accounts managed in Firebase Console → Authentication → Users).
  - All Realtime Database SDK and REST calls require a valid Firebase ID token.
- **Full Mobile & Desktop Responsiveness**:
  - Automatic mobile screen detection defaulting to touch-friendly card grid view with smooth view switching.
  - Responsive modals and drawers that dynamically expand for comfortable mobile touch interaction.
  - Mobile-compact pagination and glowing live sync indicator dot.
- **Inventory Item Creation & Editing**:
  - **Add New Item**: Create new inventory items directly from the dashboard via the dedicated "+ Add Item" button in the filter/controls toolbar.
  - Auto-generate unique SKUs or define custom codes.
  - Upload photos with automatic client-side compression (<200KB) and seamless Cloud Storage linking.
  - Multi-tier pricing support (Retail, Work-In, Priority, Technician).
  - Categorization with autocomplete datalist, unit of measure (UOM), and warehouse shelf locations.
  - **Quick Price Editor (4 Pricing Tiers)**:
  - Rapidly add and update all 4 price tiers (**Retail**, **Work-In**, **Priority**, **Technician**) without opening the full edit modal.
  - Dedicated **"Prices"** button and direct click-to-edit on price cells in both Table and Grid views.
  - **"Save & Next"** button (`Ctrl+Enter`) automatically saves the current item to Firebase RTDB and advances straight to the next item with autofocus, enabling rapid batch price entry for dozens of items in minutes.
  - Arrow navigation (`<` / `>`) and progress badge (e.g. `12 / 150`) to quickly browse items.
- **Live Firebase RTDB Sync**:
  - Connects to `https://queuefix-d8ec5-default-rtdb.firebaseio.com`.
  - Node path: `vijaya_holding/items` (with automatic fallback to `wijaya_holding/items`).
  - Real-time updates and live status indicator.
- **High-Performance Pagination**:
  - Configurable page sizes (10, 25, 50, 100 items per page) with user preference remembered across reloads.
  - Full navigation controls: First (`<<`), Previous (`<`), Next (`>`), Last (`>>`), and dynamic numeric page buttons with ellipsis.
  - Direct "Go to page" jump input for instant navigation in large catalogs.
  - Synchronized item range count ("Showing 1–25 of 150 items").
  - Seamless support for both Table and Grid views, preserving or resetting pages appropriately on search, filter, and sort.
  - Keyboard shortcuts (Left / Right arrow keys) for quick page navigation.
  - Smooth auto-scroll back to the top of the inventory list when changing pages.
- **Firebase Cloud Storage Image Linking**:
  - Uploaded item photos are stored in **Firebase Cloud Storage** (`item_photos/...`).
  - The generated public HTTPS download link is saved directly into **Firebase Realtime Database (RTDB)** (`photo_url`).
  - Replaces heavy Base64 strings with lightweight HTTPS links, reducing RTDB database bandwidth by >95% and eliminating browser local storage quota errors.
  - "Move Photos to Storage" button allows one-click batch migration of legacy Base64 photos in RTDB to Firebase Storage links.
  - Automatic fallback ensures image updates never fail even if storage permissions or network are restricted.
- **Daily Scan & Activity Audit Log**:
  - Track day-by-day counts of items newly scanned & added to the system, modified, and removed/deleted.
  - Interactive Daily Breakdown table grouping items by date with added/modified/deleted counts, total changes (added + modified + removed), top categories, and recorded users.
  - Detailed activity feed with time, action badges (`+ ADDED`, `~ MODIFIED`, `- DELETED`), photo thumbnails, SKU, category, stock, price, and user.
  - Filtering by date range (Today, Yesterday, Last 7 Days, Last 30 Days, Custom Date) and action type.
  - Real-time live synchronization with Firebase RTDB (`child_added`, `child_changed`, `child_removed`, `activity_logs`).
  - Export full activity log to CSV.
- **Item Removal & Deletion**:
  - Delete items directly from the web dashboard (via Item Detail Drawer or Edit Modal).
  - Deletions are securely executed in Firebase RTDB and permanently logged to `vijaya_holding/activity_logs` for an unbroken audit trail.
- **Export to CSV**: Export filtered inventory records or daily activity logs with a single click.

---

## Local Preview / Testing
You can preview the dashboard locally with any static web server:

```bash
# Using Python
python3 -m http.server 8080 --directory web_dashboard

# Or using npx serve
npx serve web_dashboard
```
Then open your browser at `http://localhost:8080`.

---

## Deploy to Firebase Hosting

The project is pre-configured with `firebase.json` and `.firebaserc`.

1. Authenticate with Firebase (if not already logged in):
   ```bash
   firebase login
   ```
2. Deploy the hosting site:
   ```bash
   firebase deploy --only hosting
   ```
3. Once deployed, Firebase will provide your live hosting URL (e.g. `https://queuefix-d8ec5.web.app`).
