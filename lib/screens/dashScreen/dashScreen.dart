import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:qfix_nitmo_new/helper/ColorsRes.dart';
import 'package:qfix_nitmo_new/helper/Drawer.dart';
import 'package:qfix_nitmo_new/helper/firebase_auth_helper.dart';
import 'package:qfix_nitmo_new/helper/items_storage_helper.dart';
import 'package:qfix_nitmo_new/helper/suggestions_helper.dart';
import 'package:qfix_nitmo_new/helper/firebase_storage_helper.dart';
import 'package:qfix_nitmo_new/screens/addNewItemScreen/addNewItemScreen.dart';
import 'package:qfix_nitmo_new/helper/barcode_printer_helper.dart';
import 'package:qfix_nitmo_new/helper/item_search_helper.dart';
import 'package:qfix_nitmo_new/helper/stock_log_helper.dart';
import 'package:qfix_nitmo_new/helper/stock_reservation_helper.dart';
import 'package:qfix_nitmo_new/helper/admin_approval_helper.dart';
import 'package:qfix_nitmo_new/helper/item_history_sheet.dart';
import 'package:qfix_nitmo_new/screens/stockInOutScreen/stockInOutScreen.dart';
import 'package:flutter/services.dart';
import 'package:localstorage/localstorage.dart';

/// Decodes an RTDB JSON chunk off the main UI thread to prevent ANR on low-end phones.
List<Map<String, dynamic>> _decodeRtdbChunkIsolate(String rawBody) {
  final decoded = jsonDecode(rawBody);
  if (decoded is! Map || decoded.isEmpty) return const [];
  final sortedKeys = decoded.keys.map((e) => e.toString()).toList()..sort();
  final items = <Map<String, dynamic>>[];
  for (final k in sortedKeys) {
    final v = decoded[k];
    if (v is Map) {
      final item = Map<String, dynamic>.from(v);
      item['_key'] = k;
      item['photo_url'] = (item['photo_url'] ?? '').toString();
      items.add(item);
    }
  }
  return items;
}

/// Builds the full-text inverted index off the main UI thread via `compute()`.
ItemSearchIndex _buildSearchIndexIsolate(List<Map<String, dynamic>> items) {
  return ItemSearchIndex.buildFromItems(items);
}

class DashScreen extends StatefulWidget {
  static const String routeName = "/dash";
  const DashScreen({super.key});

  @override
  State<DashScreen> createState() => _DashScreenState();
}

