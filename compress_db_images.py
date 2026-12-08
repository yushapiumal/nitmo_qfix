#!/usr/bin/env python3
"""
High-Speed Parallel Image Compression for Firebase Realtime Database
Path: vijaya_holding/items
Target: Max 200 KB per photo (typically 50-80 KB)
Only updates photo_url; all other fields remain 100% untouched.
"""

import os
import sys
import io
import json
import base64
import time
import urllib.request
import urllib.parse
from concurrent.futures import ThreadPoolExecutor, as_completed
from PIL import Image

DB_BASE_URL = "https://queuefix-d8ec5-default-rtdb.firebaseio.com/vijaya_holding/items"
MAX_BASE64_CHARS = 200 * 1024  # 200 KB
AUTH_TOKEN = os.environ.get("FIREBASE_AUTH_TOKEN", "").strip()

def with_auth(url):
    if not AUTH_TOKEN:
        return url
    sep = "&" if "?" in url else "?"
    return f"{url}{sep}auth={urllib.parse.quote(AUTH_TOKEN, safe='')}"

def compress_image_base64(raw_base64):
    clean = raw_base64
    header = ""
    if 'data:image/' in clean and 'base64,' in clean:
        parts = clean.split('base64,')
        clean = parts[1]
        header = parts[0] + 'base64,'

    img_bytes = base64.b64decode(clean)
    img = Image.open(io.BytesIO(img_bytes))

    # Convert RGBA/Palette to RGB for JPEG compression
    if img.mode in ('RGBA', 'LA', 'P'):
        background = Image.new('RGB', img.size, (255, 255, 255))
        if img.mode == 'P':
            img = img.convert('RGBA')
        background.paste(img, mask=img.split()[3] if len(img.split()) == 4 else None)
        img = background
    elif img.mode != 'RGB':
        img = img.convert('RGB')

    # Resize to max 600x600 maintaining aspect ratio
    max_dim = 600
    if img.width > max_dim or img.height > max_dim:
        img.thumbnail((max_dim, max_dim), Image.Resampling.LANCZOS)

    # Compress to JPEG
    quality = 75
    out_buf = io.BytesIO()
    img.save(out_buf, format='JPEG', quality=quality, optimize=True)
    compressed_bytes = out_buf.getvalue()

    # If still > 140 KB, lower quality
    if len(compressed_bytes) > 140 * 1024:
        out_buf = io.BytesIO()
        img.save(out_buf, format='JPEG', quality=60, optimize=True)
        compressed_bytes = out_buf.getvalue()

    compressed_b64 = base64.b64encode(compressed_bytes).decode('utf-8')
    return header + compressed_b64 if header else compressed_b64

def patch_single_item(key, name, old_photo):
    try:
        new_photo = compress_image_base64(old_photo)
        old_len = len(old_photo)
        new_len = len(new_photo)
        saved = old_len - new_len

        url = with_auth(f"{DB_BASE_URL}/{key}.json")
        payload = json.dumps({"photo_url": new_photo, "updated_at": int(time.time() * 1000)}).encode('utf-8')
        req = urllib.request.Request(url, data=payload, headers={'Content-Type': 'application/json'}, method='PATCH')
        with urllib.request.urlopen(req, timeout=15) as resp:
            if resp.status == 200:
                pct = round((saved / old_len) * 100, 1)
                return True, name, old_len, new_len, pct
        return False, name, old_len, 0, 0
    except Exception as e:
        return False, name, 0, 0, str(e)

def main():
    print("=" * 60)
    print("WIJAYA HOLDING - DATABASE IMAGE OPTIMIZER")
    print("Target: Compress all images > 200 KB to ~60-90 KB JPEG")
    print("=" * 60)
    print("\n[Step 1/3] Downloading full database catalog...")

    req = urllib.request.urlopen(with_auth(f"{DB_BASE_URL}.json"))
    raw_data = req.read().decode('utf-8')
    all_items = json.loads(raw_data)

    print(f"Downloaded catalog: {len(all_items)} total items ({round(len(raw_data)/(1024*1024), 2)} MB).")

    # Find oversized items in memory
    print("\n[Step 2/3] Analyzing photo sizes...")
    oversized = []
    for k, it in all_items.items():
        if isinstance(it, dict):
            p = it.get('photo_url', '')
            if p and len(p) > MAX_BASE64_CHARS:
                oversized.append((k, it.get('item_name', 'Unnamed Item'), p))

    print(f"Found {len(oversized)} oversized photos to compress.")
    if not oversized:
        print("All photos are already <= 200 KB! Nothing to do.")
        return

    print(f"\n[Step 3/3] Compressing and updating {len(oversized)} photos concurrently...")
    success = 0
    total_saved = 0
    start_time = time.time()

    with ThreadPoolExecutor(max_workers=6) as executor:
        futures = {executor.submit(patch_single_item, k, name, photo): (k, name) for k, name, photo in oversized}
        done_count = 0

        for future in as_completed(futures):
            done_count += 1
            ok, name, old_len, new_len, info = future.result()
            if ok:
                success += 1
                saved = old_len - new_len
                total_saved += saved
                print(f"[{done_count}/{len(oversized)}] OK: {name[:32]:<32} | {old_len//1024:>4} KB -> {new_len//1024:>3} KB ({info}% saved)")
            else:
                print(f"[{done_count}/{len(oversized)}] FAILED: {name[:32]} (Error: {info})")

    elapsed = round(time.time() - start_time, 1)
    print("\n" + "=" * 60)
    print(f"OPTIMIZATION FINISHED in {elapsed} seconds!")
    print(f"Successfully compressed: {success} / {len(oversized)} items")
    print(f"Total space saved: {round(total_saved / (1024*1024), 2)} MB")
    print("=" * 60)

if __name__ == '__main__':
    main()
