import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Pre-normalized, lightweight representation of an inventory item for
/// sub-millisecond on-device full-text search across Item Name, SKU, Model,
/// Category, Sub-Category, CC Code, Location(s), Options, and full Description.
class IndexedInventoryItem {
  final Map<String, dynamic> item;
  final String key;
  final String name;
  final String sku;
  final String numericSku;
  final List<String> skuHistory;
  final String model;
  final String category;
  final String subCategory;
  final String description;
  final String location;
  final String options;
  final String price;
  final int qty;

  final String nameLower;
  final String skuLower;
  final String numericSkuLower;
  final Set<String> allSkusLower;
  final String modelLower;
  final String categoryLower;
  final String subCategoryLower;
  final String descriptionLower;
  final String locationLower;
  final String optionsLower;
  final String rawLower;
  final String cleanText;
  final String compactAll;
  final String compactName;
  final String compactSku;
  final String compactModel;
  final String compactCategory;
  final String compactSubCategory;

  /// Per-field normalized token & stem sets for weighted full-text scoring.
  final Set<String> idTokens; // numeric_sku, sku_history, SKU, model, cc_code
  final Set<String> nameTokens; // item_name
  final Set<String> categoryTokens; // category, sub_category
  final Set<String> metaTokens; // location, locations, options, extra_options
  final Set<String> descTokens; // description & other text fields
  final List<String> nameTokenOrder; // ordered tokens in name for proximity bonus

  const IndexedInventoryItem({
    required this.item,
    required this.key,
    required this.name,
    required this.sku,
    this.numericSku = '',
    this.skuHistory = const [],
    required this.model,
    required this.category,
    required this.subCategory,
    required this.description,
    required this.location,
    required this.options,
    required this.price,
    required this.qty,
    required this.nameLower,
    required this.skuLower,
    this.numericSkuLower = '',
    this.allSkusLower = const {},
    required this.modelLower,
    required this.categoryLower,
    required this.subCategoryLower,
    required this.descriptionLower,
    required this.locationLower,
    required this.optionsLower,
    required this.rawLower,
    required this.cleanText,
    required this.compactAll,
    required this.compactName,
    required this.compactSku,
    required this.compactModel,
    required this.compactCategory,
    required this.compactSubCategory,
    required this.idTokens,
    required this.nameTokens,
    required this.categoryTokens,
    required this.metaTokens,
    required this.descTokens,
    required this.nameTokenOrder,
  });

  String get displayTitle =>
      name.isNotEmpty ? name : (sku.isNotEmpty ? sku : 'Unnamed Item');
}

class ItemSearchResult {
  final List<Map<String, dynamic>> items;
  final String? typoSuggestion;
  final bool isTypoCorrected;
  final bool isPartialMatch;
  final List<String> matchedTokens;

  const ItemSearchResult({
    required this.items,
    this.typoSuggestion,
    this.isTypoCorrected = false,
    this.isPartialMatch = false,
    this.matchedTokens = const [],
  });
}

/// Shared multi-token highlighter for both autocomplete suggestions and
/// DashScreen full-text search result cards.
class ItemSearchHighlighter {
  static final RegExp _tokenSplit = RegExp(r'[^a-z0-9]+');

  /// Extracts unique normalized search tokens from a raw query string.
  static List<String> extractHighlightTokens(String query) {
    final lower = query.trim().toLowerCase();
    if (lower.isEmpty) return const [];
    final seen = <String>{};
    final tokens = <String>[];
    for (final t in lower.split(_tokenSplit)) {
      if (t.isNotEmpty && seen.add(t)) {
        tokens.add(t);
        final stemmed = ItemSearchIndex.stemToken(t);
        if (stemmed != t && stemmed.length >= 3 && seen.add(stemmed)) {
          tokens.add(stemmed);
        }
      }
    }
    // Match longer tokens first so sub-tokens don't fracture longer highlights
    tokens.sort((a, b) => b.length.compareTo(a.length));
    return tokens;
  }

  /// Builds `TextSpan`s highlighting EVERY matched full-text query token
  /// (case-insensitive, supports out-of-order multi-word queries like `"lg 25uf"`).
  static List<TextSpan> buildHighlightedSpans(
    String text,
    String query, {
    Color highlightColor = Colors.black,
    Color? highlightBackground,
    FontWeight highlightWeight = FontWeight.bold,
  }) {
    if (text.isEmpty || query.trim().isEmpty) {
      return [TextSpan(text: text)];
    }

    final tokens = extractHighlightTokens(query);
    if (tokens.isEmpty) {
      return [TextSpan(text: text)];
    }

    final lower = text.toLowerCase();
    final ranges = <_HighlightRange>[];

    for (final token in tokens) {
      int start = 0;
      while (true) {
        final idx = lower.indexOf(token, start);
        if (idx == -1) break;
        ranges.add(_HighlightRange(idx, idx + token.length));
        start = idx + token.length;
      }
    }

    if (ranges.isEmpty) {
      return [TextSpan(text: text)];
    }

    // Merge overlapping / adjacent highlight spans
    ranges.sort((a, b) => a.start.compareTo(b.start));
    final merged = <_HighlightRange>[ranges.first];
    for (int i = 1; i < ranges.length; i++) {
      final prev = merged.last;
      final curr = ranges[i];
      if (curr.start <= prev.end) {
        merged[merged.length - 1] =
            _HighlightRange(prev.start, math.max(prev.end, curr.end));
      } else {
        merged.add(curr);
      }
    }

    final spans = <TextSpan>[];
    int cursor = 0;
    for (final r in merged) {
      if (r.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, r.start)));
      }
      spans.add(
        TextSpan(
          text: text.substring(r.start, r.end),
          style: TextStyle(
            fontWeight: highlightWeight,
            color: highlightColor,
            backgroundColor: highlightBackground,
          ),
        ),
      );
      cursor = r.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return spans;
  }

  /// Extracts a concise snippet around the first matching token inside a long
  /// text field (e.g. item description) so users see why the item matched.
  static String? extractMatchSnippet(
    String text,
    String query, {
    int maxChars = 110,
  }) {
    final clean = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty || query.trim().isEmpty) return null;

    final tokens = extractHighlightTokens(query);
    if (tokens.isEmpty) return null;

    final lower = clean.toLowerCase();
    int firstHit = -1;
    for (final t in tokens) {
      final idx = lower.indexOf(t);
      if (idx != -1 && (firstHit == -1 || idx < firstHit)) {
        firstHit = idx;
      }
    }
    if (firstHit == -1) return null;

    if (clean.length <= maxChars) return clean;

    final half = maxChars ~/ 2;
    int start = math.max(0, firstHit - half ~/ 2);
    int end = math.min(clean.length, start + maxChars);
    if (end - start < maxChars) {
      start = math.max(0, end - maxChars);
    }

    final prefix = start > 0 ? '...' : '';
    final suffix = end < clean.length ? '...' : '';
    return '$prefix${clean.substring(start, end).trim()}$suffix';
  }
}

