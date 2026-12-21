#!/usr/bin/env python3
"""
Wijaya Holding User Accounts & Historical Records Migration Utility
===================================================================
Supports 3 safe steps:
  1. Audit existing user names across items, stock_logs, and activity_logs:
       python3 migrate_users_and_records.py --audit

  2. Create proper Firebase Auth accounts + vijaya_holding/users/{uid} profiles:
       python3 migrate_users_and_records.py --create-users --config users_migration_config.json --apply

  3. Normalize & backfill historical records (items, stock_logs, activity_logs)
     so every record has canonical username + Firebase UID:
       python3 migrate_users_and_records.py --migrate-records --config users_migration_config.json          # dry-run
       python3 migrate_users_and_records.py --migrate-records --config users_migration_config.json --apply  # apply

Authentication options:
  - Set GOOGLE_APPLICATION_CREDENTIALS=/path/to/serviceAccountKey.json (recommended; uses firebase-admin)
  - Or set FIREBASE_AUTH_TOKEN=<idToken_or_database_secret> (for --audit / --migrate-records via RTDB REST)
"""

import argparse
import json
import os
import sys
import time
import urllib.parse
import urllib.request
from collections import Counter

RTDB_BASE = "https://queuefix-d8ec5-default-rtdb.firebaseio.com"
AUTH_TOKEN = os.environ.get("FIREBASE_AUTH_TOKEN", "").strip()
VALID_ROLES = {"admin", "stock_manager", "staff"}


def init_firebase_admin():
    """Initializes firebase_admin if GOOGLE_APPLICATION_CREDENTIALS is set and package is installed."""
    cred_path = os.environ.get("GOOGLE_APPLICATION_CREDENTIALS", "").strip()
    if not cred_path or not os.path.isfile(cred_path):
        return None
    try:
        import firebase_admin
        from firebase_admin import credentials
        if not firebase_admin._apps:
            cred = credentials.Certificate(cred_path)
            firebase_admin.initialize_app(cred, {"databaseURL": RTDB_BASE})
        return firebase_admin
    except ImportError:
        print("Note: 'firebase-admin' is not installed. Run: pip install firebase-admin")
        return None


def rtdb_url(path):
    clean = path if path.startswith("/") else f"/{path}"
    url = f"{RTDB_BASE}{clean}.json"
    if AUTH_TOKEN:
        sep = "&" if "?" in url else "?"
        url = f"{url}{sep}auth={urllib.parse.quote(AUTH_TOKEN, safe='')}"
    return url


def rtdb_get(path, admin_mod=None):
    if admin_mod is not None:
        from firebase_admin import db
        return db.reference(path).get()
    req = urllib.request.Request(rtdb_url(path), method="GET")
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def rtdb_patch(path, payload, admin_mod=None):
    if admin_mod is not None:
        from firebase_admin import db
        db.reference(path).update(payload)
        return
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        rtdb_url(path),
        data=data,
        headers={"Content-Type": "application/json"},
        method="PATCH",
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        resp.read()


def normalize_alias_key(raw):
    return str(raw or "").strip().lower()


def audit_existing_users(admin_mod):
    print("Scanning vijaya_holding/items, stock_logs, and activity_logs...")
    counts = Counter()

    items = rtdb_get("vijaya_holding/items", admin_mod) or {}
    for _, item in items.items():
        if not isinstance(item, dict):
            continue
        for field in ("created_by", "createdBy", "updated_by"):
            val = str(item.get(field) or "").strip()
            if val:
                counts[val] += 1

    for node in ("vijaya_holding/stock_logs", "vijaya_holding/activity_logs"):
        logs = rtdb_get(node, admin_mod) or {}
        for _, log in logs.items():
            if not isinstance(log, dict):
                continue
            val = str(log.get("user_name") or log.get("user") or "").strip()
            if val:
                counts[val] += 1

    print("\n=== Unique User Names Found in Database ===")
    for name, cnt in counts.most_common():
        print(f"  {name:<30} ({cnt} references)")
    print(f"\nTotal distinct names: {len(counts)}")


