import os
import urllib.request
import urllib.parse
import json
import time
import re
from concurrent.futures import ThreadPoolExecutor, as_completed

BASE_URL = 'https://queuefix-d8ec5-default-rtdb.firebaseio.com'
AUTH_TOKEN = os.environ.get('FIREBASE_AUTH_TOKEN', '').strip()

def with_auth(url):
    if not AUTH_TOKEN:
        return url
    sep = '&' if '?' in url else '?'
    return f"{url}{sep}auth={urllib.parse.quote(AUTH_TOKEN, safe='')}"

def fetch_all_items():
    print("⏳ Downloading items index from Realtime Database...")
    url = with_auth(f"{BASE_URL}/vijaya_holding/items.json")
    req = urllib.request.Request(url)
    with urllib.request.urlopen(req) as resp:
        return json.loads(resp.read().decode('utf-8'))

def migrate_single_item(item_key, item_data):
    try:
        photo = item_data.get('photo_url')
        if not photo or not isinstance(photo, str):
            return item_key, False, "no photo"
        
        photo = photo.strip()
        if photo.startswith('rtdb://') or photo.startswith('firestore://'):
            return item_key, False, "already migrated"
        
        # Check if it is a base64 photo
        is_base64 = photo.startswith('data:image/') or photo.startswith('/9j/') or len(photo) > 500
        if not is_base64:
            return item_key, False, "not a base64 string"

        clean_b64 = re.sub(r'^data:image/[a-zA-Z0-9]+;base64,', '', photo).strip()
        clean_key = re.sub(r'[^a-zA-Z0-9_-]', '_', item_key)
        
        # 1. Put image data in separate item_photos node
        photo_payload = json.dumps({
            'item_key': clean_key,
            'image_base64': clean_b64,
            'size_bytes': len(clean_b64),
            'content_type': 'image/jpeg',
            'updated_at': int(time.time() * 1000)
        }).encode('utf-8')
        
        photo_url = with_auth(f"{BASE_URL}/item_photos/{clean_key}.json")
        put_req = urllib.request.Request(photo_url, data=photo_payload, method='PUT')
        with urllib.request.urlopen(put_req, timeout=15) as resp:
            if resp.status not in (200, 204):
                return item_key, False, f"item_photos PUT failed: {resp.status}"

        # 2. Update item's photo_url in vijaya_holding/items node to lightweight reference
        link_reference = f"rtdb://item_photos/{clean_key}"
        link_payload = json.dumps(link_reference).encode('utf-8')
        item_ref_url = with_auth(f"{BASE_URL}/vijaya_holding/items/{item_key}/photo_url.json")
        patch_req = urllib.request.Request(item_ref_url, data=link_payload, method='PUT')
        with urllib.request.urlopen(patch_req, timeout=15) as resp:
            if resp.status not in (200, 204):
                return item_key, False, f"item ref PUT failed: {resp.status}"

        return item_key, True, "success"
    except Exception as e:
        return item_key, False, str(e)

def main():
    items = fetch_all_items()
    if not items:
        print("No items found.")
        return

    to_migrate = {}
    for k, v in items.items():
        if not isinstance(v, dict):
            continue
        p = str(v.get('photo_url') or '').strip()
        if not p.startswith('rtdb://') and not p.startswith('firestore://') and (p.startswith('data:image/') or p.startswith('/9j/') or len(p) > 500):
            to_migrate[k] = v

    total = len(to_migrate)
    print(f"📦 Total items to migrate: {total}")
    if total == 0:
        print("All photos are already in separate storage!")
        return

    print("🚀 Starting fast parallel migration (15 workers)...")
    success_count = 0
    fail_count = 0
    start_time = time.time()

    with ThreadPoolExecutor(max_workers=15) as executor:
        futures = {executor.submit(migrate_single_item, k, v): k for k, v in to_migrate.items()}
        for i, future in enumerate(as_completed(futures), 1):
            key, success, msg = future.result()
            if success:
                success_count += 1
            else:
                fail_count += 1

            if i % 100 == 0 or i == total:
                elapsed = time.time() - start_time
                print(f"Progress: [{i}/{total}] ({i*100//total}%) - {success_count} migrated, {fail_count} failed ({elapsed:.1f}s)")

    print(f"\n🎉 Migration finished in {time.time() - start_time:.1f}s!")
    print(f"✅ Successfully moved to separate storage: {success_count}")
    if fail_count > 0:
        print(f"⚠️ Failed: {fail_count}")

if __name__ == '__main__':
    main()