class _HighlightRange {
  final int start;
  final int end;
  const _HighlightRange(this.start, this.end);
}

/// On-device Full-Text Search Engine for inventory items.
///
/// Features:
/// - Inverted token & stem index with fast prefix bucket lookup (<1ms queries)
/// - Deep field extraction (name, SKU, model, category, sub-category, CC code,
///   locations list, extra_options map, and full descriptions up to 2000 chars)
/// - English plural/singular stemming ("capacitors" <-> "capacitor", "batteries" <-> "battery")
/// - Multi-word per-token fuzzy typo tolerance (Damerau-Levenshtein)
/// - BM25-inspired IDF + field-weighted relevance ranking + phrase/proximity boost
/// - Automatic partial-match fallback for multi-word queries with zero full matches
class ItemSearchIndex {
  static final RegExp _nonAlnum = RegExp(r'[^a-z0-9]');
  static final RegExp _nonAlnumSplit = RegExp(r'[^a-z0-9]+');
  static final RegExp _whitespaceSplit = RegExp(r'\s+');
  static final RegExp _edgeNonAlnum = RegExp(r'^[^a-z0-9]+|[^a-z0-9]+$');
  static final RegExp _letterDigitBoundary =
      RegExp(r'(?<=[a-z])(?=[0-9])|(?<=[0-9])(?=[a-z])');
  static final RegExp _hasDigit = RegExp(r'[0-9]');

  /// Top-level-compatible factory for `compute(ItemSearchIndex.buildFromItems, items)`
  /// so indexing thousands of items never blocks the Flutter UI thread.
  static ItemSearchIndex buildFromItems(List<Map<String, dynamic>> items) {
    final index = ItemSearchIndex();
    index.rebuild(items);
    return index;
  }

  static const Set<String> _nonSearchableKeys = {
    'photo_url',
    'photo',
    'image',
    'image_url',
    '_key',
    'timestamp',
    'created_at',
    'updated_at',
    'created_by',
    'createdBy',
    'updated_by',
    'need_admin_approval',
    'admin_approval_requested_at',
  };

  List<IndexedInventoryItem> _entries = const [];
  List<String> _distinctCategories = const [];

  /// Exact token / stemmed token -> set of entry indices.
  final Map<String, Set<int>> _invertedIndex = {};

  /// 2-char prefix -> vocabulary tokens starting with that prefix (fast prefix & fuzzy lookup).
  final Map<String, Set<String>> _prefixBuckets = {};

  /// All indexed vocabulary tokens (for typo recovery).
  final Set<String> _vocabulary = {};

  /// IDF weight per indexed token.
  final Map<String, double> _idf = {};

  int get length => _entries.length;
  bool get isEmpty => _entries.isEmpty;

  /// Lightweight inventory-safe English stemmer (plural/singular & common suffixes).
  static String stemToken(String token) {
    final t = token.toLowerCase();
    if (t.length <= 3 || _hasDigit.hasMatch(t)) return t;

    if (t.endsWith('ies') && t.length > 4) {
      // batteries -> battery, accessories -> accessory
      return '${t.substring(0, t.length - 3)}y';
    }
    if (t.endsWith('ches') ||
        t.endsWith('shes') ||
        t.endsWith('xes') ||
        t.endsWith('zes') ||
        t.endsWith('sses')) {
      // switches -> switch, brushes -> brush, boxes -> box
      return t.substring(0, t.length - 2);
    }
    if (t.endsWith('ves') && t.length > 4) {
      // valves stays valve via 's' rule; shelves -> shelf, knives -> knif/knife
      if (t.endsWith('lves') && t != 'valves') {
        return '${t.substring(0, t.length - 3)}f';
      }
    }
    if (t.endsWith('s') && !t.endsWith('ss') && !t.endsWith('us') && !t.endsWith('is')) {
      // capacitors -> capacitor, motors -> motor, fuses -> fuse
      return t.substring(0, t.length - 1);
    }
    return t;
  }

  /// Tokenizes a string into normalized tokens, stemmed tokens, preserved
  /// hyphenated codes (e.g. "s-240-12"), and letter-digit sub-tokens
  /// (e.g. "25uF" -> ["25uf", "25", "uf"], "S240" -> ["s240", "s", "240"]).
  static Set<String> _tokenizeField(String text, {List<String>? orderedOut}) {
    final tokens = <String>{};
    if (text.isEmpty) return tokens;

    final lower = text.toLowerCase();

    // Preserve hyphenated / slashed model & SKU codes as whole tokens too (e.g. "s-240-12")
    if (lower.contains('-')) {
      for (final chunk in lower.split(_whitespaceSplit)) {
        if (!chunk.contains('-')) continue;
        final trimmedChunk = chunk.replaceAll(_edgeNonAlnum, '');
        if (trimmedChunk.length >= 2 && trimmedChunk.contains('-')) {
          tokens.add(trimmedChunk);
          final compactChunk = trimmedChunk.replaceAll(_nonAlnum, '');
          if (compactChunk.length >= 2) tokens.add(compactChunk);
        }
      }
    }

    for (final raw in lower.split(_nonAlnumSplit)) {
      if (raw.isEmpty) continue;
      tokens.add(raw);
      orderedOut?.add(raw);

      final stem = stemToken(raw);
      if (stem != raw) {
        tokens.add(stem);
      }

      // Split letter/digit boundaries (e.g. "25uf" -> "25", "uf"; "s240" -> "s", "240")
      if (raw.length >= 2 && _hasDigit.hasMatch(raw)) {
        final parts = raw.split(_letterDigitBoundary);
        if (parts.length > 1) {
          for (final p in parts) {
            if (p.isNotEmpty) {
              tokens.add(p);
              final pStem = stemToken(p);
              if (pStem != p) tokens.add(pStem);
            }
          }
        }
      }
    }
    return tokens;
  }