def create_user_accounts(config, apply_changes, admin_mod):
    if admin_mod is None:
        print(
            "ERROR: --create-users requires firebase-admin with GOOGLE_APPLICATION_CREDENTIALS set."
        )
        sys.exit(1)

    from firebase_admin import auth, db

    users_cfg = config.get("users", [])
    if not users_cfg:
        print("No users defined in config['users'].")
        return

    now_ms = int(time.time() * 1000)
    users_ref = db.reference("vijaya_holding/users")

    for entry in users_cfg:
        username = str(entry.get("username", "")).strip()
        email = str(entry.get("email", "")).strip()
        password = str(entry.get("password", ""))
        role = str(entry.get("role", "staff")).strip().lower()
        active = bool(entry.get("active", True))

        if not username or not email or role not in VALID_ROLES:
            print(f"Skipping invalid entry: {entry}")
            continue

        if not apply_changes:
            print(f"[DRY-RUN] Would create/update account: {username} <{email}> role={role} active={active}")
            continue

        try:
            fb_user = auth.get_user_by_email(email)
            uid = fb_user.uid
            auth.update_user(uid, display_name=username, disabled=not active)
            print(f"[EXISTING AUTH] {username} <{email}> -> uid={uid}")
        except auth.UserNotFoundError:
            if len(password) < 6:
                print(f"ERROR: Password must be >= 6 chars for new user {email}")
                continue
            fb_user = auth.create_user(
                email=email,
                password=password,
                display_name=username,
                disabled=not active,
            )
            uid = fb_user.uid
            print(f"[CREATED AUTH]  {username} <{email}> -> uid={uid}")

        profile = {
            "uid": uid,
            "username": username,
            "email": email,
            "role": role,
            "active": active,
            "updated_at": now_ms,
        }
        existing_profile = users_ref.child(uid).get()
        if not existing_profile:
            profile["created_at"] = now_ms
            profile["created_by"] = "Migration Script"
        users_ref.child(uid).update(profile)
        print(f"  Saved vijaya_holding/users/{uid}")


def build_user_lookup(config, admin_mod):
    """Builds alias(lower) -> {username, uid} lookup from vijaya_holding/users + config aliases."""
    rtdb_users = rtdb_get("vijaya_holding/users", admin_mod) or {}
    by_username_lower = {}
    for uid, u in rtdb_users.items():
        if not isinstance(u, dict):
            continue
        uname = str(u.get("username") or "").strip()
        if uname:
            by_username_lower[uname.lower()] = {"username": uname, "uid": str(u.get("uid") or uid)}

    alias_lookup = dict(by_username_lower)

    # Apply explicit aliases from config (e.g. {"shiva": "Shivagaran", "sithu": "Sithumi"})
    for raw_alias, canonical_name in (config.get("aliases") or {}).items():
        canon_key = normalize_alias_key(canonical_name)
        if canon_key in by_username_lower:
            alias_lookup[normalize_alias_key(raw_alias)] = by_username_lower[canon_key]
        else:
            alias_lookup[normalize_alias_key(raw_alias)] = {
                "username": str(canonical_name).strip(),
                "uid": "",
            }

    return alias_lookup


