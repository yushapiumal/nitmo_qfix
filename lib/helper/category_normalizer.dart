import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Standardizes item category names and prevents duplicate/typo categories
/// across Mobile, Tablet, and suggestions caches.
class CategoryNormalizer {
  CategoryNormalizer._();

  /// Normalizes a category string into a clean, canonical UPPERCASE format:
  /// - Trims whitespace
  /// - Replaces `A/C` -> `AC`
  /// - Strips stray punctuation (.,;:'"!?`) so `LED CHIP.` -> `LED CHIP`
  /// - Collapses multiple internal spaces into a single space
  /// - Converts to UPPERCASE
  static String normalize(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';

    var s = trimmed.toUpperCase();
    // Normalize common slash abbreviation A/C -> AC
    s = s.replaceAll(RegExp(r'\bA\s*/\s*C\b'), 'AC');
    // Normalize apostrophe-s plurals like HOME APPLIANCE'S -> HOME APPLIANCES
    s = s.replaceAll(RegExp(r"'S\b"), 'S');
    // Remove stray punctuation (dots, commas, quotes, semicolons, etc.)
    s = s.replaceAll(RegExp(r"""[.,;:'"!?`~]+"""), ' ');
    // Normalize spacing around slashes (e.g. "MP4/ MP3" -> "MP4/MP3")
    s = s.replaceAll(RegExp(r'\s*/\s*'), '/');
    // Collapse multiple spaces into one
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  /// Aggressive comparison key used to detect near-exact duplicates that only
  /// differ by spaces, hyphens, slashes, or singular/plural trailing 'S'.
  static String comparisonKey(String raw) {
    var s = normalize(raw);
    if (s.isEmpty) return '';
    // Singularize trailing 'S' on the last word when safe
    final words = s.split(' ');
    if (words.isNotEmpty) {
      final last = words.last;
      if (last.length > 3 &&
          last.endsWith('S') &&
          !last.endsWith('SS') &&
          !last.endsWith('US') &&
          !last.endsWith('IS') &&
          !last.endsWith('ICS')) {
        words[words.length - 1] = last.substring(0, last.length - 1);
      }
    }
    return words.join('').replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  /// Normalizes and deduplicates a collection of category strings.
  static List<String> deduplicateCategories(Iterable<String> rawCategories) {
    final seen = <String, String>{};
    for (final raw in rawCategories) {
      final norm = normalize(raw);
      if (norm.isEmpty) continue;
      seen.putIfAbsent(norm, () => norm);
    }
    final list = seen.values.toList()..sort();
    return list;
  }

  /// Returns an existing canonical category if [raw] matches one exactly after
  /// normalization or space/plural folding (e.g. `LED CHIP.` -> `LED CHIP`,
  /// `FLASH LIGHT` -> `FLASHLIGHT`, `SPEAKER` -> `SPEAKERS`).
  static String? findExactMatch(String raw, Iterable<String> existingCategories) {
    final norm = normalize(raw);
    if (norm.isEmpty) return null;

    final existingNorms = <String>{};
    final byCompKey = <String, String>{};
    for (final item in existingCategories) {
      final en = normalize(item);
      if (en.isEmpty) continue;
      existingNorms.add(en);
      final ck = comparisonKey(en);
      if (ck.isNotEmpty) {
        byCompKey.putIfAbsent(ck, () => en);
      }
    }

    if (existingNorms.contains(norm)) return norm;

    final ck = comparisonKey(norm);
    if (ck.isNotEmpty && byCompKey.containsKey(ck)) {
      return byCompKey[ck];
    }
    return null;
  }

  /// Computes Levenshtein edit distance between two strings.
  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    var prev = List<int>.generate(b.length + 1, (i) => i);
    var curr = List<int>.filled(b.length + 1, 0);

    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      final ca = a.codeUnitAt(i - 1);
      for (var j = 1; j <= b.length; j++) {
        final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }

  /// Computes similarity score in [0.0, 1.0] combining normalized Levenshtein
  /// distance, space-free comparison, and transposition awareness.
  static double _similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    if (a == b) return 1.0;

    final maxLen = math.max(a.length, b.length);
    final dist = _levenshtein(a, b);
    final rawScore = 1.0 - (dist / maxLen);

    final ca = comparisonKey(a);
    final cb = comparisonKey(b);
    double compScore = 0.0;
    if (ca.isNotEmpty && cb.isNotEmpty) {
      final cMax = math.max(ca.length, cb.length);
      compScore = 1.0 - (_levenshtein(ca, cb) / cMax);
    }

    // Bonus for swapped adjacent letters (e.g. SWTICH vs SWITCH, Blub vs BULB, ELD vs LED)
    double anagramBonus = 0.0;
    if (ca.length >= 4 && ca.length == cb.length) {
      final sa = (ca.split('')..sort()).join();
      final sb = (cb.split('')..sort()).join();
      if (sa == sb) {
        anagramBonus = 0.92;
      }
    }

    return math.max(math.max(rawScore, compScore), anagramBonus);
  }

  /// Finds existing categories that look like typos or close variants of [raw].
  static List<String> findSimilar(
    String raw,
    Iterable<String> existingCategories, {
    int maxResults = 4,
  }) {
    final norm = normalize(raw);
    if (norm.length < 2) return const [];

    final uniqueExisting = deduplicateCategories(existingCategories);
    final scored = <MapEntry<String, double>>[];

    for (final candidate in uniqueExisting) {
      if (candidate == norm) continue;
      final score = _similarity(norm, candidate);
      final dist = _levenshtein(comparisonKey(norm), comparisonKey(candidate));

      // Threshold adapts slightly to word length so short words like BULB/Blub
      // and long words like VOLUME CONTROLER / VOLUME CONTROLLER both match.
      final bool isClose = (norm.length <= 5 && dist <= 2 && score >= 0.50) ||
          (norm.length > 5 && score >= 0.72) ||
          (dist <= 2 && math.min(norm.length, candidate.length) >= 4);

      if (isClose) {
        scored.add(MapEntry(candidate, score));
      }
    }

    scored.sort((a, b) => b.value.compareTo(a.value));
    return scored.take(maxResults).map((e) => e.key).toList();
  }

  /// Normalizes [rawInput], auto-maps exact/case/punctuation/plural matches to
  /// an existing category, or prompts the user if a similar category exists
  /// (or if they are creating a brand-new category).
  ///
  /// Returns the chosen clean category string, or `null` if cancelled.
  static Future<String?> resolveOrConfirmCategory({
    required BuildContext context,
    required String rawInput,
    required Iterable<String> existingCategories,
  }) async {
    final normalized = normalize(rawInput);
    if (normalized.isEmpty) return '';

    // 1. Exact or spacing/plural/punctuation match -> reuse silently
    final exactMatch = findExactMatch(normalized, existingCategories);
    if (exactMatch != null) {
      return exactMatch;
    }

    // 2. Look for close typos / similar categories
    final similar = findSimilar(normalized, existingCategories);

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(
                similar.isNotEmpty
                    ? Icons.warning_amber_rounded
                    : Icons.add_circle_outline_rounded,
                color: similar.isNotEmpty ? Colors.orange.shade700 : Colors.blue.shade700,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  similar.isNotEmpty ? 'Similar Category Found' : 'New Category',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (similar.isNotEmpty) ...[
                  Text(
                    'Category "$normalized" is not in the list yet. Did you mean one of these existing categories?',
                    style: const TextStyle(fontSize: 13.5),
                  ),
                  const SizedBox(height: 12),
                  ...similar.map(
                    (cat) => Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green.shade600,
                          foregroundColor: Colors.white,
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.check_circle_outline, size: 18),
                        label: Text(
                          'Use "$cat"',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        onPressed: () => Navigator.of(ctx).pop(cat),
                      ),
                    ),
                  ),
                ] else ...[
                  Text(
                    '"$normalized" is a brand-new category. Please check the spelling before creating it so duplicate categories are not added.',
                    style: const TextStyle(fontSize: 13.5),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('Cancel'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(normalized),
              child: Text(
                similar.isNotEmpty ? 'Create "$normalized" Anyway' : 'Create "$normalized"',
              ),
            ),
          ],
        );
      },
    );
  }
}