  /// Recursively extracts readable text from nested Maps/Lists (e.g. `extra_options`, `locations`).
  static void _collectNestedText(dynamic value, List<String> out, {int depth = 0}) {
    if (value == null || depth > 3) return;
    if (value is String) {
      final s = value.trim();
      if (s.isEmpty || s.length > 2000) return;
      if (s.startsWith('rtdb://') ||
          s.startsWith('firestore://') ||
          s.startsWith('data:image/') ||
          s.startsWith('/9j/')) {
        return;
      }
      out.add(s);
    } else if (value is num) {
      out.add(value.toString());
    } else if (value is List) {
      for (final elem in value) {
        _collectNestedText(elem, out, depth: depth + 1);
      }
    } else if (value is Map) {
      value.forEach((k, v) {
        final ks = k.toString().trim();
        if (_nonSearchableKeys.contains(ks)) return;
        if (ks.isNotEmpty && ks.length <= 40 && !ks.startsWith('_')) {
          // Include meaningful option keys like "voltage", "color", "size"
          if (v is! Map && v is! List) {
            final vs = v?.toString().trim() ?? '';
            if (vs.isNotEmpty && vs != '0' && vs != 'false') {
              out.add(vs);
            }
          } else {
            _collectNestedText(v, out, depth: depth + 1);
          }
        } else {
          _collectNestedText(v, out, depth: depth + 1);
        }
      });
    }
  }

