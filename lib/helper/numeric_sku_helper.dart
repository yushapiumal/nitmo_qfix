import 'package:firebase_database/firebase_database.dart';
import 'package:qfix_nitmo_new/helper/category_normalizer.dart';
import 'package:qfix_nitmo_new/helper/firebase_auth_helper.dart';

/// Manages short, guaranteed-unique 7-digit numeric SKUs (`CCCIIII`):
/// - `CCC`: 3-digit category code (`000` for UNCATEGORIZED, `001`..`999` for categories)
/// - `IIII`: 4-digit sequential item number within that category (`0001`..`9999`)
///
/// Multi-SKU history & 1-to-1 reservation rules:
/// - SKU codes are strictly auto-generated (never manually edited/added).
/// - When an item's category changes, a new `numeric_sku` is auto-generated and
///   appended to `sku_history` WITHOUT removing any previous SKU codes.
/// - Every generated SKU (both previous and latest) is permanently reserved 1-to-1
///   for that single item in `vijaya_holding/sku_registry/{skuCode}`.
/// - Printing always uses the LATEST SKU (`numeric_sku`).
/// - Scanning matches ANY SKU belonging to that item (previous or latest) one by one.
class NumericSkuHelper {
  NumericSkuHelper._();

  static const String categoryCodesPath = 'vijaya_holding/category_codes';
  static const String skuRegistryPath = 'vijaya_holding/sku_registry';

