import 'package:firebase_database/firebase_database.dart';
import 'package:qfix_nitmo_new/helper/category_normalizer.dart';
import 'package:qfix_nitmo_new/helper/firebase_auth_helper.dart';

/// Manages short, guaranteed-unique 7-digit numeric SKUs (`CCCIIII`):
/// - `CCC`: 3-digit category code (`000` for UNCATEGORIZED, `001`..`999` for categories)
/// - `IIII`: 4-digit sequential item number within that category (`0001`..`9999`)
///
/// Uses Firebase RTDB atomic transactions on `vijaya_holding/category_codes` so
/// concurrent users never collide or generate duplicate SKUs.
class NumericSkuHelper {
  NumericSkuHelper._();

  static const String categoryCodesPath = 'vijaya_holding/category_codes';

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
        final code = (map['code'] ?? (ckey == 'UNCATEGORIZED' ? '000' : '')).toString().trim();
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

  /// Atomically allocates the next guaranteed-unique 7-digit `numeric_sku`
  /// for [rawCategory] using a Firebase RTDB transaction.
  ///
  /// Returns `null` if offline or the transaction could not be committed.
  static Future<String?> allocateNextNumericSku(String rawCategory) async {
    final normName = CategoryNormalizer.normalize(rawCategory);
    final ckey = rtdbCategoryKey(normName);
    final displayName = normName.isEmpty ? 'UNCATEGORIZED' : normName;

    try {
      try {
        await FirebaseAuthHelper.ensureSignedIn();
      } catch (_) {}
      final rootRef = FirebaseDatabase.instance.ref(categoryCodesPath);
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
            final existingCode = int.tryParse((v['code'] ?? '0').toString()) ?? 0;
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
          final lastSeq = int.tryParse((entry['last_seq'] ?? '0').toString()) ?? 0;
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

      if (result.committed && allocated != null && allocated!.isNotEmpty) {
        return allocated;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Ensures an existing item has a `numeric_sku`. If already present, returns
  /// it unchanged; otherwise allocates a new one and saves only `numeric_sku`
  /// on the item in RTDB without touching `sku` or `item_code`.
  static Future<String?> ensureNumericSkuForItem({
    required String itemKey,
    required String category,
    String? existingNumericSku,
  }) async {
    final existing = (existingNumericSku ?? '').trim();
    if (existing.isNotEmpty) return existing;

    final allocated = await allocateNextNumericSku(category);
    if (allocated == null || allocated.isEmpty) return null;

    if (itemKey.trim().isNotEmpty) {
      try {
        await FirebaseDatabase.instance
            .ref('vijaya_holding/items/${itemKey.trim()}')
            .update({'numeric_sku': allocated});
      } catch (_) {}
    }
    return allocated;
  }
}