  /// Builds the full-text inverted index & IDF table whenever the item list updates.
  void rebuild(List<Map<String, dynamic>> items) {
    final built = <IndexedInventoryItem>[];
    final categoryMap = <String, String>{};
    _invertedIndex.clear();
    _prefixBuckets.clear();
    _vocabulary.clear();
    _idf.clear();

    for (int i = 0; i < items.length; i++) {
      final data = items[i];
      final key = (data['_key'] ?? data['timestamp'] ?? '').toString().trim();
      final name = (data['item_name'] ?? data['itemName'] ?? data['name'] ?? '')
          .toString()
          .trim();
      final numericSku = (data['numeric_sku'] ?? '').toString().trim();
      final skuHistory = <String>[];
      final rawHistory = data['sku_history'];
      if (rawHistory is List) {
        for (final entry in rawHistory) {
          final s = (entry ?? '').toString().trim();
          if (s.isNotEmpty) skuHistory.add(s);
        }
      } else if (rawHistory is Map) {
        for (final entry in rawHistory.values) {
          final s = (entry ?? '').toString().trim();
          if (s.isNotEmpty) skuHistory.add(s);
        }
      }
      final sku = (data['sku'] ??
              data['item_code'] ??
              data['itemCode'] ??
              data['barcode'] ??
              data['code'] ??
              '')
          .toString()
          .trim();
      final model = (data['model'] ??
              data['model_no'] ??
              data['modelNo'] ??
              data['model_number'] ??
              data['modelNumber'] ??
              '')
          .toString()
          .trim();
      final ccCode =
          (data['cc_code'] ?? data['ccCode'] ?? '').toString().trim();
      final category = (data['category'] ??
              data['item_category'] ??
              data['itemCategory'] ??
              data['cat'] ??
              '')
          .toString()
          .trim();
      final subCategory =
          (data['sub_category'] ?? data['subCategory'] ?? '').toString().trim();
      final description = (data['description'] ??
              data['itemDescription'] ??
              data['item_description'] ??
              data['notes'] ??
              '')
          .toString()
          .trim();
      final location = (data['location'] ?? '').toString().trim();
      final options =
          (data['options'] ?? data['item_options'] ?? '').toString().trim();
      final price = (data['price'] ??
              data['itemRetailPrice'] ??
              data['item_price'] ??
              '')
          .toString()
          .trim();
      final qty = int.tryParse(
            (data['quantity'] ?? data['itemQuantity'] ?? '0').toString(),
          ) ??
          0;

      if (category.isNotEmpty) {
        categoryMap.putIfAbsent(category.toLowerCase(), () => category);
      }
      if (subCategory.isNotEmpty) {
        categoryMap.putIfAbsent(subCategory.toLowerCase(), () => subCategory);
      }

      // Extract nested metadata text (locations array, extra_options map, option_1, option_2, uom, brand)
      final metaParts = <String>[
        if (location.isNotEmpty) location,
        if (options.isNotEmpty) options,
        if ((data['option_1'] ?? '').toString().trim().isNotEmpty)
          data['option_1'].toString().trim(),
        if ((data['option_2'] ?? '').toString().trim().isNotEmpty)
          data['option_2'].toString().trim(),
        if ((data['uom'] ?? '').toString().trim().isNotEmpty)
          data['uom'].toString().trim(),
        if ((data['brand'] ?? '').toString().trim().isNotEmpty)
          data['brand'].toString().trim(),
      ];
      if (data['locations'] != null) {
        _collectNestedText(data['locations'], metaParts);
      }
      if (data['extra_options'] != null) {
        _collectNestedText(data['extra_options'], metaParts);
      }

      // Extract all remaining searchable text fields (including long descriptions up to 2000 chars)
      final descParts = <String>[
        if (description.isNotEmpty) description,
      ];
      data.forEach((k, value) {
        if (_nonSearchableKeys.contains(k) || value == null) return;
        if (k == 'locations' || k == 'extra_options') return;
        if (value is String) {
          final s = value.trim();
          if (s.isEmpty || s.length > 2000) return;
          if (s.startsWith('rtdb://') ||
              s.startsWith('firestore://') ||
              s.startsWith('data:image/') ||
              s.startsWith('/9j/')) {
            return;
          }
          descParts.add(s);
        } else if (value is num) {
          descParts.add(value.toString());
        }
      });

      final skuHistoryText = skuHistory.join(' ');
      final idText = '$numericSku $skuHistoryText $sku $model $ccCode'.trim();
      final catText = '$category $subCategory'.trim();
      final metaText = metaParts.join(' ');
      final descText = descParts.join(' ');

      final nameOrder = <String>[];
      final idTokens = _tokenizeField(idText);
      final nameTokens = _tokenizeField(name, orderedOut: nameOrder);
      final categoryTokens = _tokenizeField(catText);
      final metaTokens = _tokenizeField(metaText);
      final descTokens = _tokenizeField(descText);

      // Also index separator-stripped SKU/Model/CC as tokens (e.g. "avhz5250bt")
      final compactNumericSku = numericSku.toLowerCase().replaceAll(_nonAlnum, '');
      final compactSku = sku.toLowerCase().replaceAll(_nonAlnum, '');
      final compactModel = model.toLowerCase().replaceAll(_nonAlnum, '');
      final compactCc = ccCode.toLowerCase().replaceAll(_nonAlnum, '');
      if (compactNumericSku.length >= 2) idTokens.add(compactNumericSku);
      if (compactSku.length >= 2) idTokens.add(compactSku);
      if (compactModel.length >= 2) idTokens.add(compactModel);
      if (compactCc.length >= 2) idTokens.add(compactCc);

      final allSkusLower = <String>{
        if (numericSku.isNotEmpty) numericSku.toLowerCase(),
        if (sku.isNotEmpty) sku.toLowerCase(),
        for (final h in skuHistory) h.toLowerCase(),
      };
      for (final h in skuHistory) {
        final compactHist = h.toLowerCase().replaceAll(_nonAlnum, '');
        if (compactHist.length >= 2) idTokens.add(compactHist);
      }

      final allTokens = <String>{
        ...idTokens,
        ...nameTokens,
        ...categoryTokens,
        ...metaTokens,
        ...descTokens,
      };

      // Populate inverted index & 2-char prefix buckets
      for (final tok in allTokens) {
        (_invertedIndex[tok] ??= <int>{}).add(i);
        _vocabulary.add(tok);
        if (tok.length >= 2) {
          (_prefixBuckets[tok.substring(0, 2)] ??= <String>{}).add(tok);
        } else {
          (_prefixBuckets[tok] ??= <String>{}).add(tok);
        }
      }

      final rawCombined = [
        if (name.isNotEmpty) name,
        if (catText.isNotEmpty) catText,
        if (idText.isNotEmpty) idText,
        if (metaText.isNotEmpty) metaText,
        if (descText.isNotEmpty) descText,
      ].join(' ');

      final rawLower = rawCombined.toLowerCase();
      final cleanText = rawLower.replaceAll(_nonAlnum, ' ');
      final compactAll = rawLower.replaceAll(_nonAlnum, '');

      final nameLower = name.toLowerCase();
      final skuLower = sku.toLowerCase();
      final numericSkuLower = numericSku.toLowerCase();
      final modelLower = model.toLowerCase();
      final categoryLower = category.toLowerCase();
      final subCategoryLower = subCategory.toLowerCase();

      built.add(
        IndexedInventoryItem(
          item: data,
          key: key,
          name: name,
          sku: sku,
          numericSku: numericSku,
          skuHistory: skuHistory,
          model: model,
          category: category,
          subCategory: subCategory,
          description: description,
          location: location,
          options: options,
          price: price,
          qty: qty,
          nameLower: nameLower,
          skuLower: skuLower,
          numericSkuLower: numericSkuLower,
          allSkusLower: allSkusLower,
          modelLower: modelLower,
          categoryLower: categoryLower,
          subCategoryLower: subCategoryLower,
          descriptionLower: description.toLowerCase(),
          locationLower: location.toLowerCase(),
          optionsLower: options.toLowerCase(),
          rawLower: rawLower,
          cleanText: cleanText,
          compactAll: compactAll,
          compactName: nameLower.replaceAll(_nonAlnum, ''),
          compactSku: compactSku,
          compactModel: compactModel,
          compactCategory: categoryLower.replaceAll(_nonAlnum, ''),
          compactSubCategory: subCategoryLower.replaceAll(_nonAlnum, ''),
          idTokens: idTokens,
          nameTokens: nameTokens,
          categoryTokens: categoryTokens,
          metaTokens: metaTokens,
          descTokens: descTokens,
          nameTokenOrder: nameOrder,
        ),
      );
    }

    // Compute BM25-style IDF weights: rarer tokens carry higher relevance weight
    final totalDocs = built.length;
    if (totalDocs > 0) {
      _invertedIndex.forEach((tok, posting) {
        _idf[tok] = math.log((totalDocs + 1) / (posting.length + 1)) + 1.0;
      });
    }

    _entries = built;
    _distinctCategories = categoryMap.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Returns top matching distinct Category / Sub-Category names for autocomplete.
  List<String> getCategorySuggestions(String rawQuery, {int limit = 2}) {
    final query = rawQuery.trim().toLowerCase();
    if (query.isEmpty || _distinctCategories.isEmpty) return const [];
    final compactQuery = query.replaceAll(_nonAlnum, '');
    final stemmedQuery = stemToken(query);

    final scored = <MapEntry<int, String>>[];
    for (final cat in _distinctCategories) {
      final lower = cat.toLowerCase();
      int score = 0;
      if (lower == query || stemToken(lower) == stemmedQuery) {
        score = 100;
      } else if (lower.startsWith(query) || lower.startsWith(stemmedQuery)) {
        score = 80;
      } else if (lower.contains(' $query') || lower.contains(' $stemmedQuery')) {
        score = 60;
      } else if (lower.contains(query) || lower.contains(stemmedQuery)) {
        score = 40;
      } else if (compactQuery.isNotEmpty &&
          lower.replaceAll(_nonAlnum, '').contains(compactQuery)) {
        score = 30;
      }
      if (score > 0) {
        scored.add(MapEntry(score, cat));
      }
    }

    if (scored.isEmpty) return const [];
    scored.sort((a, b) {
      final cmp = b.key.compareTo(a.key);
      if (cmp != 0) return cmp;
      return a.value.toLowerCase().compareTo(b.value.toLowerCase());
    });
    return scored.take(limit).map((e) => e.value).toList();
  }

  /// Fast full-text autocomplete suggestions ranked by relevance (<2ms).
  List<IndexedInventoryItem> getSuggestions(String rawQuery, {int limit = 8}) {
    final query = rawQuery.trim().toLowerCase();
    if (query.isEmpty || _entries.isEmpty) return const [];

    // Fast path for very short queries like "s" or "s-" so low-end phones stay 60fps
    // instead of scoring thousands of single-letter posting-list matches.
    final compactQuery = query.replaceAll(_nonAlnum, '');
    if (compactQuery.length <= 1) {
      final result = <IndexedInventoryItem>[];
      final secondary = <IndexedInventoryItem>[];
      final seenKeys = <String>{};
      for (final entry in _entries) {
        final dedupeKey = entry.key.isNotEmpty
            ? entry.key
            : '${entry.nameLower}|${entry.skuLower}';
        if (entry.modelLower.startsWith(query) ||
            entry.skuLower.startsWith(query) ||
            entry.nameLower.startsWith(query)) {
          if (seenKeys.add(dedupeKey)) {
            result.add(entry);
            if (result.length >= limit) return result;
          }
        } else if (secondary.length < limit &&
            (entry.modelLower.contains(query) ||
                entry.skuLower.contains(query) ||
                entry.nameLower.startsWith(compactQuery))) {
          if (seenKeys.add(dedupeKey)) {
            secondary.add(entry);
          }
        }
      }
      result.addAll(secondary.take(limit - result.length));
      return result;
    }

    final ranked = _executeRankedSearch(query, allowPartialFallback: false);
    if (ranked.entries.isEmpty) return const [];

    final result = <IndexedInventoryItem>[];
    final seenKeys = <String>{};
    for (final entry in ranked.entries) {
      final dedupeKey = entry.key.isNotEmpty
          ? entry.key
          : '${entry.nameLower}|${entry.skuLower}';
      if (seenKeys.add(dedupeKey)) {
        result.add(entry);
        if (result.length >= limit) break;
      }
    }
    return result;
  }

  /// Full-Text Search with inverted index, stemming, weighted relevance ranking,
  /// multi-word per-token fuzzy typo correction, and partial-match fallback.
  ItemSearchResult search(
    String rawQuery, {
    bool allowTypoCorrection = true,
    bool allowPartialFallback = true,
    String? prioritizeKey,
    int? maxResults,
  }) {
    final query = rawQuery.trim().toLowerCase();
    if (query.isEmpty || _entries.isEmpty) {
      return const ItemSearchResult(items: []);
    }

    // 1. Primary Full-Text AND search (exact + stem + prefix + compact)
    var ranked = _executeRankedSearch(query, allowPartialFallback: false);
    String? typoSuggestion;
    bool isTypoCorrected = false;
    bool isPartialMatch = false;

    // 2. Per-word Fuzzy Typo Correction (works for BOTH single-word & multi-word queries!)
    if (ranked.entries.isEmpty && allowTypoCorrection && query.length >= 3) {
      final corrected = _findMultiWordTypoCorrection(query);
      if (corrected != null && corrected != query) {
        final typoRanked =
            _executeRankedSearch(corrected, allowPartialFallback: false);
        if (typoRanked.entries.isNotEmpty) {
          ranked = typoRanked;
          typoSuggestion = corrected;
          isTypoCorrected = true;
        }
      }
    }

    // 3. Partial-Match Fallback (OR-mode ranked by matched word count) for multi-word queries
    if (ranked.entries.isEmpty && allowPartialFallback) {
      final effectiveQuery = typoSuggestion ?? query;
      final partialRanked = _executeRankedSearch(
        effectiveQuery,
        allowPartialFallback: true,
      );
      if (partialRanked.entries.isNotEmpty) {
        ranked = partialRanked;
        isPartialMatch = true;
      }
    }

    final matches = List<IndexedInventoryItem>.from(ranked.entries);

    if (prioritizeKey != null &&
        prioritizeKey.isNotEmpty &&
        matches.length > 1) {
      final idx = matches.indexWhere((e) => e.key == prioritizeKey);
      if (idx > 0) {
        final chosen = matches.removeAt(idx);
        matches.insert(0, chosen);
      }
    }

    final items = (maxResults != null && matches.length > maxResults)
        ? matches.take(maxResults).map((e) => e.item).toList()
        : matches.map((e) => e.item).toList();

    return ItemSearchResult(
      items: items,
      typoSuggestion: typoSuggestion,
      isTypoCorrected: isTypoCorrected,
      isPartialMatch: isPartialMatch,
      matchedTokens: ranked.matchedTokens,
    );
  }

  /// Finds all document indices matching a single query token via the inverted
  /// index (exact token, stemmed token, or prefix token in the 2-char bucket).
  Set<int> _lookupTokenCandidates(String token) {
    final result = <int>{};
    final stem = stemToken(token);

    final exact = _invertedIndex[token];
    if (exact != null) result.addAll(exact);

    if (stem != token) {
      final stemmedPosting = _invertedIndex[stem];
      if (stemmedPosting != null) result.addAll(stemmedPosting);
    }

    // Prefix expansion using 2-char prefix bucket (fast O(bucket))
    if (token.length >= 2) {
      final bucket = _prefixBuckets[token.substring(0, 2)];
      if (bucket != null) {
        for (final vocabTok in bucket) {
          if (vocabTok.startsWith(token) ||
              (stem.length >= 3 && vocabTok.startsWith(stem))) {
            final posting = _invertedIndex[vocabTok];
            if (posting != null) result.addAll(posting);
          }
        }
      }
    } else if (token.length == 1) {
      final single = _prefixBuckets[token];
      if (single != null) {
        for (final vocabTok in single) {
          final posting = _invertedIndex[vocabTok];
          if (posting != null) result.addAll(posting);
        }
      }
    }

    return result;
  }

  _RankedSearchOutput _executeRankedSearch(
    String query, {
    required bool allowPartialFallback,
  }) {
    final compactQuery = query.replaceAll(_nonAlnum, '');
    final rawWords = query
        .split(_nonAlnumSplit)
        .where((w) => w.isNotEmpty)
        .toList();

    if (compactQuery.isEmpty && rawWords.isEmpty) {
      return const _RankedSearchOutput(entries: [], matchedTokens: []);
    }

    // 1. Gather per-token candidate posting lists from inverted index
    final perTokenCandidates = <Set<int>>[];
    for (final w in rawWords) {
      perTokenCandidates.add(_lookupTokenCandidates(w));
    }

    Set<int> candidateIndices = <int>{};

    if (!allowPartialFallback) {
      // AND-intersection across all query tokens (smallest posting list first for speed)
      if (perTokenCandidates.isNotEmpty &&
          perTokenCandidates.every((s) => s.isNotEmpty)) {
        final ordered = List<Set<int>>.from(perTokenCandidates)
          ..sort((a, b) => a.length.compareTo(b.length));
        candidateIndices = Set<int>.from(ordered.first);
        for (int i = 1; i < ordered.length && candidateIndices.isNotEmpty; i++) {
          candidateIndices = candidateIndices.intersection(ordered[i]);
        }
      }

      // Also include separator-stripped / substring matches for SKU/Model codes
      // (e.g. searching "5250bt" or "avhz5250" mid-code)
      if (compactQuery.length >= 2) {
        final compactPosting = _invertedIndex[compactQuery];
        if (compactPosting != null) {
          candidateIndices.addAll(compactPosting);
        }
        // If inverted index had few/no hits, allow substring fallback across compact SKU/Model/Name
        if (candidateIndices.length < 15) {
          for (int i = 0; i < _entries.length; i++) {
            final e = _entries[i];
            if (e.compactSku.contains(compactQuery) ||
                e.compactModel.contains(compactQuery) ||
                e.compactName.contains(compactQuery) ||
                (rawWords.length == 1 && e.rawLower.contains(query))) {
              candidateIndices.add(i);
            }
          }
        }
      }
    } else {
      // Partial-match fallback (OR union for multi-word queries)
      if (rawWords.length < 2) {
        return const _RankedSearchOutput(entries: [], matchedTokens: []);
      }
      for (final s in perTokenCandidates) {
        candidateIndices.addAll(s);
      }
    }

    if (candidateIndices.isEmpty) {
      return const _RankedSearchOutput(entries: [], matchedTokens: []);
    }

    // Minimum matched tokens required in partial-match mode (at least half of query words, min 1)
    final minPartialTokens =
        allowPartialFallback ? math.max(1, (rawWords.length + 1) ~/ 2) : rawWords.length;

    final scored = <MapEntry<double, IndexedInventoryItem>>[];
    for (final idx in candidateIndices) {
      final entry = _entries[idx];
      final score = _scoreFullTextEntry(
        entry,
        query: query,
        compactQuery: compactQuery,
        words: rawWords,
        allowPartial: allowPartialFallback,
        minPartialTokens: minPartialTokens,
      );
      if (score > 0) {
        scored.add(MapEntry(score, entry));
      }
    }

    if (scored.isEmpty) {
      return const _RankedSearchOutput(entries: [], matchedTokens: []);
    }

    scored.sort((a, b) {
      final cmp = b.key.compareTo(a.key);
      if (cmp != 0) return cmp;
      return a.value.nameLower.compareTo(b.value.nameLower);
    });

    return _RankedSearchOutput(
      entries: scored.map((e) => e.value).toList(),
      matchedTokens: rawWords,
    );
  }

  /// Weighted BM25-inspired full-text scorer with exact phrase, field priority,
  /// IDF rarity weighting, stemming, and word-order proximity bonus.
  double _scoreFullTextEntry(
    IndexedInventoryItem entry, {
    required String query,
    required String compactQuery,
    required List<String> words,
    required bool allowPartial,
    required int minPartialTokens,
  }) {
    if (entry.rawLower.isEmpty) return 0;

    double score = 0;

    // 1. Exact full-field matches (highest priority)
    if (entry.numericSkuLower == query ||
        entry.skuLower == query ||
        entry.allSkusLower.contains(query) ||
        entry.modelLower == query ||
        entry.nameLower == query) {
      score += 1200;
    } else if (entry.categoryLower == query ||
        entry.subCategoryLower == query) {
      score += 950;
    }

    // 2. Prefix & exact phrase matches
    if (entry.nameLower.startsWith(query)) {
      score += 650;
    } else if (entry.numericSkuLower.startsWith(query) ||
        entry.skuLower.startsWith(query) ||
        entry.allSkusLower.any((s) => s.startsWith(query)) ||
        entry.modelLower.startsWith(query)) {
      score += 620;
    } else if (entry.nameLower.contains(' $query')) {
      score += 480;
    } else if (entry.nameLower.contains(query)) {
      score += 420;
    } else if (entry.numericSkuLower.contains(query) ||
        entry.skuLower.contains(query) ||
        entry.allSkusLower.any((s) => s.contains(query)) ||
        entry.modelLower.contains(query)) {
      score += 400;
    } else if (entry.categoryLower.contains(query) ||
        entry.subCategoryLower.contains(query)) {
      score += 320;
    } else if (entry.descriptionLower.contains(query)) {
      score += 220;
    } else if (entry.rawLower.contains(query)) {
      score += 180;
    }

    // 3. Separator-stripped compact matches (e.g. "avhz5250bt" <-> "AVH-Z5250BT")
    if (compactQuery.length >= 2) {
      if (entry.compactSku == compactQuery ||
          entry.compactModel == compactQuery) {
        score += 900;
      } else if (entry.compactSku.contains(compactQuery) ||
          entry.compactModel.contains(compactQuery)) {
        score += 380;
      } else if (entry.compactName.contains(compactQuery)) {
        score += 340;
      } else if (entry.compactCategory.contains(compactQuery) ||
          entry.compactSubCategory.contains(compactQuery)) {
        score += 260;
      } else if (entry.compactAll.contains(compactQuery)) {
        score += 160;
      }
    }

    // 4. Per-token weighted IDF full-text scoring across all fields
    int matchedTokenCount = 0;
    double tokenScoreSum = 0;

    for (final w in words) {
      final stem = stemToken(w);
      final idf = _idf[w] ?? _idf[stem] ?? 1.5;

      double bestTokenWeight = 0;

      // Exact / stemmed token match per field (weighted by importance)
      if (entry.idTokens.contains(w) || entry.idTokens.contains(stem)) {
        bestTokenWeight = math.max(bestTokenWeight, 5.0);
      }
      if (entry.nameTokens.contains(w) || entry.nameTokens.contains(stem)) {
        bestTokenWeight = math.max(bestTokenWeight, 4.2);
      }
      if (entry.categoryTokens.contains(w) ||
          entry.categoryTokens.contains(stem)) {
        bestTokenWeight = math.max(bestTokenWeight, 2.8);
      }
      if (entry.metaTokens.contains(w) || entry.metaTokens.contains(stem)) {
        bestTokenWeight = math.max(bestTokenWeight, 2.0);
      }
      if (entry.descTokens.contains(w) || entry.descTokens.contains(stem)) {
        bestTokenWeight = math.max(bestTokenWeight, 1.4);
      }

      // Prefix token match fallback if not exact
      if (bestTokenWeight == 0 && w.length >= 2) {
        if (_anyStartsWith(entry.idTokens, w, stem)) {
          bestTokenWeight = 4.0;
        } else if (_anyStartsWith(entry.nameTokens, w, stem)) {
          bestTokenWeight = 3.4;
        } else if (_anyStartsWith(entry.categoryTokens, w, stem)) {
          bestTokenWeight = 2.2;
        } else if (_anyStartsWith(entry.metaTokens, w, stem)) {
          bestTokenWeight = 1.6;
        } else if (_anyStartsWith(entry.descTokens, w, stem)) {
          bestTokenWeight = 1.1;
        } else if (entry.compactAll.contains(w) || entry.cleanText.contains(w)) {
          bestTokenWeight = 0.9;
        }
      }

      if (bestTokenWeight > 0) {
        matchedTokenCount++;
        tokenScoreSum += bestTokenWeight * idf * 25.0;
      }
    }

    // Enforce AND semantics in strict mode (unless compact code matched directly)
    if (!allowPartial) {
      final hasCompactHit = compactQuery.length >= 2 &&
          (entry.compactSku.contains(compactQuery) ||
              entry.compactModel.contains(compactQuery) ||
              entry.compactName.contains(compactQuery) ||
              entry.compactAll.contains(compactQuery));
      if (matchedTokenCount < words.length && !hasCompactHit) {
        return 0;
      }
    } else {
      if (matchedTokenCount < minPartialTokens) {
        return 0;
      }
      // Reward higher coverage ratio strongly in partial-match mode
      tokenScoreSum += (matchedTokenCount / words.length) * 200.0;
    }

    score += tokenScoreSum;

    // 5. Word-order proximity bonus in item name for multi-word queries
    if (words.length >= 2 && entry.nameTokenOrder.length >= 2) {
      int lastPos = -1;
      int orderedMatches = 0;
      for (final w in words) {
        final stem = stemToken(w);
        final pos = entry.nameTokenOrder.indexWhere(
          (nt) =>
              nt == w ||
              stemToken(nt) == stem ||
              (w.length >= 2 && nt.startsWith(w)),
          lastPos + 1,
        );
        if (pos != -1) {
          orderedMatches++;
          lastPos = pos;
        }
      }
      if (orderedMatches == words.length) {
        score += 120;
      } else if (orderedMatches >= 2) {
        score += orderedMatches * 30.0;
      }
    }

    return score;
  }

  static bool _anyStartsWith(Set<String> tokens, String w, String stem) {
    final checkStem = stem != w && stem.length >= 3;
    for (final t in tokens) {
      if (t.startsWith(w) || (checkStem && t.startsWith(stem))) {
        return true;
      }
    }
    return false;
  }

  /// Multi-word per-token fuzzy typo correction using Damerau-Levenshtein
  /// distance (handles swapped adjacent letters like "capactior" -> "capacitor"
  /// as well as substitutions/insertions/deletions across multi-word queries).
  String? _findMultiWordTypoCorrection(String query) {
    final words = query
        .split(_nonAlnumSplit)
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return null;

    bool anyCorrected = false;
    final correctedWords = <String>[];

    for (final w in words) {
      // Keep words that already have matches in the inverted index
      if (_lookupTokenCandidates(w).isNotEmpty) {
        correctedWords.add(w);
        continue;
      }

      final fixed = _findSingleTokenCorrection(w);
      if (fixed != null && fixed != w) {
        correctedWords.add(fixed);
        anyCorrected = true;
      } else {
        correctedWords.add(w);
      }
    }

    if (!anyCorrected) return null;
    return correctedWords.join(' ');
  }

  String? _findSingleTokenCorrection(String token) {
    if (token.length < 3) return null;

    // 1. Direct visual/keyboard substitutions (l <-> i, 0 <-> o)
    final substitutions = <String>[];
    if (token.contains('l')) substitutions.add(token.replaceAll('l', 'i'));
    if (token.contains('i')) substitutions.add(token.replaceAll('i', 'l'));
    if (token.contains('0')) substitutions.add(token.replaceAll('0', 'o'));
    if (token.contains('o')) substitutions.add(token.replaceAll('o', '0'));

    for (final sub in substitutions) {
      if (_lookupTokenCandidates(sub).isNotEmpty) return sub;
    }

    // 2. Damerau-Levenshtein fuzzy lookup against indexed vocabulary
    // Allow distance 1 for length 3..6, distance 2 for length >= 7
    final maxDist = token.length >= 7 ? 2 : 1;
    final firstChar = token.codeUnitAt(0);
    final secondChar = token.codeUnitAt(1);

    String? bestWord;
    int bestDist = maxDist + 1;
    int bestFreq = -1;

    for (final vocabWord in _vocabulary) {
      if (vocabWord.length < 3) continue;
      if ((vocabWord.length - token.length).abs() > maxDist) continue;
      // Fast filter: at least first or second char matches (or swapped first two chars)
      final v0 = vocabWord.codeUnitAt(0);
      final v1 = vocabWord.codeUnitAt(1);
      if (v0 != firstChar && v0 != secondChar && v1 != firstChar) continue;

      final dist = _damerauLevenshtein(token, vocabWord, maxDist);
      if (dist <= maxDist) {
        final freq = _invertedIndex[vocabWord]?.length ?? 0;
        if (dist < bestDist || (dist == bestDist && freq > bestFreq)) {
          bestDist = dist;
          bestFreq = freq;
          bestWord = vocabWord;
        }
      }
    }

    return bestWord;
  }

  /// Optimal String Alignment (Damerau-Levenshtein) distance with early-exit bound.
  int _damerauLevenshtein(String a, String b, int maxDist) {
    final lenA = a.length;
    final lenB = b.length;
    if ((lenA - lenB).abs() > maxDist) return maxDist + 1;
    if (a == b) return 0;

    final d = List.generate(lenA + 1, (_) => List<int>.filled(lenB + 1, 0));
    for (int i = 0; i <= lenA; i++) {
      d[i][0] = i;
    }
    for (int j = 0; j <= lenB; j++) {
      d[0][j] = j;
    }

    for (int i = 1; i <= lenA; i++) {
      int rowMin = maxDist + 1;
      for (int j = 1; j <= lenB; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        int val = math.min(
          math.min(d[i - 1][j] + 1, d[i][j - 1] + 1),
          d[i - 1][j - 1] + cost,
        );
        if (i > 1 &&
            j > 1 &&
            a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
            a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
          val = math.min(val, d[i - 2][j - 2] + 1);
        }
        d[i][j] = val;
        if (val < rowMin) rowMin = val;
      }
      if (rowMin > maxDist) return maxDist + 1;
    }
    return d[lenA][lenB];
  }
}

class _RankedSearchOutput {
  final List<IndexedInventoryItem> entries;
  final List<String> matchedTokens;

