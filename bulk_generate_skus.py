#!/usr/bin/env python3
"""
Bulk SKU Generator for Firebase Realtime Database
Scans all items in 'vijaya_holding/items' and generates standard SKUs (CAT-BRD-SPEC-VAR)
for any item where 'sku' is missing, empty, or equals its database key.
"""

import os
import urllib.request
import urllib.parse
import json
import re
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

DB_URL = "https://queuefix-d8ec5-default-rtdb.firebaseio.com/vijaya_holding/items.json"
PATCH_BASE = "https://queuefix-d8ec5-default-rtdb.firebaseio.com/vijaya_holding/items"
AUTH_TOKEN = os.environ.get("FIREBASE_AUTH_TOKEN", "").strip()

def with_auth(url):
    if not AUTH_TOKEN:
        return url
    sep = "&" if "?" in url else "?"
    return f"{url}{sep}auth={urllib.parse.quote(AUTH_TOKEN, safe='')}"

CATEGORY_MAP = {
    "fuse": "FUS",
    "wire": "WIR",
    "cable": "CBL",
    "switch": "SWT",
    "socket": "SOC",
    "breaker": "MCB",
    "mcb": "MCB",
    "rccb": "RCCB",
    "isolator": "ISO",
    "capacitor": "CAP",
    "relay": "REL",
    "transformer": "TRF",
    "motor": "MOT",
    "fan": "FAN",
    "pump": "PMP",
    "lamp": "LMP",
    "light": "LGT",
    "led": "LED",
    "magnetron": "MAG",
    "pcb": "PCB",
    "board": "PCB",
    "sensor": "SEN",
    "thermostat": "THM",
    "compressor": "CMP",
    "refrigeration": "REF",
    "freezer": "FRZ",
    "cooler": "CLR",
    "chiller": "CHL",
    "ice machine": "ICE",
    "electrical": "ELE",
    "spare": "SPR",
    "tool": "TOL",
}

BRAND_MAP = {
    "orange": "ORG",
    "kelani": "KEL",
    "acl": "ACL",
    "schneider": "SCH",
    "panasonic": "PAN",
    "sierra": "SRA",
    "kevilton": "KVL",
    "generic": "GEN",
    "none": "GEN",
    "oem": "GEN",
    "lg": "LG",
    "samsung": "SAM",
    "singer": "SNG",
    "damro": "DMR",
    "innovex": "INV",
    "wijaya": "WIJ",
    "vijaya": "WIJ",
}

COLOR_MAP = {
    "red": "RED",
    "blue": "BLU",
    "black": "BLK",
    "white": "WHT",
    "yellow": "YEL",
    "green": "GRN",
    "brown": "BRN",
    "grey": "GRY",
    "gray": "GRY",
}

def clean_token(text):
    return re.sub(r'[^A-Z0-9]', '', str(text).upper())

def resolve_category(cat, item_name):
    low_cat = str(cat).lower()
    for k, v in CATEGORY_MAP.items():
        if k in low_cat:
            return v
    low_name = str(item_name).lower()
    for k, v in CATEGORY_MAP.items():
        if k in low_name:
            return v
    cleaned = clean_token(cat)
    if len(cleaned) >= 3:
        return cleaned[:3]
    return "GEN"

def resolve_brand(brd, item_name):
    low_brd = str(brd).lower()
    for k, v in BRAND_MAP.items():
        if k in low_brd:
            return v
    low_name = str(item_name).lower()
    for k, v in BRAND_MAP.items():
        if k in low_name:
            return v
    cleaned = clean_token(brd)
    if cleaned and cleaned not in ("NONE", "NULL", "SELECT"):
        return cleaned[:5]
    return "GEN"

def resolve_spec(spec, item_name):
    cleaned = clean_token(spec)
    if cleaned and cleaned not in ("NONE", "NULL", "SELECT"):
        return cleaned[:5]
    match = re.search(r'\b(\d+(?:\.\d+)?\s*(?:KV|V|A|MM|W|HP|UF|MFD|PIN|P))\b', str(item_name), re.IGNORECASE)
    if match:
        return re.sub(r'\s+', '', match.group(1)).upper()
    return "STD"