def migrate_historical_records(config, apply_changes, admin_mod):
    alias_lookup = build_user_lookup(config, admin_mod)
    if not alias_lookup:
        print("No users found in vijaya_holding/users or config aliases. Run --create-users first.")
        return

    print(f"Loaded {len(alias_lookup)} canonical user / alias mappings.")

    # Backup before applying
    backup_data = {}
    items = rtdb_get("vijaya_holding/items", admin_mod) or {}
    stock_logs = rtdb_get("vijaya_holding/stock_logs", admin_mod) or {}
    activity_logs = rtdb_get("vijaya_holding/activity_logs", admin_mod) or {}

    if apply_changes:
        backup_name = f"backup_before_user_migration_{int(time.time())}.json"
        backup_data = {
            "items": items,
            "stock_logs": stock_logs,
            "activity_logs": activity_logs,
        }
        with open(backup_name, "w", encoding="utf-8") as f:
            json.dump(backup_data, f, ensure_ascii=False)
        print(f"Backup saved to {backup_name}")

    def resolve(raw_name):
        k = normalize_alias_key(raw_name)
        if not k:
            return None
        return alias_lookup.get(k)

    # 1. Update stock_logs & activity_logs
    for node_name, logs in (
        ("vijaya_holding/stock_logs", stock_logs),
        ("vijaya_holding/activity_logs", activity_logs),
    ):
        updated_count = 0
        unmatched = Counter()
        for log_key, log in logs.items():
            if not isinstance(log, dict):
                continue
            raw_u = str(log.get("user_name") or log.get("user") or "").strip()
            match = resolve(raw_u)
            if not match:
                if raw_u:
                    unmatched[raw_u] += 1
                continue
            patch = {}
            if log.get("user") != match["username"]:
                patch["user"] = match["username"]
            if log.get("user_name") != match["username"]:
                patch["user_name"] = match["username"]
            if match["uid"] and log.get("user_id") != match["uid"]:
                patch["user_id"] = match["uid"]
            if patch:
                updated_count += 1
                if apply_changes:
                    rtdb_patch(f"{node_name}/{log_key}", patch, admin_mod)
        mode = "UPDATED" if apply_changes else "WOULD UPDATE"
        print(f"[{node_name}] {mode} {updated_count} records.")
        if unmatched:
            print(f"  Unmatched names in {node_name}: {dict(unmatched)}")

    # 2. Update items (created_by, createdBy, created_by_uid, updated_by, updated_by_uid)
    item_updates = 0
    item_unmatched = Counter()
    for item_key, item in items.items():
        if not isinstance(item, dict):
            continue
        patch = {}
        raw_created = str(item.get("created_by") or item.get("createdBy") or "").strip()
        c_match = resolve(raw_created)
        if c_match:
            if item.get("created_by") != c_match["username"]:
                patch["created_by"] = c_match["username"]
            if item.get("createdBy") != c_match["username"]:
                patch["createdBy"] = c_match["username"]
            if c_match["uid"] and item.get("created_by_uid") != c_match["uid"]:
                patch["created_by_uid"] = c_match["uid"]
        elif raw_created:
            item_unmatched[raw_created] += 1

        raw_updated = str(item.get("updated_by") or "").strip()
        u_match = resolve(raw_updated)
        if u_match:
            if item.get("updated_by") != u_match["username"]:
                patch["updated_by"] = u_match["username"]
            if u_match["uid"] and item.get("updated_by_uid") != u_match["uid"]:
                patch["updated_by_uid"] = u_match["uid"]
        elif raw_updated:
            item_unmatched[raw_updated] += 1

        if patch:
            item_updates += 1
            if apply_changes:
                rtdb_patch(f"vijaya_holding/items/{item_key}", patch, admin_mod)

    mode = "UPDATED" if apply_changes else "WOULD UPDATE"
    print(f"[vijaya_holding/items] {mode} {item_updates} items.")
    if item_unmatched:
        print(f"  Unmatched names in items: {dict(item_unmatched)}")


def main():
    parser = argparse.ArgumentParser(description="Wijaya Holding User & Record Migration Tool")
    parser.add_argument("--audit", action="store_true", help="List all unique existing user names in RTDB")
    parser.add_argument("--create-users", action="store_true", help="Create Firebase Auth accounts & RTDB user profiles")
    parser.add_argument("--migrate-records", action="store_true", help="Normalize & backfill historical stock/item records")
    parser.add_argument("--config", type=str, default="users_migration_config.example.json", help="Path to user & alias JSON config")
    parser.add_argument("--apply", action="store_true", help="Apply changes (without this flag, runs in safe dry-run mode)")
    args = parser.parse_args()

    admin_mod = init_firebase_admin()

    if args.audit:
        audit_existing_users(admin_mod)
        return

    with open(args.config, "r", encoding="utf-8") as f:
        config = json.load(f)

    if args.create_users:
        create_user_accounts(config, args.apply, admin_mod)

    if args.migrate_records:
        migrate_historical_records(config, args.apply, admin_mod)

    if not (args.audit or args.create_users or args.migrate_records):
        parser.print_help()


if __name__ == "__main__":
    main()
