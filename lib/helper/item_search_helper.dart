import 'package:flutter/material.dart';

/// Pre-normalized, lightweight representation of an inventory item so
/// autocomplete suggestions and full searches across Item Name, Category,
/// Sub-Category, Model Number, SKU, and other fields run in <2ms.
class IndexedInventoryItem {
  final Map<String, dynamic> item;
  final String key;
  final String name;
  final String sku;
  final String model;
  final String category;
  final String subCategory;
  final String price;
  final int qty;

  final String nameLower;
  final String skuLower;
  final String modelLower;
  final String categoryLower;
  final String subCategoryLower;
  final String rawLower;
  final String cleanText;
  final String compactAll;
  final String compactName;
  final String compactSku;
  final String compactModel;
  final String compactCategory;
  final String compactSubCategory;

  const IndexedInventoryItem({
    required this.item,
    required this.key,
    required this.name,
    required this.sku,
    required this.model,
    required this.category,
    required this.subCategory,
    required this.price,
    required this.qty,
    required this.nameLower,
    required this.skuLower,
    required this.modelLower,
    required this.categoryLower,
    required this.subCategoryLower,
    required this.rawLower,
    required this.cleanText,
    required this.compactAll,
    required this.compactName,
    required this.compactSku,
    required this.compactModel,
    required this.compactCategory,
    required this.compactSubCategory,
  });

  String get displayTitle =>
      name.isNotEmpty ? name : (sku.isNotEmpty ? sku : 'Unnamed Item');
}

class ItemSearchResult {
  final List<Map<String, dynamic>> items;
  final String? typoSuggestion;
  final bool isTypoCorrected;

  const ItemSearchResult({
    required this.items,
    this.typoSuggestion,
    this.isTypoCorrected = false,
  });
}