  const _RankedSearchOutput({
    required this.entries,
    required this.matchedTokens,
  });
}

/// Reusable Google-style lightweight text autocomplete suggestions list.
/// Shows matching Category rows + Item rows (with multi-word full-text highlighting)
/// and renders zero images so typing stays 60fps smooth on mobile.
class GoogleStyleSuggestionsList extends StatelessWidget {
  final String query;
  final List<IndexedInventoryItem> suggestions;
  final List<String> categorySuggestions;
  final bool showStockQty;
  final ValueChanged<IndexedInventoryItem> onSuggestionTap;
  final ValueChanged<IndexedInventoryItem> onFillQueryTap;
  final ValueChanged<String>? onCategoryTap;
  final VoidCallback onSubmitQuery;

  const GoogleStyleSuggestionsList({
    super.key,
    required this.query,
    required this.suggestions,
    this.categorySuggestions = const [],
    this.showStockQty = false,
    required this.onSuggestionTap,
    required this.onFillQueryTap,
    this.onCategoryTap,
    required this.onSubmitQuery,
  });

  @override
  Widget build(BuildContext context) {
    final trimmed = query.trim();
    final catCount = categorySuggestions.length;
    final totalCount = catCount + suggestions.length + 1;

    return Container(
      color: Colors.white,
      child: ListView.separated(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: totalCount,
        separatorBuilder: (_, __) => Divider(
          height: 1,
          indent: 52,
          color: Colors.grey.shade200,
        ),
        itemBuilder: (context, index) {
          // 1. Category suggestion rows (if query matches a category)
          if (index < catCount) {
            final cat = categorySuggestions[index];
            return InkWell(
              onTap: () {
                if (onCategoryTap != null) {
                  onCategoryTap!(cat);
                } else {
                  onSubmitQuery();
                }
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                child: Row(
                  children: [
                    Icon(
                      Icons.category_outlined,
                      size: 20,
                      color: Colors.deepPurple.shade500,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: RichText(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        text: TextSpan(
                          style: TextStyle(
                            fontSize: 14.5,
                            color: Colors.grey.shade800,
                          ),
                          children: ItemSearchHighlighter.buildHighlightedSpans(
                            cat,
                            trimmed,
                          ),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.deepPurple.shade50,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'Category',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.deepPurple.shade700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          final itemIndex = index - catCount;

          // 2. Footer action row: Search for the exact typed query
          if (itemIndex == suggestions.length) {
            return InkWell(
              onTap: onSubmitQuery,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Colors.blue.shade50,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.search_rounded,
                        size: 16,
                        color: Colors.blue.shade700,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: RichText(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        text: TextSpan(
                          style: TextStyle(
                            fontSize: 14,
                            color: Colors.blue.shade800,
                          ),
                          children: [
                            const TextSpan(text: 'Full-text search for '),
                            TextSpan(
                              text: '"$trimmed"',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: Colors.blue.shade700,
                    ),
                  ],
                ),
              ),
            );
          }

          // 3. Matching Item suggestion row
          final entry = suggestions[itemIndex];
          final displaySku =
              entry.numericSku.isNotEmpty ? entry.numericSku : entry.sku;
          final subtitleParts = <String>[
            if (displaySku.isNotEmpty) 'SKU: $displaySku',
            if (entry.model.isNotEmpty) 'Model: ${entry.model}',
            if (entry.category.isNotEmpty) entry.category,
            if (entry.location.isNotEmpty) 'Loc: ${entry.location}',
            if (showStockQty)
              'Stock: ${entry.qty}'
            else if (entry.price.isNotEmpty)
              'Rs.${entry.price}',
          ];
          final subtitleText = subtitleParts.join(' • ');

          return InkWell(
            onTap: () => onSuggestionTap(entry),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: Colors.grey.shade500,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RichText(
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          text: TextSpan(
                            style: TextStyle(
                              fontSize: 14.5,
                              color: Colors.grey.shade800,
                              fontWeight: FontWeight.w400,
                            ),
                            children:
                                ItemSearchHighlighter.buildHighlightedSpans(
                              entry.displayTitle,
                              trimmed,
                            ),
                          ),
                        ),
                        if (subtitleText.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          RichText(
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            text: TextSpan(
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade600,
                              ),
                              children:
                                  ItemSearchHighlighter.buildHighlightedSpans(
                                subtitleText,
                                trimmed,
                                highlightColor: Colors.blue.shade900,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.north_west_rounded,
                      size: 18,
                      color: Colors.grey.shade500,
                    ),
                    tooltip: 'Insert into search',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => onFillQueryTap(entry),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