def resolve_variant(var, item_name):
    low_var = str(var).lower()
    for k, v in COLOR_MAP.items():
        if k in low_var:
            return v
    low_name = str(item_name).lower()
    for k, v in COLOR_MAP.items():
        if k in low_name:
            return v
    dec_match = re.search(r'\b0\.(\d+)\b', f"{var} {item_name}")
    if dec_match:
        return f"0{dec_match.group(1)}"
    gang_match = re.search(r'(\d+)\s*G(?:ANG)?', f"{var} {item_name}", re.IGNORECASE)
    if gang_match:
        return f"{gang_match.group(1)}G"
    pole_match = re.search(r'(\d+)\s*P(?:OLE)?', f"{var} {item_name}", re.IGNORECASE)
    if pole_match:
        return f"{pole_match.group(1)}P"
    cleaned = clean_token(var)
    if cleaned and cleaned not in ("NONE", "NULL", "SELECT"):
        return cleaned[:4]
    return "01"

def generate_sku(item):
    cat = resolve_category(item.get("category", ""), item.get("item_name", ""))
    brd = resolve_brand(item.get("model", ""), item.get("item_name", ""))
    spec = resolve_spec(item.get("sub_category", ""), item.get("item_name", ""))
    var = resolve_variant(item.get("options", ""), item.get("item_name", ""))
    return f"{cat}-{brd}-{spec}-{var}"

def fetch_all_items():
    print("Fetching items from Firebase RTDB...")
    req = urllib.request.Request(with_auth(DB_URL), headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    return data or {}

def patch_item_sku(item_key, new_sku):
    for attempt in range(3):
        try:
            url = with_auth(f"{PATCH_BASE}/{item_key}.json")
            payload = json.dumps({"sku": new_sku, "item_code": new_sku}).encode("utf-8")
            req = urllib.request.Request(url, data=payload, method="PATCH", headers={"Content-Type": "application/json"})
            with urllib.request.urlopen(req, timeout=15) as resp:
                return resp.status == 200
        except Exception:
            time.sleep(0.5)
    return False

def main(dry_run=True):
    items = fetch_all_items()
    print(f"Total items in database: {len(items)}")

    used_skus = set()
    to_update = []

    # First pass: collect existing valid SKUs
    for key, it in items.items():
        if not isinstance(it, dict):
            continue
        existing_sku = (it.get("sku") or it.get("item_code") or "").strip()
        if existing_sku and not existing_sku.startswith("-") and existing_sku != key:
            used_skus.add(existing_sku)

    # Second pass: identify items that need SKU generation
    for key, it in items.items():
        if not isinstance(it, dict):
            continue
        existing_sku = (it.get("sku") or it.get("item_code") or "").strip()
        needs_sku = (
            not existing_sku
            or existing_sku.startswith("-")
            or existing_sku == key
        )

        if needs_sku:
            base_sku = generate_sku(it)
            candidate = base_sku
            counter = 2
            while candidate in used_skus:
                candidate = f"{base_sku}-{counter:02d}"
                counter += 1
            used_skus.add(candidate)
            name = it.get("item_name", "Unnamed Item")
            to_update.append((key, candidate, name))

    print(f"\nItems needing SKU generation: {len(to_update)}")
    for key, sku, name in to_update[:15]:
        print(f"  • [{sku}] -> {name} (Key: {key})")
    if len(to_update) > 15:
        print(f"  ... and {len(to_update) - 15} more.")

    if dry_run:
        print("\n[DRY RUN COMPLETE] No changes written to database yet.")
        print("Run with `--apply` to write SKUs to Firebase RTDB.")
        return

    print(f"\nWriting {len(to_update)} generated SKUs to Firebase RTDB (using 16 parallel threads)...")
    success_count = 0
    total = len(to_update)
    start_time = time.time()

    with ThreadPoolExecutor(max_workers=16) as pool:
        futures = {pool.submit(patch_item_sku, key, sku): (key, sku) for key, sku, _ in to_update}
        for idx, fut in enumerate(as_completed(futures), 1):
            try:
                if fut.result():
                    success_count += 1
            except Exception as e:
                print(f"Failed to update {futures[fut]}: {e}")
            if idx % 250 == 0 or idx == total:
                elapsed = time.time() - start_time
                print(f"  Progress: {idx}/{total} items processed ({success_count} updated, {elapsed:.1f}s)...")

    print(f"\nSUCCESS: Updated {success_count}/{len(to_update)} items with new SKUs in Firebase RTDB!")

if __name__ == "__main__":
    import sys
    dry_run = "--apply" not in sys.argv
    main(dry_run=dry_run)