class ItemSearchIndex {
  static final RegExp _nonAlnum = RegExp(r'[^a-z0-9]');
  static final RegExp _multiSpace = RegExp(r'\s+');
  static final RegExp _nonAlnumSplit = RegExp(r'[^a-z0-9]+');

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
  };

  List<IndexedInventoryItem> _entries = const [];
  List<String> _distinctCategories = const [];

  int get length => _entries.length;
  bool get isEmpty => _entries.isEmpty;

  /// Builds the normalized in-memory index whenever the item list updates.
  void rebuild(List<Map<String, dynamic>> items) {
    final built = <IndexedInventoryItem>[];
    final categoryMap = <String, String>{};

    for (final data in items) {
      final key = (data['_key'] ?? data['timestamp'] ?? '').toString().trim();
      final name = (data['item_name'] ?? data['itemName'] ?? data['name'] ?? '')
          .toString()
          .trim();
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
      final category = (data['category'] ??
              data['item_category'] ??
              data['itemCategory'] ??
              data['cat'] ??
              '')
          .toString()
          .trim();
      final subCategory =
          (data['sub_category'] ?? data['subCategory'] ?? '').toString().trim();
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

      final fields = <String>[
        if (name.isNotEmpty) name,
        if (category.isNotEmpty) category,
        if (subCategory.isNotEmpty) subCategory,
        if (model.isNotEmpty) model,
        if (sku.isNotEmpty) sku,
      ];

      data.forEach((k, value) {
        if (_nonSearchableKeys.contains(k) || value == null) return;
        final str = value.toString().trim();
        if (str.isEmpty || str.length > 300) return;
        if (str.startsWith('rtdb://') || str.startsWith('firestore://')) return;
        fields.add(str);
      });

      final rawLower = fields.join(' ').toLowerCase();
      final cleanText = rawLower.replaceAll(_nonAlnum, ' ');
      final compactAll = rawLower.replaceAll(_nonAlnum, '');

      final nameLower = name.toLowerCase();
      final skuLower = sku.toLowerCase();
      final modelLower = model.toLowerCase();
      final categoryLower = category.toLowerCase();
      final subCategoryLower = subCategory.toLowerCase();

      built.add(
        IndexedInventoryItem(
          item: data,
          key: key,
          name: name,
          sku: sku,
          model: model,
          category: category,
          subCategory: subCategory,
          price: price,
          qty: qty,
          nameLower: nameLower,
          skuLower: skuLower,
          modelLower: modelLower,
          categoryLower: categoryLower,
          subCategoryLower: subCategoryLower,
          rawLower: rawLower,
          cleanText: cleanText,
          compactAll: compactAll,
          compactName: nameLower.replaceAll(_nonAlnum, ''),
          compactSku: skuLower.replaceAll(_nonAlnum, ''),
          compactModel: modelLower.replaceAll(_nonAlnum, ''),
          compactCategory: categoryLower.replaceAll(_nonAlnum, ''),
          compactSubCategory: subCategoryLower.replaceAll(_nonAlnum, ''),
        ),
      );
    }

    _entries = built;
    _distinctCategories = categoryMap.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Returns top matching distinct Category / Sub-Category names for Google-style
  /// category autocomplete rows.
  List<String> getCategorySuggestions(String rawQuery, {int limit = 2}) {
    final query = rawQuery.trim().toLowerCase();
    if (query.isEmpty || _distinctCategories.isEmpty) return const [];
    final compactQuery = query.replaceAll(_nonAlnum, '');

    final scored = <MapEntry<int, String>>[];
    for (final cat in _distinctCategories) {
      final lower = cat.toLowerCase();
      int score = 0;
      if (lower == query) {
        score = 100;
      } else if (lower.startsWith(query)) {
        score = 80;
      } else if (lower.contains(' $query')) {
        score = 60;
      } else if (lower.contains(query)) {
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

  /// Fast Google-style autocomplete suggestions across Item Name, Category,
  /// Sub-Category, Model Number, and SKU (text-only, ranked by relevance).
  List<IndexedInventoryItem> getSuggestions(String rawQuery, {int limit = 8}) {
    final query = rawQuery.trim().toLowerCase();
    if (query.isEmpty || _entries.isEmpty) return const [];

    final compactQuery = query.replaceAll(_nonAlnum, '');
    final words = query
        .replaceAll(_nonAlnum, ' ')
        .split(_multiSpace)
        .where((w) => w.isNotEmpty)
        .toList();

    if (compactQuery.isEmpty && words.isEmpty) return const [];

    final scored = <MapEntry<int, IndexedInventoryItem>>[];

    for (final entry in _entries) {
      final score = _scoreEntry(entry, query, compactQuery, words);
      if (score > 0) {
        scored.add(MapEntry(score, entry));
      }
    }

    if (scored.isEmpty) return const [];

    scored.sort((a, b) {
      final cmp = b.key.compareTo(a.key);
      if (cmp != 0) return cmp;
      return a.value.nameLower.compareTo(b.value.nameLower);
    });

    final result = <IndexedInventoryItem>[];
    final seenKeys = <String>{};
    for (final s in scored) {
      final dedupeKey = s.value.key.isNotEmpty
          ? s.value.key
          : '${s.value.nameLower}|${s.value.skuLower}';
      if (seenKeys.add(dedupeKey)) {
        result.add(s.value);
        if (result.length >= limit) break;
      }
    }
    return result;
  }

  /// Full search executed ONLY when the user submits (Enter / Search / Suggestion tap).
  /// Searches across Item Name, Category, Sub-Category, Model Number, SKU, and all
  /// other text fields, with automatic typo correction fallback.
  ItemSearchResult search(
    String rawQuery, {
    bool allowTypoCorrection = true,
    String? prioritizeKey,
    int? maxResults,
  }) {
    final query = rawQuery.trim().toLowerCase();
    if (query.isEmpty) {
      return const ItemSearchResult(items: []);
    }

    var matches = _matchEntries(query);
    String? typoSuggestion;
    bool isTypoCorrected = false;

    if (matches.isEmpty && allowTypoCorrection && query.length >= 3) {
      final corrected = _findTypoCorrection(query);
      if (corrected != null) {
        final typoMatches = _matchEntries(corrected);
        if (typoMatches.isNotEmpty) {
          matches = typoMatches;
          typoSuggestion = corrected;
          isTypoCorrected = true;
        }
      }
    }

    if (prioritizeKey != null && prioritizeKey.isNotEmpty && matches.length > 1) {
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
    );
  }

  List<IndexedInventoryItem> _matchEntries(String query) {
    final compactQuery = query.replaceAll(_nonAlnum, '');
    final words = query
        .replaceAll(_nonAlnum, ' ')
        .split(_multiSpace)
        .where((w) => w.isNotEmpty)
        .toList();

    if (compactQuery.isEmpty && words.isEmpty) return const [];

    final scored = <MapEntry<int, IndexedInventoryItem>>[];
    for (final entry in _entries) {
      final score = _scoreEntry(entry, query, compactQuery, words);
      if (score > 0) {
        scored.add(MapEntry(score, entry));
      }
    }

    scored.sort((a, b) => b.key.compareTo(a.key));
    return scored.map((e) => e.value).toList();
  }

  int _scoreEntry(
    IndexedInventoryItem entry,
    String query,
    String compactQuery,
    List<String> words,
  ) {
    if (entry.rawLower.isEmpty) return 0;

    // 1. Exact matches across Name, SKU, Model Number, Category, Sub-Category
    if (entry.skuLower == query ||
        entry.modelLower == query ||
        entry.nameLower == query) {
      return 1000;
    }
    if (entry.categoryLower == query || entry.subCategoryLower == query) {
      return 920;
    }

    // 2. Prefix matches across Name, SKU, Model Number, Category, Sub-Category
    if (entry.nameLower.startsWith(query)) return 860;
    if (entry.skuLower.startsWith(query) || entry.modelLower.startsWith(query)) {
      return 840;
    }
    if (entry.categoryLower.startsWith(query) ||
        entry.subCategoryLower.startsWith(query)) {
      return 780;
    }

    // 3. Word-start matches
    if (entry.nameLower.contains(' $query')) return 720;
    if (entry.categoryLower.contains(' $query') ||
        entry.subCategoryLower.contains(' $query')) {
      return 680;
    }

    // 4. Direct substring matches across Name, SKU, Model Number, Category
    if (entry.nameLower.contains(query)) return 640;
    if (entry.skuLower.contains(query) || entry.modelLower.contains(query)) {
      return 620;
    }
    if (entry.categoryLower.contains(query) ||
        entry.subCategoryLower.contains(query)) {
      return 580;
    }

    // 5. Separator-stripped matches (e.g. "AVH-Z5250BT" <-> "avhz5250bt", "VH-102" <-> "vh102")
    if (compactQuery.isNotEmpty) {
      if (entry.compactSku.contains(compactQuery) ||
          entry.compactModel.contains(compactQuery)) {
        return 540;
      }
      if (entry.compactName.contains(compactQuery)) {
        return 520;
      }
      if (entry.compactCategory.contains(compactQuery) ||
          entry.compactSubCategory.contains(compactQuery)) {
        return 500;
      }
    }

    // 6. Direct substring anywhere in other fields (options, price, location, etc.)
    if (entry.rawLower.contains(query)) return 400;

    if (compactQuery.isNotEmpty && entry.compactAll.contains(compactQuery)) {
      return 350;
    }

    // 7. Multi-word token match (e.g. "pioneer speaker", "battery 12v")
    if (words.isNotEmpty &&
        words.every(
          (w) => entry.cleanText.contains(w) || entry.compactAll.contains(w),
        )) {
      return 300;
    }

    return 0;
  }

  bool _hasAnyMatch(String query) {
    final compactQuery = query.replaceAll(_nonAlnum, '');
    final words = query
        .replaceAll(_nonAlnum, ' ')
        .split(_multiSpace)
        .where((w) => w.isNotEmpty)
        .toList();
    if (compactQuery.isEmpty && words.isEmpty) return false;
    for (final entry in _entries) {
      if (_scoreEntry(entry, query, compactQuery, words) > 0) {
        return true;
      }
    }
    return false;
  }

  String? _findTypoCorrection(String q) {
    if (q.length < 3) return null;

    // 1. Direct visual/keyboard substitution (l <-> i, 0 <-> o)
    final substitutions = <String>[];
    if (q.contains('l')) substitutions.add(q.replaceAll('l', 'i'));
    if (q.contains('i')) substitutions.add(q.replaceAll('i', 'l'));
    if (q.contains('0')) substitutions.add(q.replaceAll('0', 'o'));
    if (q.contains('o')) substitutions.add(q.replaceAll('o', '0'));

    for (final sub in substitutions) {
      if (_hasAnyMatch(sub)) return sub;
    }

    // 2. Levenshtein edit distance <= 1 from Item Name, Category, Sub-Category, Model, SKU
    final candidateWords = <String>{};
    for (final entry in _entries) {
      final combined =
          '${entry.nameLower} ${entry.categoryLower} ${entry.subCategoryLower} ${entry.modelLower} ${entry.skuLower}';
      for (final w in combined.split(_nonAlnumSplit)) {
        if (w.length >= 3 && (w.length - q.length).abs() <= 1) {
          candidateWords.add(w);
        }
      }
    }

    String? bestCandidate;
    int minDistance = 999;
    for (final cw in candidateWords) {
      final dist = _levenshteinDistance(q, cw);
      if (dist <= 1 && dist < minDistance) {
        if (_hasAnyMatch(cw)) {
          minDistance = dist;
          bestCandidate = cw;
        }
      }
    }

    return bestCandidate;
  }

  int _levenshteinDistance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    final prev = List<int>.generate(b.length + 1, (i) => i);
    final curr = List<int>.filled(b.length + 1, 0);

    for (int i = 0; i < a.length; i++) {
      curr[0] = i + 1;
      for (int j = 0; j < b.length; j++) {
        final cost = (a.codeUnitAt(i) == b.codeUnitAt(j)) ? 0 : 1;
        final v1 = curr[j] + 1;
        final v2 = prev[j + 1] + 1;
        final v3 = prev[j] + cost;
        curr[j + 1] = v1 < v2 ? (v1 < v3 ? v1 : v3) : (v2 < v3 ? v2 : v3);
      }
      for (int j = 0; j <= b.length; j++) {
        prev[j] = curr[j];
      }
    }
    return curr[b.length];
  }
}

/// Reusable Google-style lightweight text autocomplete suggestions list.
/// Shows matching Category rows + Item rows (with Name, SKU, Model, Category)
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

  List<TextSpan> _buildHighlightedSpans(
    String text,
    String query, {
    Color highlightColor = Colors.black,
  }) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      return [TextSpan(text: text)];
    }
    final lower = text.toLowerCase();
    final idx = lower.indexOf(q);
    if (idx == -1) {
      return [TextSpan(text: text)];
    }
    return [
      if (idx > 0) TextSpan(text: text.substring(0, idx)),
      TextSpan(
        text: text.substring(idx, idx + q.length),
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: highlightColor,
        ),
      ),
      if (idx + q.length < text.length)
        TextSpan(text: text.substring(idx + q.length)),
    ];
  }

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
                          children: _buildHighlightedSpans(cat, trimmed),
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
                            const TextSpan(text: 'Search for '),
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
          final subtitleParts = <String>[
            if (entry.sku.isNotEmpty) 'SKU: ${entry.sku}',
            if (entry.model.isNotEmpty) 'Model: ${entry.model}',
            if (entry.category.isNotEmpty) entry.category,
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
                            children: _buildHighlightedSpans(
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
                              children: _buildHighlightedSpans(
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