  /// Converts a raw category name into a normalized, Firebase-RTDB-safe key.
  static String rtdbCategoryKey(String rawCategory) {
    final norm = CategoryNormalizer.normalize(rawCategory);
    if (norm.isEmpty) return 'UNCATEGORIZED';
    final safe = norm
        .replaceAll(RegExp(r'[.#$\[\]/]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return safe.isEmpty ? 'UNCATEGORIZED' : safe;
  }

  /// Converts a SKU code into a Firebase-RTDB-safe key for `sku_registry`.
  static String rtdbSkuRegistryKey(String rawSku) {
    final trimmed = rawSku.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.replaceAll(RegExp(r'[.#$\[\]/]+'), '_');
  }

  /// Formats a 3-digit category code + 4-digit item sequence into a 7-digit SKU.
  static String formatCode(String categoryCode, int sequence) {
    final catPart = categoryCode.trim().padLeft(3, '0');
    final seqPart = sequence.toString().padLeft(4, '0');
    return '$catPart$seqPart';
  }

  /// Extracts an item's existing `numeric_sku` (trimmed) or empty string.
  static String extractFromMap(Map? item) {
    if (item == null) return '';
    return (item['numeric_sku'] ?? '').toString().trim();
  }

  /// Extracts the ordered, deduplicated `sku_history` list from an item map
  /// (oldest -> newest). Supports List or Firebase Map representations.
  static List<String> extractSkuHistory(Map? item) {
    if (item == null) return const [];
    final raw = item['sku_history'];
    final result = <String>[];
    final seenLower = <String>{};

    void addCode(dynamic val) {
      final s = (val ?? '').toString().trim();
      if (s.isEmpty) return;
      final lower = s.toLowerCase();
      if (seenLower.add(lower)) {
        result.add(s);
      }
    }

    if (raw is List) {
      for (final entry in raw) {
        addCode(entry);
      }
    } else if (raw is Map) {
      final entries = raw.entries.toList()
        ..sort((a, b) {
          final ai = int.tryParse(a.key.toString()) ?? 0;
          final bi = int.tryParse(b.key.toString()) ?? 0;
          return ai.compareTo(bi);
        });
      for (final entry in entries) {
        addCode(entry.value);
      }
    } else if (raw is String && raw.trim().isNotEmpty) {
      for (final part in raw.split(',')) {
        addCode(part);
      }
    }

    return result;
  }

  /// Returns all SKU codes belonging to [item] (oldest -> newest, deduplicated),
  /// ensuring the latest `numeric_sku` (if present) is always the final element.
  static List<String> extractAllSkus(Map? item) {
    if (item == null) return const [];
    final history = extractSkuHistory(item);
    final numericSku = extractFromMap(item);
    final sku = (item['sku'] ?? item['item_code'] ?? item['itemTag'] ?? '')
        .toString()
        .trim();

    return buildUpdatedSkuHistory(
      existingHistory: history,
      previousSku: sku,
      previousNumericSku: numericSku,
      newNumericSku: numericSku,
    );
  }

  /// Returns the latest SKU code for printing/display:
  /// prefers `numeric_sku`, then the last entry in `sku_history`, then `sku`/`item_code`.
  static String extractLatestSku(Map? item) {
    if (item == null) return '';
    final numericSku = extractFromMap(item);
    if (numericSku.isNotEmpty) return numericSku;

    final history = extractSkuHistory(item);
    if (history.isNotEmpty) return history.last;

    return (item['sku'] ?? item['item_code'] ?? item['code'] ?? '')
        .toString()
        .trim();
  }

  /// Returns all previous (non-latest) SKU codes for [item] that remain
  /// permanently reserved and scannable.
  static List<String> extractPreviousSkus(Map? item) {
    final all = extractAllSkus(item);
    if (all.length <= 1) return const [];
    final latest = extractLatestSku(item).toLowerCase();
    return all.where((code) => code.toLowerCase() != latest).toList();
  }

  /// Builds an updated ordered `sku_history` list (oldest -> newest) that NEVER
  /// deletes prior SKU codes and places [newNumericSku] (the latest code) last.
  static List<String> buildUpdatedSkuHistory({
    Iterable<String> existingHistory = const [],
    String previousNumericSku = '',
    String previousSku = '',
    String newNumericSku = '',
  }) {
    final ordered = <String>[];
    final seenLower = <String>{};

    void appendUnique(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty) return;
      final lower = clean.toLowerCase();
      if (seenLower.add(lower)) {
        ordered.add(clean);
      }
    }

    for (final code in existingHistory) {
      appendUnique(code);
    }
    appendUnique(previousSku);
    appendUnique(previousNumericSku);

    final latest = newNumericSku.trim();
    if (latest.isNotEmpty) {
      final latestLower = latest.toLowerCase();
      ordered.removeWhere((c) => c.toLowerCase() == latestLower);
      ordered.add(latest);
    }

    return ordered;
  }

  /// Returns `true` if [scannedCode] matches ANY SKU belonging to [item]
  /// (latest `numeric_sku`, `sku`, `item_code`, or any historical SKU in `sku_history`).
  static bool matchesAnySku(Map? item, String scannedCode) {
    if (item == null) return false;
    final lower = scannedCode.trim().toLowerCase();
    if (lower.isEmpty) return false;

    for (final code in extractAllSkus(item)) {
      if (code.toLowerCase() == lower) return true;
    }

    final itemCode = (item['item_code'] ?? '').toString().trim().toLowerCase();
    if (itemCode.isNotEmpty && itemCode == lower) return true;

    return false;
  }

  /// Returns `true` when an item needs a fresh `numeric_sku` allocated for [newCategory]:
  /// - Item currently has no `numeric_sku`
  /// - Normalized category key changed (e.g., UNCATEGORIZED -> LED PANEL, or Cat A -> Cat B)
  /// - Item has a stale uncategorized SKU (`000xxxx`) while [newCategory] is a real category
  static bool shouldReallocateForCategory({
    required String existingNumericSku,
    required String originalCategory,
    required String newCategory,
  }) {
    final existing = existingNumericSku.trim();
    final newKey = rtdbCategoryKey(newCategory);
    if (existing.isEmpty) return true;

    final oldKey = rtdbCategoryKey(originalCategory);
    if (oldKey != newKey) return true;

    // Self-heal items whose category was previously filled without updating their 000xxxx SKU
    if (existing.startsWith('000') && newKey != 'UNCATEGORIZED') return true;

    return false;
  }

  /// Determines whether the item's `sku` / `item_code` / `itemTag` fields should be
  /// updated to match the newly allocated `numeric_sku`.
  static bool shouldSyncPrimarySku({
    required String existingSku,
    required String oldNumericSku,
    required bool categoryChanged,
  }) {
    if (categoryChanged) return true;
    final cleanSku = existingSku.trim();
    if (cleanSku.isEmpty) return true;
    if (oldNumericSku.trim().isNotEmpty && cleanSku == oldNumericSku.trim()) {
      return true;
    }
    if (RegExp(r'^\d{7}$').hasMatch(cleanSku)) return true;
    return false;
  }

  /// Read-only live preview of the next numeric SKU for [rawCategory].
  /// Does not modify any database counters.
  static Future<String?> previewNextNumericSku(String rawCategory) async {
    try {
      try {
        await FirebaseAuthHelper.ensureSignedIn();
      } catch (_) {}
      final ckey = rtdbCategoryKey(rawCategory);
      final rootRef = FirebaseDatabase.instance.ref(categoryCodesPath);

      final catSnap = await rootRef
          .child(ckey)
          .get()
          .timeout(const Duration(seconds: 3));
      if (catSnap.exists && catSnap.value is Map) {
        final map = Map<String, dynamic>.from(catSnap.value as Map);
        final code =
            (map['code'] ?? (ckey == 'UNCATEGORIZED' ? '000' : ''))
                .toString()
                .trim();
        final lastSeq = int.tryParse((map['last_seq'] ?? '0').toString()) ?? 0;
        if (code.isNotEmpty) {
          return formatCode(code, lastSeq + 1);
        }
      }

      if (ckey == 'UNCATEGORIZED') {
        return formatCode('000', 1);
      }

      final metaSnap = await rootRef
          .child('_meta/last_category_code')
          .get()
          .timeout(const Duration(seconds: 3));
      final lastCat = int.tryParse((metaSnap.value ?? '0').toString()) ?? 0;
      return formatCode((lastCat + 1).toString(), 1);
    } catch (_) {
      return null;
    }
  }

  /// Atomically reserves a single [skuCode] for [itemKey] in `vijaya_holding/sku_registry`.
  ///
  /// Returns `true` if the SKU is now reserved for [itemKey] (either freshly reserved
  /// or already owned by [itemKey]), and `false` if it is already reserved for a
  /// DIFFERENT item (enforcing strict 1-to-1 SKU ownership).
  static Future<bool> reserveSkuForItem({
    required String skuCode,
    required String itemKey,
    String category = '',
  }) async {
    final safeSku = rtdbSkuRegistryKey(skuCode);
    final cleanKey = itemKey.trim();
    if (safeSku.isEmpty || cleanKey.isEmpty) return false;

    try {
      try {
        await FirebaseAuthHelper.ensureSignedIn();
      } catch (_) {}

      final regRef =
          FirebaseDatabase.instance.ref('$skuRegistryPath/$safeSku');
      bool ownedByThisItem = false;

      final txResult = await regRef.runTransaction((Object? current) {
        if (current is Map) {
          final existingOwner = (current['item_key'] ?? '').toString().trim();
          if (existingOwner.isNotEmpty && existingOwner != cleanKey) {
            return Transaction.abort();
          }
          ownedByThisItem = true;
          return Transaction.success(current);
        }

        ownedByThisItem = true;
        return Transaction.success({
          'item_key': cleanKey,
          'sku': skuCode.trim(),
          if (category.trim().isNotEmpty) 'category': category.trim(),
          'reserved_at': DateTime.now().millisecondsSinceEpoch,
        });
      }).timeout(const Duration(seconds: 6));

      return txResult.committed && ownedByThisItem;
    } catch (_) {
      // Fallback check: if offline/rules rejected overwrite, do not crash item save
      return false;
    }
  }

  /// Reserves all [skus] (both previous and latest) 1-to-1 for [itemKey].
  static Future<void> reserveSkusForItem({
    required String itemKey,
    required Iterable<String> skus,
    String category = '',
  }) async {
    final cleanKey = itemKey.trim();
    if (cleanKey.isEmpty) return;

    final unique = <String>{};
    for (final raw in skus) {
      final clean = raw.trim();
      if (clean.isNotEmpty) unique.add(clean);
    }

    for (final code in unique) {
      await reserveSkuForItem(
        skuCode: code,
        itemKey: cleanKey,
        category: category,
      );
    }
  }

  /// Looks up the single reserved `item_key` for any scanned [rawSku] (old or latest)
  /// from `vijaya_holding/sku_registry`.
  static Future<String?> lookupItemKeyBySku(String rawSku) async {
    final safeSku = rtdbSkuRegistryKey(rawSku);
    if (safeSku.isEmpty) return null;

    try {
      try {
        await FirebaseAuthHelper.ensureSignedIn();
      } catch (_) {}

      final snap = await FirebaseDatabase.instance
          .ref('$skuRegistryPath/$safeSku')
          .get()
          .timeout(const Duration(seconds: 5));
      if (snap.exists && snap.value is Map) {
        final map = Map<String, dynamic>.from(snap.value as Map);
        final itemKey = (map['item_key'] ?? '').toString().trim();
        if (itemKey.isNotEmpty) return itemKey;
      }
    } catch (_) {}
    return null;
  }

  /// Atomically allocates the next guaranteed-unique 7-digit `numeric_sku`
  /// for [rawCategory] using a Firebase RTDB transaction.
  ///
  /// When [reserveForItemKey] is provided, immediately reserves the allocated SKU
  /// 1-to-1 in `vijaya_holding/sku_registry/{sku}` and skips any code already owned
  /// by a different item.
  ///
  /// Returns `null` if offline or the transaction could not be committed.
  static Future<String?> allocateNextNumericSku(
    String rawCategory, {
    String? reserveForItemKey,
  }) async {
    final normName = CategoryNormalizer.normalize(rawCategory);
    final ckey = rtdbCategoryKey(normName);
    final displayName = normName.isEmpty ? 'UNCATEGORIZED' : normName;
    final ownerKey = (reserveForItemKey ?? '').trim();

    try {
      try {
        await FirebaseAuthHelper.ensureSignedIn();
      } catch (_) {}
      final rootRef = FirebaseDatabase.instance.ref(categoryCodesPath);

      // Retry up to 10 times only if a candidate SKU is already reserved for another item
      for (int attempt = 0; attempt < 10; attempt++) {
        String? allocated;

        final result = await rootRef.runTransaction((Object? current) {
          final Map<String, dynamic> root = {};
          if (current is Map) {
            current.forEach((k, v) {
              if (v is Map) {
                root[k.toString()] = Map<String, dynamic>.from(v);
              } else {
                root[k.toString()] = v;
              }
            });
          }

          final Map<String, dynamic> meta = root['_meta'] is Map
              ? Map<String, dynamic>.from(root['_meta'] as Map)
              : <String, dynamic>{};

          int lastCategoryCode =
              int.tryParse((meta['last_category_code'] ?? '0').toString()) ?? 0;

          // Ensure lastCategoryCode is at least as high as any existing numeric code
          root.forEach((k, v) {
            if (k != '_meta' && v is Map) {
              final existingCode =
                  int.tryParse((v['code'] ?? '0').toString()) ?? 0;
              if (existingCode > lastCategoryCode) {
                lastCategoryCode = existingCode;
              }
            }
          });

          final existingEntry = root[ckey];
          String catCode;
          int nextSeq;

          if (existingEntry is Map) {
            final entry = Map<String, dynamic>.from(existingEntry);
            catCode = (entry['code'] ?? '').toString().trim();
            if (catCode.isEmpty) {
              if (ckey == 'UNCATEGORIZED') {
                catCode = '000';
              } else {
                lastCategoryCode += 1;
                catCode = lastCategoryCode.toString().padLeft(3, '0');
              }
            }
            final lastSeq =
                int.tryParse((entry['last_seq'] ?? '0').toString()) ?? 0;
            nextSeq = lastSeq + 1;
            entry['code'] = catCode.padLeft(3, '0');
            entry['name'] = (entry['name'] ?? displayName).toString();
            entry['last_seq'] = nextSeq;
            root[ckey] = entry;
          } else {
            if (ckey == 'UNCATEGORIZED') {
              catCode = '000';
            } else {
              lastCategoryCode += 1;
              catCode = lastCategoryCode.toString().padLeft(3, '0');
            }
            nextSeq = 1;
            root[ckey] = {
              'code': catCode,
              'name': displayName,
              'last_seq': nextSeq,
            };
          }

          meta['last_category_code'] = lastCategoryCode;
          root['_meta'] = meta;
          allocated = formatCode(catCode, nextSeq);

          return Transaction.success(root);
        }).timeout(const Duration(seconds: 8));

        if (!result.committed || allocated == null || allocated!.isEmpty) {
          return null;
        }

        if (ownerKey.isEmpty) {
          return allocated;
        }

        // Enforce 1-to-1 SKU ownership in sku_registry
        final existingOwner = await lookupItemKeyBySku(allocated!);
        if (existingOwner != null &&
            existingOwner.isNotEmpty &&
            existingOwner != ownerKey) {
          continue;
        }

        await reserveSkuForItem(
          skuCode: allocated!,
          itemKey: ownerKey,
          category: displayName,
        );
        return allocated;
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  /// Ensures an existing item has a `numeric_sku`. If already present, returns
  /// it unchanged (and makes sure it is reserved in `sku_registry`); otherwise
  /// allocates a new one, preserves previous SKUs in `sku_history`, and saves to RTDB.
  static Future<String?> ensureNumericSkuForItem({
    required String itemKey,
    required String category,
    String? existingNumericSku,
    Map? itemData,
  }) async {
    final cleanKey = itemKey.trim();
    final existing = (existingNumericSku ?? extractFromMap(itemData)).trim();
    if (existing.isNotEmpty) {
      if (cleanKey.isNotEmpty) {
        final allSkus = itemData != null ? extractAllSkus(itemData) : [existing];
        await reserveSkusForItem(
          itemKey: cleanKey,
          skus: allSkus,
          category: category,
        );
      }
      return existing;
    }

    final allocated = await allocateNextNumericSku(
      category,
      reserveForItemKey: cleanKey.isNotEmpty ? cleanKey : null,
    );
    if (allocated == null || allocated.isEmpty) return null;

    final updatedHistory = buildUpdatedSkuHistory(
      existingHistory: extractSkuHistory(itemData),
      previousSku: (itemData?['sku'] ?? itemData?['item_code'] ?? '').toString(),
      newNumericSku: allocated,
    );

    if (cleanKey.isNotEmpty) {
      try {
        await FirebaseDatabase.instance
            .ref('vijaya_holding/items/$cleanKey')
            .update({
          'numeric_sku': allocated,
          'sku_history': updatedHistory,
        });
        await reserveSkusForItem(
          itemKey: cleanKey,
          skus: updatedHistory,
          category: category,
        );
      } catch (_) {}
    }
    return allocated;
  }
}