class _DashScreenState extends State<DashScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  StreamSubscription<DatabaseEvent>? _firebaseSubscription;
  StreamSubscription<DatabaseEvent>? _firebaseChangedSubscription;
  StreamSubscription<Map<String, StockReservationSummary>>? _reservationsSub;
  Timer? _reservationExpiryTimer;
  Map<String, StockReservationSummary> _reservationsByItem = const {};
  Timer? _suggestionDebounce;
  Timer? _realtimeFlushTimer;
  final Map<String, Map<String, dynamic>> _pendingRealtimeItems = {};
  int _indexBuildGen = 0;
  ItemSearchIndex _searchIndex = ItemSearchIndex();
  List<Map<String, dynamic>> _items = [];
  List<IndexedInventoryItem> _suggestions = const [];
  List<String> _categorySuggestions = const [];
  List<Map<String, dynamic>> _searchResults = const [];
  String? _typoSuggestion;
  bool _isTypoCorrected = false;
  bool _isPartialMatch = false;
  String _typingQuery = "";
  String _submittedQuery = "";
  bool _showSuggestions = false;
  bool _isSearchFocused = false;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _isSearchingDb = false;
  bool _hasMore = true;
  int _totalDbCount = 0;
  String? _oldestKey;
  String? _firebaseStatusMessage;
  final LocalStorage _localStorage = LocalStorage('qfix');
  String _currentUserName = "";
  int _todayUserItemCount = 0;
  double _priceAddedPercentage = 0.0;

  @override
  void initState() {
    super.initState();
    // Cap in-memory image cache to prevent OOM crashes after continuous hours of use
    PaintingBinding.instance.imageCache.maximumSizeBytes = 40 * 1024 * 1024;
    PaintingBinding.instance.imageCache.maximumSize = 100;

    _searchFocusNode.addListener(() {
      if (!mounted) return;
      final hasFocus = _searchFocusNode.hasFocus;
      setState(() {
        _isSearchFocused = hasFocus;
        if (hasFocus && _typingQuery.trim().isNotEmpty) {
          _showSuggestions = true;
          _suggestions = _searchIndex.getSuggestions(_typingQuery, limit: 8);
          _categorySuggestions =
              _searchIndex.getCategorySuggestions(_typingQuery, limit: 2);
        }
      });
    });

    _scrollController.addListener(() {
      if (_scrollController.hasClients &&
          _scrollController.position.pixels >=
              _scrollController.position.maxScrollExtent - 250) {
        if (!_isLoadingMore && _hasMore && _submittedQuery.isEmpty) {
          _loadMoreItems();
        }
      }
    });

    _loadItems();
    _setupRealtimeListeners();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkOrPromptUserName();
    });
  }

  Future<void> _checkOrPromptUserName() async {
    await _localStorage.ready;
    final saved = (_localStorage.getItem('user_name') ?? _localStorage.getItem('name'))?.toString().trim() ?? '';
    if (saved.isNotEmpty) {
      if (mounted) {
        setState(() {
          _currentUserName = saved;
        });
        _calculateTodayUserCount();
      }
    } else {
      if (mounted) {
        _showUserNameDialog(isMandatory: true);
      }
    }
  }

  Future<void> _showUserNameDialog({bool isMandatory = false}) async {
    final TextEditingController nameCtrl = TextEditingController(text: _currentUserName);
    await showDialog(
      context: context,
      barrierDismissible: !isMandatory,
      builder: (ctx) {
        return PopScope(
          canPop: !isMandatory,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Icons.person_pin_rounded, color: Colors.deepPurple.shade700, size: 28),
                const SizedBox(width: 10),
                const Text("Enter Your Name", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Please enter your name. It will be saved and used to track items added by you today:",
                  style: TextStyle(fontSize: 13, color: Colors.black87, height: 1.3),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: "Your Name",
                    hintText: "e.g. Akesh, Kamal, Nimal",
                    prefixIcon: const Icon(Icons.person_outline),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
            actions: [
              if (!isMandatory)
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text("Cancel"),
                ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.deepPurple.shade700,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                ),
                onPressed: () async {
                  final val = nameCtrl.text.trim();
                  if (val.isEmpty) {
                    Fluttertoast.showToast(msg: "Please enter your name");
                    return;
                  }
                  await _localStorage.ready;
                  await _localStorage.setItem('user_name', val);
                  await _localStorage.setItem('name', val);
                  if (mounted) {
                    setState(() {
                      _currentUserName = val;
                    });
                    _calculateTodayUserCount();
                    Navigator.pop(ctx);
                    Fluttertoast.showToast(
                      msg: "Welcome, $val!",
                      backgroundColor: Colors.deepPurple,
                      textColor: Colors.white,
                    );
                  }
                },
                child: const Text("Save & Continue"),
              ),
            ],
          ),
        );
      },
    );
  }

  static final RegExp _priceNumberRegex = RegExp(r'\d+(?:\.\d+)?');

  double _parsePriceValue(dynamic raw) {
    if (raw == null) return 0;
    if (raw is num) return raw.isFinite ? raw.toDouble() : 0;
    final noCommas = raw.toString().replaceAll(',', '');
    final match = _priceNumberRegex.firstMatch(noCommas);
    if (match == null) return 0;
    return double.tryParse(match.group(0)!) ?? 0;
  }

  bool _itemHasPriceAdded(Map<String, dynamic> item) {
    return _parsePriceValue(item['itemRetailPrice']) > 0 ||
        _parsePriceValue(item['price']) > 0 ||
        _parsePriceValue(item['item_price']) > 0 ||
        _parsePriceValue(item['work_in_price']) > 0 ||
        _parsePriceValue(item['priority_price']) > 0 ||
        _parsePriceValue(item['technician_price']) > 0;
  }

  double _computePriceAddedPercentage() {
    if (_items.isEmpty) return 0.0;
    int pricedCount = 0;
    for (final item in _items) {
      if (_itemHasPriceAdded(item)) pricedCount++;
    }
    return (pricedCount / _items.length) * 100.0;
  }

  void _calculateTodayUserCount() {
    final nextPricePct = _computePriceAddedPercentage();

    if (_currentUserName.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _todayUserItemCount = 0;
          _priceAddedPercentage = nextPricePct;
        });
      }
      return;
    }

    final targetUser = _currentUserName.trim().toLowerCase();
    final now = DateTime.now();
    int count = 0;

    for (final item in _items) {
      final createdBy = (item['created_by'] ?? item['createdBy'] ?? item['user'] ?? '').toString().trim().toLowerCase();
      if (createdBy.isEmpty) continue;

      final bool matchesUser = (createdBy == targetUser ||
          (targetUser.length >= 3 && createdBy.contains(targetUser)) ||
          (createdBy.length >= 3 && targetUser.contains(createdBy)));
      if (!matchesUser) continue;

      final rawTs = item['timestamp'] ?? item['created_at'] ?? item['updated_at'];
      if (rawTs == null) continue;

      DateTime? itemDate;
      if (rawTs is int) {
        itemDate = DateTime.fromMillisecondsSinceEpoch(rawTs);
      } else if (rawTs is num) {
        itemDate = DateTime.fromMillisecondsSinceEpoch(rawTs.toInt());
      } else if (rawTs is String) {
        final parsedInt = int.tryParse(rawTs);
        if (parsedInt != null) {
          itemDate = DateTime.fromMillisecondsSinceEpoch(parsedInt);
        } else {
          itemDate = DateTime.tryParse(rawTs);
        }
      }

      if (itemDate != null &&
          itemDate.year == now.year &&
          itemDate.month == now.month &&
          itemDate.day == now.day) {
        count++;
      }
    }

    if (mounted) {
      setState(() {
        _todayUserItemCount = count;
        _priceAddedPercentage = nextPricePct;
      });
    }
  }

  void _setupRealtimeListeners() {
    _firebaseSubscription?.cancel();
    _firebaseSubscription = FirebaseDatabase.instance
        .ref('vijaya_holding/items')
        .limitToLast(25)
        .onChildAdded
        .listen((event) {
      if (event.snapshot.value is Map) {
        final item = Map<String, dynamic>.from(event.snapshot.value as Map);
        final key = (event.snapshot.key ?? item['_key'] ?? '').toString();
        if (key.isEmpty) return;
        item['_key'] = key;
        item['photo_url'] = (item['photo_url'] ?? '').toString();
        _pendingRealtimeItems[key] = item;
        _realtimeFlushTimer?.cancel();
        _realtimeFlushTimer = Timer(
          const Duration(milliseconds: 350),
          _flushPendingRealtimeItems,
        );
      }
    });

    // Listen only to tiny lightweight notification node instead of the full items tree
    // so the RTDB WebSocket never gets saturated downloading thousands of items.
    _firebaseChangedSubscription?.cancel();
    _firebaseChangedSubscription = FirebaseDatabase.instance
        .ref('vijaya_holding/last_approval_change')
        .onValue
        .listen((event) async {
      final val = event.snapshot.value;
      if (val is Map) {
        final key = (val['item_key'] ?? '').toString().trim();
        if (key.isEmpty) return;
        final updatedItem = await AdminApprovalHelper.fetchItemFromRtdb(key);
        if (updatedItem != null && mounted) {
          final existingIdx = _items.indexWhere(
            (e) =>
                (e['_key']?.toString() == key ||
                    e['timestamp']?.toString() == key),
          );
          if (existingIdx != -1) {
            setState(() {
              _items[existingIdx] = updatedItem;
            });
            _rebuildSearchIndex();
            ItemsStorageHelper.instance.setItems(_items);
          }
        }
      }
    });

    // Listen to lightweight stock reservations node so dashboard cards show
    // live available quantity while another staff member types Stock OUT.
    _reservationsSub?.cancel();
    _reservationsSub = StockReservationHelper.watchAllReservations().listen(
      (nextMap) {
        if (!mounted) return;
        final prevMap = _reservationsByItem;
        final keysToRefresh = <String>{};
        for (final entry in prevMap.entries) {
          final nextSummary = nextMap[entry.key];
          if (nextSummary == null ||
              nextSummary.totalReservedQty < entry.value.totalReservedQty) {
            keysToRefresh.add(entry.key);
          }
        }
        setState(() {
          _reservationsByItem = nextMap;
        });
        for (final key in keysToRefresh.take(10)) {
          unawaited(_refreshSingleItemFromRtdb(key));
        }
      },
      onError: (_) {},
    );

    _reservationExpiryTimer?.cancel();
    _reservationExpiryTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) {
        if (!mounted || _reservationsByItem.isEmpty) return;
        final now = DateTime.now().millisecondsSinceEpoch;
        bool hasExpired = false;
        for (final summary in _reservationsByItem.values) {
          for (final r in summary.otherReservations) {
            if (r.isExpired(now)) {
              hasExpired = true;
              break;
            }
          }
          if (hasExpired) break;
        }
        if (hasExpired) {
          final cleaned = <String, StockReservationSummary>{};
          for (final entry in _reservationsByItem.entries) {
            final activeOthers = entry.value.otherReservations
                .where((r) => !r.isExpired(now))
                .toList();
            final otherTotal =
                activeOthers.fold<int>(0, (sum, r) => sum + r.qty);
            if (otherTotal > 0) {
              cleaned[entry.key] = StockReservationSummary(
                otherReservedQty: otherTotal,
                otherReservations: activeOthers,
              );
            }
          }
          setState(() {
            _reservationsByItem = cleaned;
          });
        }
      },
    );
  }

  Future<void> _refreshSingleItemFromRtdb(String itemKey) async {
    final fresh = await StockReservationHelper.fetchSingleItemFromRtdb(itemKey);
    if (fresh == null || !mounted) return;
    final idx = _items.indexWhere(
      (e) =>
          (e['_key']?.toString() == itemKey ||
              e['timestamp']?.toString() == itemKey),
    );
    if (idx != -1) {
      setState(() {
        _items[idx] = fresh;
      });
      _rebuildSearchIndex();
      ItemsStorageHelper.instance.setItems(_items);
    }
  }

  void _flushPendingRealtimeItems() {
    if (!mounted || _pendingRealtimeItems.isEmpty) return;
    final batch = Map<String, Map<String, dynamic>>.from(_pendingRealtimeItems);
    _pendingRealtimeItems.clear();

    bool changed = false;
    final Map<String, int> existingIndexByKey = {};
    for (int i = 0; i < _items.length; i++) {
      final k = (_items[i]['_key'] ?? '').toString();
      if (k.isNotEmpty) existingIndexByKey[k] = i;
    }

    final toInsert = <Map<String, dynamic>>[];
    batch.forEach((key, item) {
      final idx = existingIndexByKey[key];
      if (idx == null) {
        toInsert.add(item);
        changed = true;
      } else {
        _items[idx] = item;
        changed = true;
      }
    });

    if (!changed) return;

    if (toInsert.isNotEmpty) {
      toInsert.sort((a, b) {
        final nA = num.tryParse(a['timestamp']?.toString() ?? '') ??
            num.tryParse(a['created_at']?.toString() ?? '') ??
            0;
        final nB = num.tryParse(b['timestamp']?.toString() ?? '') ??
            num.tryParse(b['created_at']?.toString() ?? '') ??
            0;
        return nB.compareTo(nA);
      });
      _items.insertAll(0, toInsert);
    }

    setState(() {
      _isLoading = false;
    });
    _rebuildSearchIndex();
    ItemsStorageHelper.instance.setItems(_items);
    _calculateTodayUserCount();
  }

  @override
  void dispose() {
    _suggestionDebounce?.cancel();
    _realtimeFlushTimer?.cancel();
    _reservationExpiryTimer?.cancel();
    _firebaseSubscription?.cancel();
    _firebaseChangedSubscription?.cancel();
    _reservationsSub?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Rebuilds the full-text search index off the main UI thread via `compute()`
  /// so typing, scrolling, and startup never drop frames or trigger Android ANRs.
  void _rebuildSearchIndex() {
    _priceAddedPercentage = _computePriceAddedPercentage();
    final gen = ++_indexBuildGen;
    final snapshot = List<Map<String, dynamic>>.from(_items);

    if (snapshot.isEmpty) {
      _searchIndex = ItemSearchIndex();
      return;
    }

    compute(_buildSearchIndexIsolate, snapshot).then((builtIndex) {
      if (!mounted || gen != _indexBuildGen) return;
      _searchIndex = builtIndex;
      if (_submittedQuery.isNotEmpty ||
          (_showSuggestions && _typingQuery.trim().isNotEmpty)) {
        setState(() {
          if (_submittedQuery.isNotEmpty) {
            final res = _searchIndex.search(_submittedQuery);
            _searchResults = res.items;
            _typoSuggestion = res.typoSuggestion;
            _isTypoCorrected = res.isTypoCorrected;
            _isPartialMatch = res.isPartialMatch;
          }
          if (_showSuggestions && _typingQuery.trim().isNotEmpty) {
            _suggestions = _searchIndex.getSuggestions(_typingQuery, limit: 8);
            _categorySuggestions =
                _searchIndex.getCategorySuggestions(_typingQuery, limit: 2);
          }
        });
      }
    }).catchError((_) {});
  }

  /// Google-style typing handler:
  /// Only updates lightweight text suggestions after a short 150ms debounce.
  /// Never re-filters full item cards, images, or typo checks while typing!
  void _onSearchChanged(String val) {
    final trimmed = val.trim();
    _suggestionDebounce?.cancel();

    if (trimmed.isEmpty) {
      setState(() {
        _typingQuery = "";
        _submittedQuery = "";
        _suggestions = const [];
        _categorySuggestions = const [];
        _searchResults = const [];
        _typoSuggestion = null;
        _isTypoCorrected = false;
        _isPartialMatch = false;
        _showSuggestions = false;
      });
      return;
    }

    // Update typing text immediately (for clear/search icons) without heavy work
    if (_typingQuery != val || !_showSuggestions) {
      setState(() {
        _typingQuery = val;
        _showSuggestions = true;
      });
    }

    _suggestionDebounce = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      final nextSuggestions = _searchIndex.getSuggestions(trimmed, limit: 8);
      final nextCategories =
          _searchIndex.getCategorySuggestions(trimmed, limit: 2);
      setState(() {
        _suggestions = nextSuggestions;
        _categorySuggestions = nextCategories;
      });
    });
  }

  /// Runs the full-text search (cards + photos + multi-word fuzzy correction) ONLY on submit.
  void _submitSearch(String rawQuery, {String? prioritizeKey}) {
    final trimmed = rawQuery.trim();
    _suggestionDebounce?.cancel();
    _searchFocusNode.unfocus();

    if (trimmed.isEmpty) {
      _clearSearch();
      return;
    }

    if (_searchController.text != trimmed) {
      _searchController.value = TextEditingValue(
        text: trimmed,
        selection: TextSelection.collapsed(offset: trimmed.length),
      );
    }

    final res = _searchIndex.search(
      trimmed,
      allowTypoCorrection: true,
      allowPartialFallback: true,
      prioritizeKey: prioritizeKey,
    );

    setState(() {
      _typingQuery = trimmed;
      _submittedQuery = trimmed;
      _showSuggestions = false;
      _searchResults = res.items;
      _typoSuggestion = res.typoSuggestion;
      _isTypoCorrected = res.isTypoCorrected;
      _isPartialMatch = res.isPartialMatch;
    });

    if (trimmed.length >= 2 && _totalDbCount > _items.length) {
      _searchFirebaseDb(trimmed);
    }
  }

  void _selectSuggestion(IndexedInventoryItem entry) {
    final queryText = entry.displayTitle;
    _submitSearch(queryText, prioritizeKey: entry.key);
  }

  void _fillSearchQuery(IndexedInventoryItem entry) {
    final text = entry.displayTitle;
    _searchController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _onSearchChanged(text);
    _searchFocusNode.requestFocus();
  }

  void _clearSearch() {
    _suggestionDebounce?.cancel();
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _typingQuery = "";
      _submittedQuery = "";
      _suggestions = const [];
      _categorySuggestions = const [];
      _searchResults = const [];
      _typoSuggestion = null;
      _isTypoCorrected = false;
      _isPartialMatch = false;
      _showSuggestions = false;
    });
  }

  Future<void> _searchFirebaseDb(String query) async {
    if (query.trim().length < 2 || _isSearchingDb) return;
    setState(() {
      _isSearchingDb = true;
    });

    try {
      // If we haven't loaded all items from DB yet, load all items so full search covers everything!
      if (_totalDbCount > 0 && _items.length < _totalDbCount) {
        await _manualRefreshFromFirebase(showToast: false);
      }
    } catch (e) {
      print("Firebase search notice: $e");
    } finally {
      if (mounted) {
        setState(() {
          _isSearchingDb = false;
          _rebuildSearchIndex();
        });
      }
    }
  }

  Future<void> _fetchTotalDbCount() async {
    try {
      final resp = await FirebaseAuthHelper.rtdbGet(
        '/vijaya_holding/items.json',
        queryParameters: const {'shallow': 'true'},
        timeout: const Duration(seconds: 12),
      );
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map) {
          if (mounted) {
            setState(() {
              _totalDbCount = decoded.length;
            });
          }
        }
      }
    } catch (e) {
      print("Shallow count fetch notice: $e");
    }
  }

  Future<void> _loadItems() async {
    try {
      final list = await ItemsStorageHelper.instance.getItems();
      if (list.isNotEmpty && mounted) {
        setState(() {
          _items = list;
          _isLoading = false;
          _rebuildSearchIndex();
        });
        SuggestionsHelper.instance.collectFromItems(list);
        _calculateTodayUserCount();
      }
      _fetchTotalDbCount();
      // Background full sync in lightweight chunks without blocking UI
      await _manualRefreshFromFirebase(showToast: false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  /// Safe refresh from Firebase:
  /// Now that photos are separated into item_photos/, all 2,135 items are only ~2MB of text!
  /// Loads all items so even the earliest saved items are always searchable.
  Future<void> _manualRefreshFromFirebase({bool showToast = true}) async {
    _fetchTotalDbCount();

    try {
      final List<Map<String, dynamic>> fbList = [];
      final Set<String> collectedKeys = {};

      void processData(dynamic data) {
        if (data is Map) {
          data.forEach((k, v) {
            final keyStr = k.toString();
            if (v is Map && !collectedKeys.contains(keyStr)) {
              collectedKeys.add(keyStr);
              final item = Map<String, dynamic>.from(v);
              item['_key'] = keyStr;
              item['photo_url'] = (item['photo_url'] ?? '').toString();
              fbList.add(item);
            }
          });
        }
      }

      // Fetch newest-first in lightweight 400-item chunks decoded off the main thread.
      // Chunk 1 surfaces the newest items (~1s) immediately; remaining chunks stream quietly
      // in the background and merge once at the end to prevent ANRs on low-end Android phones.
      const int chunkSize = 400;
      String? currentEndKey;
      bool hasMore = true;
      bool reachedEndOfDb = false;
      int chunk = 0;

      while (hasMore && chunk < 40) {
        chunk++;
        bool chunkLoaded = false;

        for (int attempt = 1; attempt <= 2 && !chunkLoaded; attempt++) {
          try {
            final queryParams = <String, String>{
              'orderBy': '"\$key"',
              'limitToLast':
                  currentEndKey == null ? '$chunkSize' : '${chunkSize + 1}',
              if (currentEndKey != null) 'endAt': '"$currentEndKey"',
            };
            final resp = await FirebaseAuthHelper.rtdbGet(
              '/vijaya_holding/items.json',
              queryParameters: queryParams,
              timeout: const Duration(seconds: 18),
            );
            if (resp.statusCode == 200) {
              chunkLoaded = true;
              final chunkItems =
                  await compute(_decodeRtdbChunkIsolate, resp.body);
              if (chunkItems.isNotEmpty) {
                int newAdded = 0;
                for (final item in chunkItems) {
                  final k = (item['_key'] ?? '').toString();
                  if (k.isNotEmpty && !collectedKeys.contains(k)) {
                    collectedKeys.add(k);
                    fbList.add(item);
                    newAdded++;
                  }
                }

                currentEndKey = (chunkItems.first['_key'] ?? '').toString();

                // Update UI immediately after chunk 1 so today's newest items are visible
                // and searchable within ~1 second; remaining chunks merge cleanly once at the end.
                if (chunk == 1 && mounted && fbList.isNotEmpty) {
                  final mergedFirst = List<Map<String, dynamic>>.from(fbList);
                  final seenFirst =
                      fbList.map((e) => e['_key'].toString()).toSet();
                  for (final local in _items) {
                    final localKey =
                        (local['_key'] ?? local['timestamp'] ?? '').toString();
                    if (localKey.isNotEmpty && !seenFirst.contains(localKey)) {
                      mergedFirst.add(local);
                    }
                  }
                  mergedFirst.sort((a, b) {
                    final nA = num.tryParse(a['timestamp']?.toString() ?? '') ??
                        num.tryParse(a['created_at']?.toString() ?? '') ??
                        0;
                    final nB = num.tryParse(b['timestamp']?.toString() ?? '') ??
                        num.tryParse(b['created_at']?.toString() ?? '') ??
                        0;
                    return nB.compareTo(nA);
                  });

                  setState(() {
                    _items = mergedFirst;
                    _isLoading = false;
                  });
                  _rebuildSearchIndex();
                  ItemsStorageHelper.instance.setItems(_items);
                  _calculateTodayUserCount();
                }

                if (chunkItems.length < chunkSize || newAdded == 0) {
                  hasMore = false;
                  reachedEndOfDb = true;
                } else {
                  // Yield a frame so typing & scrolling stay smooth while remaining chunks load
                  await Future<void>.delayed(Duration.zero);
                }
              } else {
                hasMore = false;
                reachedEndOfDb = true;
              }
            } else {
              chunkLoaded = true;
              hasMore = false;
            }
          } catch (e) {
            print(
                "HTTP REST backwards chunk $chunk (attempt $attempt) notice: $e");
            if (attempt == 2) {
              hasMore = false;
            } else {
              await Future.delayed(const Duration(milliseconds: 500));
            }
          }
        }
      }

      // Fallback: If REST returned empty, check wijaya_holding path
      if (fbList.isEmpty) {
        try {
          final respAlt = await FirebaseAuthHelper.rtdbGet(
            '/wijaya_holding/items.json',
            queryParameters: const {
              'orderBy': '"\$key"',
              'limitToLast': '80',
            },
            timeout: const Duration(seconds: 8),
          );
          if (respAlt.statusCode == 200) {
            final decodedAlt = jsonDecode(respAlt.body);
            processData(decodedAlt);
          }
        } catch (_) {}
      }

      if (fbList.isNotEmpty) {
        _oldestKey = fbList.first['_key']?.toString();

        // If all chunks reached the start of the DB, use the exact live Firebase snapshot
        // so deleted items don't stay in stale mobile cache and skew counts/percentages.
        final List<Map<String, dynamic>> merged = List.from(fbList);
        if (!reachedEndOfDb) {
          final Set<String> existingKeys =
              fbList.map((e) => e['_key'].toString()).toSet();
          for (var local in _items) {
            final key = local['_key'] ?? local['timestamp'].toString();
            if (!existingKeys.contains(key)) {
              merged.add(local);
            }
          }
        }

        merged.sort((a, b) {
          final nA = num.tryParse(a['timestamp']?.toString() ?? '') ??
              num.tryParse(a['created_at']?.toString() ?? '') ??
              0;
          final nB = num.tryParse(b['timestamp']?.toString() ?? '') ??
              num.tryParse(b['created_at']?.toString() ?? '') ??
              0;
          return nB.compareTo(nA);
        });

        if (mounted) {
          setState(() {
            _items = merged;
            _firebaseStatusMessage = null;
            _isLoading = false;
            _hasMore = _items.length < (_totalDbCount > 0 ? _totalDbCount : 100);
            _rebuildSearchIndex();
          });
          // Persist back to storage safely via ItemsStorageHelper
          ItemsStorageHelper.instance.setItems(merged);
          SuggestionsHelper.instance.collectFromItems(merged);
          _calculateTodayUserCount();

          if (showToast) {
            final countStr = _totalDbCount > 0 ? "$_totalDbCount total in DB" : "${merged.length} items";
            _showFeedbackSnackBar("Refreshed ${merged.length} items ($countStr)");
          }
        }
      } else {
        if (mounted) {
          setState(() {
            _isLoading = false;
          });
          if (showToast) {
            _showFeedbackSnackBar("No items found in Firebase.");
          }
        }
      }
    } catch (e) {
      print("Firebase refresh notice: $e");
      if (mounted) {
        setState(() {
          _isLoading = false;
          _firebaseStatusMessage =
              "Note: Firebase syncing in lightweight mode. Local cache active.";
        });
        if (showToast) {
          _showFeedbackSnackBar("Active items loaded from local storage");
        }
      }
    }
  }

  /// Loads older batches of 400 items on scroll or user request via HTTP REST
  Future<void> _loadMoreItems() async {
    if (_isLoadingMore || !_hasMore || _oldestKey == null) return;

    setState(() {
      _isLoadingMore = true;
    });

    try {
      final resp = await FirebaseAuthHelper.rtdbGet(
        '/vijaya_holding/items.json',
        queryParameters: {
          'orderBy': '"\$key"',
          'endAt': '"$_oldestKey"',
          'limitToLast': '400',
        },
        timeout: const Duration(seconds: 30),
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is Map && data.isNotEmpty) {
          final List<Map<String, dynamic>> moreList = [];
          data.forEach((k, v) {
            if (v is Map) {
              final item = Map<String, dynamic>.from(v);
              item['_key'] = k.toString();
              item['photo_url'] = (item['photo_url'] ?? '').toString();
              moreList.add(item);
            }
          });

          if (moreList.isNotEmpty) {
            _oldestKey = moreList.first['_key']?.toString();

            final Set<String> existingKeys =
                _items.map((e) => e['_key'].toString()).toSet();
            final List<Map<String, dynamic>> added = [];
            for (var it in moreList) {
              if (!existingKeys.contains(it['_key'])) {
                added.add(it);
              }
            }

            if (added.isNotEmpty) {
              _items.addAll(added);
              _items.sort((a, b) {
                final nA = num.tryParse(a['timestamp']?.toString() ?? '') ??
                    num.tryParse(a['created_at']?.toString() ?? '') ??
                    0;
                final nB = num.tryParse(b['timestamp']?.toString() ?? '') ??
                    num.tryParse(b['created_at']?.toString() ?? '') ??
                    0;
                return nB.compareTo(nA);
              });
              ItemsStorageHelper.instance.setItems(_items);
              _rebuildSearchIndex();
            } else {
              _hasMore = false;
            }
          } else {
            _hasMore = false;
          }
        } else {
          _hasMore = false;
        }
      } else {
        _hasMore = false;
      }
    } catch (e) {
      print("Load more items notice: $e");
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingMore = false;
          if (_totalDbCount > 0 && _items.length >= _totalDbCount) {
            _hasMore = false;
          }
        });
      }
    }
  }

  Future<void> _deleteItem(String itemKey, String itemName) async {
    if (!FirebaseAuthHelper.canDeleteItems) {
      _showFeedbackSnackBar(
        FirebaseAuthHelper.deleteItemPermissionError,
        isError: true,
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text("Delete Item"),
        content: Text("Are you sure you want to delete '$itemName'?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Delete"),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() {
        _items.removeWhere(
            (e) => (e['_key'] == itemKey || e['timestamp'].toString() == itemKey));
        _rebuildSearchIndex();
      });
      await ItemsStorageHelper.instance.setItems(_items);

      try {
        await FirebaseDatabase.instance.ref('vijaya_holding/items').child(itemKey).remove();
        // Record deletion event in activity log with authenticated user
        final userName = StockLogHelper.getCurrentUserName();
        final userId = StockLogHelper.getCurrentUserId();
        final now = DateTime.now().millisecondsSinceEpoch;
        await FirebaseDatabase.instance.ref('vijaya_holding/activity_logs').push().set({
          'action': 'DELETED',
          'item_key': itemKey,
          'item_name': itemName,
          'timestamp': now,
          'created_at': now,
          'user': userName,
          'user_name': userName,
          'user_id': userId,
          'details': 'Deleted from mobile app by $userName',
        });
      } catch (_) {}

      _showFeedbackSnackBar("Item deleted successfully");
    }
  }

  void _showFeedbackSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.check_circle_outline,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
              ),
            ),
          ],
        ),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _editItem(Map data, String itemKey) async {
    final Map<String, dynamic> itemMap = Map<String, dynamic>.from(data);
    final result = await Navigator.pushNamed(
      context,
      AddNewItemScreen.routeName,
      arguments: {
        'item': itemMap,
        'key': itemKey,
      },
    );
    _loadItems();
    if (result != null && mounted) {
      _showFeedbackSnackBar(result is String ? result : "Item updated successfully!");
    }
  }

  Future<void> _cloneItem(Map data) async {
    final Map<String, dynamic> itemMap = Map<String, dynamic>.from(data);
    itemMap.remove('_key');
    itemMap.remove('photo_url');
    final result = await Navigator.pushNamed(
      context,
      AddNewItemScreen.routeName,
      arguments: {
        'item': itemMap,
        'isClone': true,
      },
    );
    _loadItems();
    if (result != null && mounted) {
      _showFeedbackSnackBar(
          result is String ? result : "Cloned item saved successfully!");
    }
  }

  Future<void> _showAdjustStockDialog(Map data, String itemKey) async {
    if (!FirebaseAuthHelper.canStockInOut) {
      _showFeedbackSnackBar(
        FirebaseAuthHelper.stockInOutPermissionError,
        isError: true,
      );
      return;
    }

    final name = (data['item_name'] ?? data['name'] ?? 'Item').toString().trim();
    final sku = (data['sku'] ?? data['item_code'] ?? '').toString().trim();
    final currentQty =
        int.tryParse((data['quantity'] ?? data['itemQuantity'] ?? '0').toString()) ??
            0;
    final category = (data['category'] ?? '').toString().trim();
    final model = (data['model'] ?? '').toString().trim();
    final itemLocation = (data['location'] ?? '').toString().trim();
    final currentUserName = StockLogHelper.getCurrentUserName();

    final result = await showModalBottomSheet<_DashStockAdjustResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _DashQuickStockAdjustSheet(
        data: data,
        itemKey: itemKey,
        name: name,
        sku: sku,
        category: category,
        model: model,
        initialLocation: itemLocation,
        currentQty: currentQty,
        currentUserName: currentUserName,
      ),
    );

    if (result == null || !mounted) return;

    final txRes = result.movement;
    // Sync updated authoritative quantity back into local list & cache
    final updatedItem = Map<String, dynamic>.from(data);
    updatedItem['quantity'] = txRes.newQty.toString();
    updatedItem['itemQuantity'] = txRes.newQty;
    updatedItem['updated_at'] = DateTime.now().millisecondsSinceEpoch;
    updatedItem['updated_by'] = currentUserName;
    if (result.needAdminApproval) {
      updatedItem.addAll(
        AdminApprovalHelper.buildFlagPayload(
          comment: result.adminApprovalComment,
          requestedBy: currentUserName,
        ),
      );
    }

    final idx = _items.indexWhere(
      (e) => (e['_key'] == itemKey || e['timestamp'].toString() == itemKey),
    );
    if (idx != -1 && mounted) {
      setState(() {
        _items[idx] = updatedItem;
        _rebuildSearchIndex();
      });
      await ItemsStorageHelper.instance.setItems(_items);
    }

    if (mounted) {
      _showFeedbackSnackBar(
        result.isStockIn
            ? "Stock increased: ${txRes.previousQty} ➔ ${txRes.newQty} (+ ${result.enteredQty})"
            : "Stock decreased: ${txRes.previousQty} ➔ ${txRes.newQty} (- ${result.enteredQty})",
      );
    }
  }

  Future<void> _printBarcode(Map data, String itemKey) async {
    await BarcodePrinterHelper.showBarcodePrintDialog(
      context: context,
      data: data,
      itemKey: itemKey,
    );
  }

  void _showItemDetails(Map<String, dynamic> data, String itemKey) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final photoUrl = (data['photo_url'] ?? '').toString();
        final name = (data['item_name'] ?? '').toString();
        final sku = (data['sku'] ?? data['item_code'] ?? '').toString();
        final qty = (data['quantity'] ?? data['itemQuantity'] ?? '').toString();
        final price = (data['price'] ?? data['itemRetailPrice'] ?? data['item_price'] ?? '').toString();
        final workInPrice = (data['work_in_price'] ?? '').toString();
        final priorityPrice = (data['priority_price'] ?? '').toString();
        final technicianPrice = (data['technician_price'] ?? '').toString();
        final category = (data['category'] ?? '').toString();
        final model = (data['model'] ?? '').toString();
        final ccCode = (data['cc_code'] ?? data['ccCode'] ?? '').toString();
        final subCategory = (data['sub_category'] ?? '').toString();
        final options = (data['options'] ??
                data['item_options'] ??
                data['option_1'] ??
                '')
            .toString();
        final location = (data['location'] ?? '').toString();
        final uom = (data['uom'] ?? '').toString();
        final maxStock = (data['max'] ?? '').toString();
        final minStock = (data['min'] ?? '').toString();
        final reorder = (data['reorder'] ?? '').toString();
        final description = (data['description'] ?? '').toString();
        final bool isPending = AdminApprovalHelper.isPending(data);

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.75,
          maxChildSize: 0.95,
          minChildSize: 0.5,
          builder: (_, scrollController) => SingleChildScrollView(
            controller: scrollController,
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                if (isPending)
                  AdminApprovalPendingBanner.fromItem(
                    data,
                    margin: const EdgeInsets.only(bottom: 16),
                  ),
                if (photoUrl.isNotEmpty)
                  Center(
                    child: _buildItemImage(
                      photoUrl,
                      height: 180,
                      width: double.infinity,
                      radius: 16,
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                  name.isNotEmpty ? name : "Item Details",
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                const Divider(),
                _detailRow("SKU / Item Code", sku),
                if (qty.isNotEmpty) _detailRow("Quantity", qty),
                if (price.isNotEmpty) _detailRow("Price", price),
                if (workInPrice.isNotEmpty) _detailRow("Work-in Price", workInPrice),
                if (priorityPrice.isNotEmpty) _detailRow("Priority Price", priorityPrice),
                if (technicianPrice.isNotEmpty) _detailRow("Technician Price", technicianPrice),
                _detailRow("Model", model),
                if (ccCode.isNotEmpty) _detailRow("CC Code", ccCode),
                _detailRow("Category", category),
                if (subCategory.isNotEmpty) _detailRow("Sub Category", subCategory),
                if (options.isNotEmpty) _detailRow("Item Options", options),
                _detailRow("Location", location),
                _detailRow("UOM", uom),
                if (minStock.isNotEmpty) _detailRow("Min Stock", minStock),
                if (maxStock.isNotEmpty) _detailRow("Max Stock", maxStock),
                if (reorder.isNotEmpty) _detailRow("Reorder Level", reorder),
                _detailRow("Description", description),
                const SizedBox(height: 20),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.swap_vert_rounded, size: 18),
                      label: const Text("Adjust Stock"),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showAdjustStockDialog(data, itemKey);
                      },
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blueAccent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.edit, size: 18),
                      label: const Text("Edit Item"),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _editItem(data, itemKey);
                      },
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text("Clone Item"),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _cloneItem(data);
                      },
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.indigo.shade600,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.print_rounded, size: 18),
                      label: const Text("Print Barcode"),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _printBarcode(data, itemKey);
                      },
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.red,
                        side: const BorderSide(color: Colors.red),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text("Delete Item"),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _deleteItem(itemKey, name.isNotEmpty ? name : sku);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.history_rounded, size: 20, color: Colors.blueGrey.shade800),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        "Stock Movement History (ගනුදෙනු ඉතිහාසය)",
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                        softWrap: true,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        showItemStockHistorySheet(
                          context,
                          itemKey: itemKey,
                          itemName: name.isNotEmpty ? name : sku,
                          sku: sku,
                          currentQty: int.tryParse(qty),
                        );
                      },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        "View All",
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ItemStockHistoryList(
                  itemKey: itemKey,
                  maxItems: 10,
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _detailRow(String label, String value) {
    if (value.trim().isEmpty) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: Colors.black54,
                fontSize: 14,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.w500,
                color: Colors.black87,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTodayCountBanner() {
    final bool hasName = _currentUserName.trim().isNotEmpty;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.deepPurple.shade700,
            Colors.deepPurple.shade500,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.deepPurple.withOpacity(0.25),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: Colors.white.withOpacity(0.2),
            child: hasName
                ? Text(
                    _currentUserName[0].toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                    ),
                  )
                : const Icon(Icons.person, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              onTap: () => _showUserNameDialog(isMandatory: false),
              borderRadius: BorderRadius.circular(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          hasName ? "Hi, $_currentUserName" : "Tap to set name",
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.edit,
                        size: 14,
                        color: Colors.white.withOpacity(0.8),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "Today's Contribution",
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.85),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.08),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.post_add_rounded,
                  size: 20,
                  color: Colors.deepPurple.shade700,
                ),
                const SizedBox(width: 6),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      "$_todayUserItemCount",
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.deepPurple.shade800,
                        height: 1.1,
                      ),
                    ),
                    Text(
                      "added today",
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Colors.grey.shade600,
                        height: 1.0,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Full results are ONLY computed on submit (Enter / Search / Suggestion tap)
    // so typing stays 60fps smooth on mobile.
    final List<Map<String, dynamic>> displayed =
        _submittedQuery.isNotEmpty ? _searchResults : const [];
    final String? typoSuggestion = _typoSuggestion;
    final bool isTypoCorrected = _isTypoCorrected;
    final bool showingSuggestions =
        _showSuggestions && _typingQuery.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: ColorsRes.backgroundColor,
      drawer: const CustomDrawer(),
      appBar: AppBar(
        titleSpacing: 0,
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  "${_priceAddedPercentage.toStringAsFixed(2)}%",
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                    color: Colors.green.shade800,
                    letterSpacing: 0,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                "DASH",
                style: TextStyle(
                  letterSpacing: 3,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        centerTitle: true,
        bottom: const PreferredSize(
          preferredSize: Size(50, 5),
          child: Divider(
            color: ColorsRes.greyColor,
            height: 2.3,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.swap_vert_circle_outlined, size: 26),
            tooltip: "Stock In / Out",
            onPressed: () async {
              await Navigator.pushNamed(context, StockInOutScreen.routeName);
              await _loadItems();
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: "Manual Refresh",
            onPressed: () => _manualRefreshFromFirebase(showToast: true),
          ),
          IconButton(
            icon: const Icon(Icons.add_circle_outline, size: 28),
            tooltip: "Add New Item",
            onPressed: () async {
              final result = await Navigator.pushNamed(context, AddNewItemScreen.routeName);
              await _loadItems();
              _calculateTodayUserCount();
              if (result != null && mounted) {
                _showFeedbackSnackBar(result is String ? result : "Item saved successfully!");
              }
            },
          ),
        ],
      ),
      floatingActionButton: showingSuggestions
          ? null
          : FloatingActionButton.extended(
              backgroundColor: ColorsRes.secondaryButton,
              foregroundColor: Colors.black,
              icon: const Icon(Icons.add),
              label: const Text(
                "Add Item",
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              onPressed: () async {
                final result =
                    await Navigator.pushNamed(context, AddNewItemScreen.routeName);
                await _loadItems();
                _calculateTodayUserCount();
                if (result != null && mounted) {
                  _showFeedbackSnackBar(
                      result is String ? result : "Item saved successfully!");
                }
              },
            ),
      body: Column(
        children: [
          // Fixed slot 0: header banner (never shifts the Search Bar's Element identity!)
          Visibility(
            key: const ValueKey('dash_header_visibility'),
            visible: !showingSuggestions,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildTodayCountBanner(),
                if (_firebaseStatusMessage != null)
                  Container(
                    width: double.infinity,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    color: Colors.amber[100],
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline,
                            size: 18, color: Colors.brown),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _firebaseStatusMessage!,
                            style: const TextStyle(
                                fontSize: 12, color: Colors.brown),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          // Fixed slot 1: Keyed Google-style Search Bar (preserves FocusNode & keyboard!)
          Container(
            key: const ValueKey('dash_search_bar_container'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            color: Colors.white,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              decoration: BoxDecoration(
                color: _isSearchFocused ? Colors.white : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(
                  color: _isSearchFocused
                      ? Colors.blue.shade700
                      : Colors.grey.shade300,
                  width: _isSearchFocused ? 2.0 : 1.0,
                ),
                boxShadow: _isSearchFocused
                    ? [
                        BoxShadow(
                          color: Colors.blue.withValues(alpha: 0.16),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : const [],
              ),
              child: TextField(
                key: const ValueKey('dash_search_textfield'),
                controller: _searchController,
                focusNode: _searchFocusNode,
                showCursor: true,
                cursorColor: Colors.blue.shade700,
                cursorWidth: 2.2,
                textInputAction: TextInputAction.search,
                onChanged: _onSearchChanged,
                onSubmitted: _submitSearch,
                decoration: InputDecoration(
                  hintText: "Full-text search: name, SKU, model, category, desc...",
                  hintStyle: TextStyle(
                    color: _isSearchFocused
                        ? Colors.grey.shade500
                        : Colors.grey.shade600,
                    fontSize: 13.5,
                  ),
                  prefixIcon: IconButton(
                    icon: Icon(
                      showingSuggestions
                          ? Icons.arrow_back_rounded
                          : Icons.search_rounded,
                      color: _isSearchFocused
                          ? Colors.blue.shade700
                          : Colors.grey[700],
                    ),
                    tooltip: showingSuggestions ? "Close suggestions" : "Search",
                    onPressed: () {
                      if (showingSuggestions) {
                        _searchFocusNode.unfocus();
                        setState(() => _showSuggestions = false);
                      } else if (_typingQuery.trim().isNotEmpty) {
                        _submitSearch(_typingQuery);
                      } else {
                        _searchFocusNode.requestFocus();
                      }
                    },
                  ),
                  prefixIconConstraints: const BoxConstraints(minWidth: 44),
                  suffixIcon: (_typingQuery.isNotEmpty ||
                          _submittedQuery.isNotEmpty)
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.clear, size: 20),
                              tooltip: "Clear",
                              onPressed: _clearSearch,
                            ),
                            if (_typingQuery.trim().isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Material(
                                  color: Colors.blue.shade700,
                                  borderRadius: BorderRadius.circular(20),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(20),
                                    onTap: () => _submitSearch(_typingQuery),
                                    child: const Padding(
                                      padding: EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 7),
                                      child: Icon(
                                        Icons.search_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        )
                      : null,
                  filled: false,
                  contentPadding:
                      const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
          ),
          const Divider(height: 1),

          if (showingSuggestions)
            Expanded(
              child: GoogleStyleSuggestionsList(
                query: _typingQuery,
                suggestions: _suggestions,
                categorySuggestions: _categorySuggestions,
                showStockQty: false,
                onSuggestionTap: _selectSuggestion,
                onFillQueryTap: _fillSearchQuery,
                onCategoryTap: (cat) => _submitSearch(cat),
                onSubmitQuery: () => _submitSearch(_typingQuery),
              ),
            )
          else ...[
            // Results banner if search is submitted
            if (_submittedQuery.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: (isTypoCorrected || _isPartialMatch)
                    ? Colors.amber.shade50
                    : Colors.blue.shade50,
                child: Row(
                  children: [
                    if (_isSearchingDb) ...[
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                    ] else ...[
                      Icon(
                        isTypoCorrected
                            ? Icons.spellcheck
                            : (_isPartialMatch
                                ? Icons.auto_awesome_outlined
                                : Icons.search),
                        size: 16,
                        color: (isTypoCorrected || _isPartialMatch)
                            ? Colors.amber.shade900
                            : Colors.blue.shade700,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: RichText(
                        text: TextSpan(
                          style: TextStyle(
                            fontSize: 12,
                            color: (isTypoCorrected || _isPartialMatch)
                                ? Colors.brown.shade900
                                : Colors.blue.shade800,
                          ),
                          children: [
                            TextSpan(
                              text: _isPartialMatch
                                  ? "Closest ${displayed.length} match${displayed.length == 1 ? '' : 'es'} for "
                                  : "Found ${displayed.length} item${displayed.length == 1 ? '' : 's'} for ",
                            ),
                            TextSpan(
                              text:
                                  "'${isTypoCorrected ? typoSuggestion : _submittedQuery}'",
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            if (isTypoCorrected)
                              TextSpan(
                                text: " (corrected from '$_submittedQuery')",
                                style: TextStyle(
                                  fontSize: 11,
                                  fontStyle: FontStyle.italic,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (_totalDbCount > _items.length && !_isSearchingDb) ...[
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => _searchFirebaseDb(_submittedQuery),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.blue.shade100,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            "Search all in DB",
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.blue.shade900,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: _clearSearch,
                      child: Text(
                        "Clear",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue.shade700,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            // Total items banner when browsing normally
            if (_submittedQuery.isEmpty && displayed.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: Colors.grey.shade100,
                child: Row(
                  children: [
                    Icon(Icons.inventory_2_outlined,
                        size: 16, color: Colors.blueGrey.shade700),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "Showing ${displayed.length}${_totalDbCount > 0 ? ' of $_totalDbCount items in DB' : ' items'}",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.blueGrey.shade800,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (_hasMore) ...[
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: _isLoadingMore ? null : _loadMoreItems,
                        child: Text(
                          _isLoadingMore ? "Loading..." : "Load 50 More",
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _isLoadingMore
                                ? Colors.grey
                                : Colors.blue.shade700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            // Items list or Empty/Search Prompt
            Expanded(
              child: _isLoading && displayed.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : displayed.isEmpty
                      ? _buildEmptyOrSearchPrompt()
                      : RefreshIndicator(
                          onRefresh: () =>
                              _manualRefreshFromFirebase(showToast: false),
                          child: ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.only(
                                left: 14, right: 14, top: 14, bottom: 80),
                            itemCount: displayed.length +
                                (_submittedQuery.isEmpty &&
                                        (_hasMore || _isLoadingMore)
                                    ? 1
                                    : 0),
                          itemBuilder: (context, index) {
                            if (index >= displayed.length) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 20),
                                child: Center(
                                  child: _isLoadingMore
                                      ? const Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(strokeWidth: 2),
                                            ),
                                            SizedBox(width: 12),
                                            Text(
                                              "Loading more items...",
                                              style: TextStyle(color: Colors.grey, fontSize: 13),
                                            ),
                                          ],
                                        )
                                      : OutlinedButton.icon(
                                          icon: const Icon(Icons.arrow_downward, size: 16),
                                          label: Text(
                                            _totalDbCount > 0
                                                ? "Load More (${_totalDbCount - displayed.length} left in DB)"
                                                : "Load 50 More Items",
                                            style: const TextStyle(fontSize: 13),
                                          ),
                                          onPressed: _loadMoreItems,
                                          style: OutlinedButton.styleFrom(
                                            side: BorderSide(color: Colors.grey.shade400),
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(20),
                                            ),
                                          ),
                                        ),
                                ),
                              );
                            }
                            final data = displayed[index];
                            final itemKey =
                                (data['_key'] ?? data['timestamp'] ?? index).toString();

                            final photoUrl = (data['photo_url'] ?? '').toString();
                            final name = (data['item_name'] ?? '').toString();
                            final sku =
                                (data['sku'] ?? data['item_code'] ?? '').toString();
                            final qty = (data['quantity'] ??
                                    data['itemQuantity'] ??
                                    '')
                                .toString();
                            final price = (data['price'] ??
                                    data['itemRetailPrice'] ??
                                    data['item_price'] ??
                                    '')
                                .toString();
                            final workInPrice =
                                (data['work_in_price'] ?? '').toString();
                            final priorityPrice =
                                (data['priority_price'] ?? '').toString();
                            final technicianPrice =
                                (data['technician_price'] ?? '').toString();
                            final category = (data['category'] ?? '').toString();
                            final model = (data['model'] ??
                                    data['itemModel'] ??
                                    data['model_no'] ??
                                    '')
                                .toString();
                            final ccCode =
                                (data['cc_code'] ?? data['ccCode'] ?? '')
                                    .toString();
                            final options = (data['options'] ??
                                    data['item_options'] ??
                                    data['option_1'] ??
                                    '')
                                .toString();
                            final location = (data['location'] ?? '').toString();
                            final uom = (data['uom'] ?? '').toString();
                            final description = (data['description'] ??
                                    data['itemDescription'] ??
                                    data['item_description'] ??
                                    '')
                                .toString()
                                .trim();
                            final activeHighlightQuery = isTypoCorrected &&
                                    (typoSuggestion ?? '').isNotEmpty
                                ? typoSuggestion!
                                : _submittedQuery;
                            final descMatchSnippet =
                                activeHighlightQuery.isNotEmpty &&
                                        description.isNotEmpty
                                    ? ItemSearchHighlighter.extractMatchSnippet(
                                        description,
                                        activeHighlightQuery,
                                        maxChars: 110,
                                      )
                                    : null;
                            final bool isPending =
                                AdminApprovalHelper.isPending(data);
                            final String pendingComment =
                                AdminApprovalHelper.getComment(data);

                            return Card(
                              elevation: 2,
                              margin: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: isPending
                                    ? BorderSide(
                                        color: Colors.amber.shade700,
                                        width: 1.4,
                                      )
                                    : BorderSide.none,
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => _showItemDetails(data, itemKey),
                                child: Padding(
                                  padding: const EdgeInsets.all(12.0),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      // Photo / Thumbnail
                                      _buildItemImage(
                                        photoUrl,
                                        width: 75,
                                        height: 75,
                                        radius: 10,
                                      ),
                                      const SizedBox(width: 14),
                                      // Content
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                if (isPending) ...[
                                                  AdminApprovalCardBadge(
                                                    comment: pendingComment,
                                                  ),
                                                  const SizedBox(width: 6),
                                                ],
                                                Expanded(
                                                  child: activeHighlightQuery
                                                          .isNotEmpty
                                                      ? RichText(
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          text: TextSpan(
                                                            style:
                                                                const TextStyle(
                                                              fontSize: 16,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                              color: Colors
                                                                  .black87,
                                                            ),
                                                            children: ItemSearchHighlighter
                                                                .buildHighlightedSpans(
                                                              name.isNotEmpty
                                                                  ? name
                                                                  : (sku.isNotEmpty
                                                                      ? sku
                                                                      : "Unnamed Item"),
                                                              activeHighlightQuery,
                                                              highlightColor:
                                                                  Colors.blue
                                                                      .shade900,
                                                              highlightBackground:
                                                                  Colors.amber
                                                                      .shade100,
                                                            ),
                                                          ),
                                                        )
                                                      : Text(
                                                          name.isNotEmpty
                                                              ? name
                                                              : (sku.isNotEmpty
                                                                  ? sku
                                                                  : "Unnamed Item"),
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 16,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                            color:
                                                                Colors.black87,
                                                          ),
                                                        ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            // Chips / tags
                                            Wrap(
                                              spacing: 6,
                                              runSpacing: 4,
                                              children: [
                                                if (qty.isNotEmpty) ...[
                                                  () {
                                                    final parsedQty =
                                                        int.tryParse(qty.trim());
                                                    final resSummary =
                                                        _reservationsByItem[
                                                            itemKey];
                                                    final reservedQty =
                                                        resSummary
                                                                ?.totalReservedQty ??
                                                            0;
                                                    if (parsedQty != null &&
                                                        reservedQty > 0) {
                                                      final avail =
                                                          StockReservationHelper
                                                              .effectiveAvailableQty(
                                                        dbQty: parsedQty,
                                                        reservedQty:
                                                            reservedQty,
                                                      );
                                                      return _badge(
                                                        "Qty: $avail",
                                                        avail > 0
                                                            ? Colors
                                                                .blueGrey[50]!
                                                            : Colors.red[50]!,
                                                        avail > 0
                                                            ? Colors
                                                                .blueGrey[900]!
                                                            : Colors.red[900]!,
                                                      );
                                                    }
                                                    return _badge(
                                                      "Qty: $qty",
                                                      Colors.blueGrey[50]!,
                                                      Colors.blueGrey[900]!,
                                                    );
                                                  }(),
                                                  if ((_reservationsByItem[
                                                                  itemKey]
                                                              ?.totalReservedQty ??
                                                          0) >
                                                      0)
                                                    _badge(
                                                      "Reserved: ${_reservationsByItem[itemKey]!.totalReservedQty}",
                                                      Colors.orange[50]!,
                                                      Colors.orange[900]!,
                                                    ),
                                                ],
                                                if (price.isNotEmpty)
                                                  _badge("Price: $price",
                                                      Colors.green[50]!,
                                                      Colors.green[900]!),
                                                if (workInPrice.isNotEmpty)
                                                  _badge("Work-in: $workInPrice",
                                                      Colors.amber[50]!,
                                                      Colors.amber[900]!),
                                                if (priorityPrice.isNotEmpty)
                                                  _badge("Priority: $priorityPrice",
                                                      Colors.deepOrange[50]!,
                                                      Colors.deepOrange[900]!),
                                                if (technicianPrice.isNotEmpty)
                                                  _badge("Tech: $technicianPrice",
                                                      Colors.indigo[50]!,
                                                      Colors.indigo[900]!),
                                                if (((data['numeric_sku'] ?? '')
                                                            .toString()
                                                            .trim()
                                                            .isNotEmpty
                                                        ? (data['numeric_sku'] ?? '')
                                                            .toString()
                                                            .trim()
                                                        : sku)
                                                    .isNotEmpty)
                                                  _badge(
                                                      "SKU: ${(data['numeric_sku'] ?? '').toString().trim().isNotEmpty ? (data['numeric_sku'] ?? '').toString().trim() : sku}",
                                                      Colors.blue[50]!,
                                                      Colors.blue[900]!),
                                                if (options.isNotEmpty)
                                                  _badge("Opt: $options",
                                                      Colors.teal[50]!,
                                                      Colors.teal[900]!),
                                                if (model.isNotEmpty)
                                                  _badge("Model: $model",
                                                      Colors.purple[50]!,
                                                      Colors.purple[900]!),
                                                if (ccCode.isNotEmpty)
                                                  _badge("CC: $ccCode",
                                                      Colors.cyan[50]!,
                                                      Colors.cyan[900]!),
                                                if (category.isNotEmpty)
                                                  _badge("Cat: $category",
                                                      Colors.orange[50]!,
                                                      Colors.orange[900]!),
                                              ],
                                            ),
                                            if (descMatchSnippet != null) ...[
                                              const SizedBox(height: 5),
                                              RichText(
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                text: TextSpan(
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: Colors.grey.shade700,
                                                    fontStyle: FontStyle.italic,
                                                  ),
                                                  children: ItemSearchHighlighter
                                                      .buildHighlightedSpans(
                                                    descMatchSnippet,
                                                    activeHighlightQuery,
                                                    highlightColor:
                                                        Colors.blue.shade900,
                                                    highlightBackground:
                                                        Colors.amber.shade100,
                                                  ),
                                                ),
                                              ),
                                            ],
                                            const SizedBox(height: 6),
                                            Row(
                                              children: [
                                                if (location.isNotEmpty)
                                                  Expanded(
                                                    child: Text(
                                                      "Loc: $location",
                                                      style: TextStyle(
                                                          fontSize: 12,
                                                          color: Colors.grey[600]),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                if (uom.isNotEmpty)
                                                  Text(
                                                    "UOM: $uom",
                                                    style: TextStyle(
                                                        fontSize: 12,
                                                        color: Colors.grey[600]),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      // Action: Quick Print Barcode + 3-dotted menu
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            icon: Icon(
                                              Icons.print_outlined,
                                              color: Colors.indigo.shade600,
                                              size: 20,
                                            ),
                                            tooltip: "Print Barcode",
                                            visualDensity: VisualDensity.compact,
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                            onPressed: () => _printBarcode(data, itemKey),
                                          ),
                                          PopupMenuButton<String>(
                                        icon: const Icon(
                                          Icons.more_vert,
                                          color: Colors.black54,
                                        ),
                                        tooltip: "Options",
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        onSelected: (value) {
                                          if (value == 'adjust_stock') {
                                            _showAdjustStockDialog(data, itemKey);
                                          } else if (value == 'edit') {
                                            _editItem(data, itemKey);
                                          } else if (value == 'clone') {
                                            _cloneItem(data);
                                          } else if (value == 'print_barcode') {
                                            _printBarcode(data, itemKey);
                                          } else if (value == 'delete') {
                                            _deleteItem(
                                              itemKey,
                                              name.isNotEmpty ? name : sku,
                                            );
                                          }
                                        },
                                        itemBuilder: (BuildContext context) => [
                                          const PopupMenuItem<String>(
                                            value: 'adjust_stock',
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.swap_vert_rounded,
                                                  color: Colors.green,
                                                  size: 20,
                                                ),
                                                SizedBox(width: 12),
                                                Text(
                                                  "Adjust Stock",
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const PopupMenuItem<String>(
                                            value: 'edit',
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.edit_outlined,
                                                  color: Colors.blueAccent,
                                                  size: 20,
                                                ),
                                                SizedBox(width: 12),
                                                Text(
                                                  "Edit",
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const PopupMenuItem<String>(
                                            value: 'clone',
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.copy_rounded,
                                                  color: Colors.teal,
                                                  size: 20,
                                                ),
                                                SizedBox(width: 12),
                                                Text(
                                                  "Clone",
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const PopupMenuItem<String>(
                                            value: 'print_barcode',
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.print_rounded,
                                                  color: Colors.indigoAccent,
                                                  size: 20,
                                                ),
                                                SizedBox(width: 12),
                                                Text(
                                                  "Print Barcode",
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const PopupMenuDivider(height: 1),
                                          const PopupMenuItem<String>(
                                            value: 'delete',
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.delete_outline,
                                                  color: Colors.redAccent,
                                                  size: 20,
                                                ),
                                                SizedBox(width: 12),
                                                Text(
                                                  "Delete",
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 14,
                                                    color: Colors.redAccent,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                          },
                        ),
                      ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyOrSearchPrompt() {
    if (_submittedQuery.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: ColorsRes.secondaryButton.withOpacity(0.18),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.search_rounded,
                    size: 42,
                    color: Colors.black87,
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  "Search Inventory",
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.black87,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _totalDbCount > 0
                      ? "$_totalDbCount items indexed in database.\nType to see suggestions, then tap a suggestion or press Search."
                      : "Type to see suggestions, then tap a suggestion or press Search.",
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey[600], fontSize: 13, height: 1.4),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Center(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 75,
                height: 75,
                decoration: BoxDecoration(
                  color: Colors.grey[100],
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.search_off_rounded, size: 40, color: Colors.grey[400]),
              ),
              const SizedBox(height: 16),
              Text(
                "No items match '$_submittedQuery'",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey[800],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                "Try checking the spelling or searching with a different keyword.",
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey[500], fontSize: 13),
              ),
              if (_totalDbCount > _items.length) ...[
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ColorsRes.buttonColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.cloud_download_outlined, size: 18),
                  label: Text("Load All from DB (${_items.length} of $_totalDbCount loaded)"),
                  onPressed: () => _manualRefreshFromFirebase(showToast: true),
                ),
              ],
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.black87,
                  side: BorderSide(color: Colors.grey[300]!),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.clear, size: 16),
                label: const Text("Clear Search"),
                onPressed: _clearSearch,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildItemImage(
    String photoUrl, {
    double? width,
    double? height,
    BoxFit fit = BoxFit.cover,
    double radius = 10,
  }) {
    final trimmed = photoUrl.trim();
    if (trimmed.isEmpty) {
      return _fallbackThumbnail(width: width, height: height, radius: radius);
    }

    Widget img;
    try {
      if (trimmed.startsWith('rtdb://') || trimmed.startsWith('firestore://')) {
        img = FutureBuilder<Uint8List?>(
          future: FirebaseImageHelper.getFirestoreImageBytes(trimmed),
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.done && snap.data != null) {
              return Image.memory(
                snap.data!,
                width: width,
                height: height,
                cacheWidth: 300,
                cacheHeight: 300,
                fit: fit,
                errorBuilder: (_, __, ___) =>
                    _fallbackThumbnail(width: width, height: height, radius: radius),
              );
            }
            return _fallbackThumbnail(width: width, height: height, radius: radius);
          },
        );
      } else if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        img = CachedNetworkImage(
          imageUrl: trimmed,
          width: width,
          height: height,
          fit: fit,
          memCacheWidth: 300,
          memCacheHeight: 300,
          placeholder: (_, __) =>
              _fallbackThumbnail(width: width, height: height, radius: radius),
          errorWidget: (_, __, ___) =>
              _fallbackThumbnail(width: width, height: height, radius: radius),
        );
      } else if (trimmed.length < 500 &&
          (trimmed.startsWith('/') ||
              trimmed.contains('app_flutter') ||
              trimmed.contains('cache') ||
              trimmed.endsWith('.jpg') ||
              trimmed.endsWith('.png') ||
              trimmed.endsWith('.jpeg'))) {
        final file = File(trimmed);
        if (file.existsSync()) {
          img = Image.file(
            file,
            width: width,
            height: height,
            cacheWidth: 300,
            cacheHeight: 300,
            fit: fit,
            errorBuilder: (_, __, ___) =>
                _fallbackThumbnail(width: width, height: height, radius: radius),
          );
        } else {
          img = _fallbackThumbnail(width: width, height: height, radius: radius);
        }
      } else {
        // Base64 encoded image (e.g. starts with /9j/ for JPEG)
        String clean = trimmed;
        if (clean.contains(',')) {
          clean = clean.split(',').last;
        }
        clean = clean.replaceAll(RegExp(r'\s+'), '');
        final bytes = base64Decode(clean);
        img = Image.memory(
          bytes,
          width: width,
          height: height,
          cacheWidth: 300,
          cacheHeight: 300,
          fit: fit,
          errorBuilder: (_, __, ___) =>
              _fallbackThumbnail(width: width, height: height, radius: radius),
        );
      }
    } catch (e) {
      // If base64 failed and it starts with '/', try as file as last resort
      try {
        if (trimmed.length < 500) {
          final file = File(trimmed);
          if (file.existsSync()) {
            return ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: Image.file(file, width: width, height: height, fit: fit),
            );
          }
        }
      } catch (_) {}
      img = _fallbackThumbnail(width: width, height: height, radius: radius);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: img,
    );
  }

  Widget _fallbackThumbnail({double? width = 75, double? height = 75, double radius = 10}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Colors.grey[200],
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(
        Icons.inventory_2_outlined,
        color: Colors.grey[500],
        size: (width != null && width > 100) ? 50 : 34,
      ),
    );
  }

  Widget _badge(String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

class _DashStockAdjustResult {
  final StockMovementResult movement;
  final bool isStockIn;
  final int enteredQty;
  final bool needAdminApproval;
  final String adminApprovalComment;

  const _DashStockAdjustResult({
    required this.movement,
    required this.isStockIn,
    required this.enteredQty,
    this.needAdminApproval = false,
    this.adminApprovalComment = '',
  });
}

class _DashQuickStockAdjustSheet extends StatefulWidget {
  final Map data;
  final String itemKey;
  final String name;
  final String sku;
  final String category;
  final String model;
  final String initialLocation;
  final int currentQty;
  final String currentUserName;

  const _DashQuickStockAdjustSheet({
    required this.data,
    required this.itemKey,
    required this.name,
    required this.sku,
    required this.category,
    required this.model,
    required this.initialLocation,
    required this.currentQty,
    required this.currentUserName,
  });

  @override
  State<_DashQuickStockAdjustSheet> createState() =>
      _DashQuickStockAdjustSheetState();
}

class _DashQuickStockAdjustSheetState
    extends State<_DashQuickStockAdjustSheet> {
  bool _isStockIn = true;
  bool _isSubmitting = false;

  late final TextEditingController _qtyController;
  late final TextEditingController _reasonController;
  late final TextEditingController _locationController;

  late int _liveDbQty;
  final String _reservationSessionId = StockReservationHelper.createSessionId();
  StockReservationSummary _otherReservations = StockReservationSummary.empty;
  int _myReservedQty = 0;
  bool _hasReservedInSession = false;
  bool _reservationCommitted = false;
  String? _reservationError;
  Timer? _reserveDebounce;
  Timer? _reservationHeartbeat;
  int _reserveSeq = 0;
  StreamSubscription<DatabaseEvent>? _itemSub;
  StreamSubscription<StockReservationSummary>? _reservationSub;

  int get _availableForMe => StockReservationHelper.effectiveAvailableQty(
        dbQty: _liveDbQty,
        reservedQty: _otherReservations.otherReservedQty,
      );

  @override
  void initState() {
    super.initState();
    _liveDbQty = widget.currentQty;
    _qtyController = TextEditingController();
    _reasonController = TextEditingController();
    _locationController = TextEditingController(text: widget.initialLocation);

    if (widget.itemKey.trim().isNotEmpty) {
      _itemSub = FirebaseDatabase.instance
          .ref('vijaya_holding/items')
          .child(widget.itemKey)
          .onValue
          .listen((event) {
        if (!mounted) return;
        if (event.snapshot.value is Map) {
          final liveItem =
              Map<String, dynamic>.from(event.snapshot.value as Map);
          final liveQty = int.tryParse(
                (liveItem['quantity'] ?? liveItem['itemQuantity'] ?? '$_liveDbQty')
                    .toString(),
              ) ??
              _liveDbQty;
          if (liveQty != _liveDbQty) {
            setState(() => _liveDbQty = liveQty);
            _scheduleReservationSync();
          }
        }
      }, onError: (_) {});

      _reservationSub = StockReservationHelper.watchItemReservations(
        widget.itemKey,
        excludeSessionId: _reservationSessionId,
      ).listen((summary) {
        if (!mounted) return;
        setState(() {
          _otherReservations = summary;
          if (!_isStockIn) {
            final entered = int.tryParse(_qtyController.text.trim()) ?? 0;
            if (entered <= _availableForMe) {
              _reservationError = null;
            }
          }
        });
        if (!_isStockIn && !_isSubmitting) {
          final entered = int.tryParse(_qtyController.text.trim()) ?? 0;
          if (entered > _availableForMe && _myReservedQty > 0) {
            _scheduleReservationSync(immediate: true);
          }
        }
      }, onError: (_) {});

      _reservationHeartbeat = Timer.periodic(
        StockReservationHelper.heartbeatInterval,
        (_) {
          if (!mounted || _isSubmitting || _isStockIn) return;
          final entered = int.tryParse(_qtyController.text.trim()) ?? 0;
          if (entered > 0 && entered <= _availableForMe && _myReservedQty > 0) {
            unawaited(_syncReservationNow());
          }
        },
      );
    }
  }

  void _scheduleReservationSync({bool immediate = false}) {
    _reserveDebounce?.cancel();
    if (_isSubmitting || _reservationCommitted) return;

    final enteredQty = int.tryParse(_qtyController.text.trim()) ?? 0;
    final shouldHold =
        !_isStockIn && enteredQty > 0 && enteredQty <= _availableForMe;

    if (!shouldHold) {
      if (_myReservedQty > 0 || _hasReservedInSession) {
        _reserveSeq++;
        if (mounted && (_myReservedQty > 0 || _reservationError != null)) {
          setState(() {
            _myReservedQty = 0;
            _reservationError = null;
          });
        } else {
          _myReservedQty = 0;
        }
        _hasReservedInSession = false;
        unawaited(
          StockReservationHelper.releaseReservation(
            itemKey: widget.itemKey,
            sessionId: _reservationSessionId,
          ),
        );
      }
      return;
    }

    if (immediate) {
      unawaited(_syncReservationNow());
    } else {
      _reserveDebounce = Timer(
        const Duration(milliseconds: 160),
        () => unawaited(_syncReservationNow()),
      );
    }
  }

  Future<StockReservationResult?> _syncReservationNow() async {
    if (!mounted || _isSubmitting || _reservationCommitted) return null;
    final enteredQty = int.tryParse(_qtyController.text.trim()) ?? 0;
    if (_isStockIn || enteredQty <= 0) {
      if (_myReservedQty > 0 || _hasReservedInSession) {
        _hasReservedInSession = false;
        if (mounted) {
          setState(() {
            _myReservedQty = 0;
            _reservationError = null;
          });
        }
        await StockReservationHelper.releaseReservation(
          itemKey: widget.itemKey,
          sessionId: _reservationSessionId,
        );
      }
      return null;
    }

    final seq = ++_reserveSeq;
    final res = await StockReservationHelper.reserveQuantity(
      itemKey: widget.itemKey,
      sessionId: _reservationSessionId,
      requestedQty: enteredQty,
      liveDbQty: _liveDbQty,
      userName: widget.currentUserName,
      userId: StockLogHelper.getCurrentUserId(),
    );

    if (!mounted || seq != _reserveSeq) return res;

    setState(() {
      if (res.success) {
        _myReservedQty = res.reservedQty;
        if (res.reservedQty > 0) _hasReservedInSession = true;
        _reservationError = null;
      } else {
        _myReservedQty = 0;
        _reservationError = res.errorMessage;
      }
    });
    return res;
  }

  Future<void> _handleConfirm() async {
    final enteredQty = int.tryParse(_qtyController.text.trim()) ?? 0;
    final availableForMe = _availableForMe;
    final bool isNegative = !_isStockIn && (availableForMe - enteredQty) < 0;
    if (enteredQty <= 0 || isNegative || _isSubmitting) return;

    if (!_isStockIn && _myReservedQty != enteredQty) {
      final resCheck = await _syncReservationNow();
      if (!mounted) return;
      if (resCheck != null && !resCheck.success) {
        Fluttertoast.showToast(
          msg: resCheck.errorMessage ?? 'Insufficient available stock',
          backgroundColor: Colors.red.shade700,
          textColor: Colors.white,
          toastLength: Toast.LENGTH_LONG,
        );
        return;
      }
    }

    setState(() => _isSubmitting = true);

    final reason = _reasonController.text.trim().isNotEmpty
        ? _reasonController.text.trim()
        : (_isStockIn
            ? 'Stock Added via Quick Adjust'
            : 'Stock Taken via Quick Adjust');
    final finalLocation = _locationController.text.trim();

    final txRes = await StockLogHelper.applyStockMovement(
      itemKey: widget.itemKey,
      itemName: widget.name,
      sku: widget.sku,
      qty: enteredQty,
      isStockIn: _isStockIn,
      category: widget.category,
      model: widget.model,
      reason: reason,
      location: finalLocation,
      customUser: widget.currentUserName,
      needAdminApproval: false,
      adminApprovalComment: '',
      reservationSessionId: _isStockIn ? null : _reservationSessionId,
    );

    if (txRes.success && finalLocation.isNotEmpty) {
      SuggestionsHelper.instance.saveNewItemWords(location: finalLocation);
    }

    if (!mounted) return;

    if (!txRes.success) {
      setState(() => _isSubmitting = false);
      Fluttertoast.showToast(
        msg: txRes.errorMessage ?? "Could not update stock. Please try again.",
        backgroundColor: Colors.red.shade700,
        textColor: Colors.white,
        toastLength: Toast.LENGTH_LONG,
      );
      return;
    }

    _reservationCommitted = true;
    _myReservedQty = 0;

    Navigator.pop(
      context,
      _DashStockAdjustResult(
        movement: txRes,
        isStockIn: _isStockIn,
        enteredQty: enteredQty,
        needAdminApproval: false,
        adminApprovalComment: '',
      ),
    );
  }

  @override
  void dispose() {
    _reserveDebounce?.cancel();
    _reservationHeartbeat?.cancel();
    _itemSub?.cancel();
    _reservationSub?.cancel();
    if (!_reservationCommitted && (_myReservedQty > 0 || _hasReservedInSession)) {
      unawaited(
        StockReservationHelper.releaseReservation(
          itemKey: widget.itemKey,
          sessionId: _reservationSessionId,
        ),
      );
    }
    _qtyController.dispose();
    _reasonController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isPending = AdminApprovalHelper.isPending(widget.data);
    final enteredQty = int.tryParse(_qtyController.text.trim()) ?? 0;
    final availableForMe = _availableForMe;
    final displayBaseQty = _isStockIn ? _liveDbQty : availableForMe;
    final previewNewQty = _isStockIn
        ? (_liveDbQty + enteredQty)
        : (availableForMe - enteredQty);
    final bool isNegative = !_isStockIn && previewNewQty < 0;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 16,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            if (isPending)
              AdminApprovalPendingBanner.fromItem(
                widget.data,
                margin: const EdgeInsets.only(bottom: 14),
              ),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: (_isStockIn ? Colors.green : Colors.orange).shade50,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    _isStockIn
                        ? Icons.add_business_rounded
                        : Icons.outbox_rounded,
                    color: _isStockIn
                        ? Colors.green.shade800
                        : Colors.orange.shade800,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Adjust Stock Quantity",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                        ),
                      ),
                      Text(
                        widget.name.isNotEmpty ? widget.name : widget.sku,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.grey),
                  onPressed:
                      _isSubmitting ? null : () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Mode Switcher: (+) Stock In vs (-) Stock Out
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: _isSubmitting
                          ? null
                          : () {
                              setState(() => _isStockIn = true);
                              _scheduleReservationSync(immediate: true);
                            },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: _isStockIn
                              ? Colors.green.shade700
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_circle_outline,
                              size: 18,
                              color: _isStockIn
                                  ? Colors.white
                                  : Colors.grey.shade700,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              "Add Stock (+ IN)",
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: _isStockIn
                                    ? Colors.white
                                    : Colors.grey.shade700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: _isSubmitting
                          ? null
                          : () {
                              setState(() => _isStockIn = false);
                              _scheduleReservationSync(immediate: true);
                            },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: !_isStockIn
                              ? Colors.red.shade700
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.remove_circle_outline,
                              size: 18,
                              color: !_isStockIn
                                  ? Colors.white
                                  : Colors.grey.shade700,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              "Take Stock (- OUT)",
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: !_isStockIn
                                    ? Colors.white
                                    : Colors.grey.shade700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Stock Summary preview box
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isNegative ? Colors.red.shade50 : Colors.blue.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color:
                      isNegative ? Colors.red.shade300 : Colors.blue.shade200,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            !_isStockIn &&
                                    _otherReservations.hasOtherReservations
                                ? "Available Stock"
                                : "Current Stock",
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.black54,
                            ),
                          ),
                          Text(
                            "$displayBaseQty",
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      Icon(
                        Icons.arrow_forward_rounded,
                        color: Colors.grey.shade600,
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text(
                            "New Stock",
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.black54,
                            ),
                          ),
                          Text(
                            "$previewNewQty",
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: isNegative
                                  ? Colors.red.shade700
                                  : (_isStockIn
                                      ? Colors.green.shade800
                                      : Colors.orange.shade900),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (_otherReservations.hasOtherReservations) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.orange.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.orange.shade300),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.lock_clock_outlined,
                            size: 14,
                            color: Colors.orange.shade900,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'DB Stock: $_liveDbQty • ${_otherReservations.otherReservedQty} reserved by ${_otherReservations.reservedByLabel}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.orange.shade900,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (!_isStockIn && _myReservedQty > 0) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.teal.shade200),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.check_circle_outline_rounded,
                            size: 14,
                            color: Colors.teal.shade800,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Reserved for you: $_myReservedQty (confirm to deduct from DB)',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.teal.shade900,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),

            if (isNegative) ...[
              const SizedBox(height: 6),
              Text(
                _otherReservations.hasOtherReservations
                    ? "Cannot deduct more than available stock ($availableForMe — ${_otherReservations.otherReservedQty} reserved by ${_otherReservations.reservedByLabel})!"
                    : "Cannot deduct more than available stock ($availableForMe)!",
                style: TextStyle(
                  color: Colors.red.shade800,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ] else if (_reservationError != null &&
                _reservationError!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                _reservationError!,
                style: TextStyle(
                  color: Colors.orange.shade900,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],

            const SizedBox(height: 16),

            // Quantity input
            TextField(
              controller: _qtyController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              autofocus: true,
              enabled: !_isSubmitting,
              onChanged: (_) {
                setState(() {});
                _scheduleReservationSync();
              },
              decoration: InputDecoration(
                labelText: _isStockIn
                    ? "Quantity to Add (+)"
                    : "Quantity to Take (-)",
                hintText: "Enter number of units",
                prefixIcon: Icon(
                  _isStockIn ? Icons.add : Icons.remove,
                  color: _isStockIn ? Colors.green : Colors.red,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Reason input
            TextField(
              controller: _reasonController,
              enabled: !_isSubmitting,
              decoration: InputDecoration(
                labelText: "Reason / Purpose (හේතුව)",
                hintText: _isStockIn
                    ? "e.g. Received shipment, Returned"
                    : "e.g. Issued to job, Customer sale",
                prefixIcon: const Icon(
                  Icons.note_alt_outlined,
                  color: Colors.black54,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Location input
            TextField(
              controller: _locationController,
              enabled: !_isSubmitting,
              decoration: InputDecoration(
                labelText: "Location (ස්ථානය)",
                hintText: _isStockIn
                    ? "e.g. Main Store, Rack A1"
                    : "e.g. Workshop, Branch, Counter",
                prefixIcon: const Icon(
                  Icons.location_on_outlined,
                  color: Colors.black54,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
            ),

            const SizedBox(height: 8),

            // User tag
            Row(
              children: [
                Icon(
                  Icons.person_outline,
                  size: 16,
                  color: Colors.grey.shade600,
                ),
                const SizedBox(width: 4),
                Text(
                  "Logged by: ${widget.currentUserName}",
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 20),

            // Confirm button
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      _isStockIn ? Colors.green.shade700 : Colors.red.shade700,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: (enteredQty <= 0 || isNegative || _isSubmitting)
                    ? null
                    : _handleConfirm,
                child: _isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        _isStockIn
                            ? "Confirm Stock In (+ $enteredQty)"
                            : "Confirm Stock Out (- $enteredQty)",
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

