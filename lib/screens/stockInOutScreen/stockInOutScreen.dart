import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qfix_nitmo_new/helper/ColorsRes.dart';
import 'package:qfix_nitmo_new/helper/firebase_auth_helper.dart';
import 'package:qfix_nitmo_new/helper/firebase_storage_helper.dart';
import 'package:qfix_nitmo_new/helper/item_search_helper.dart';
import 'package:qfix_nitmo_new/helper/items_storage_helper.dart';
import 'package:qfix_nitmo_new/helper/numeric_sku_helper.dart';
import 'package:qfix_nitmo_new/helper/stock_log_helper.dart';
import 'package:qfix_nitmo_new/helper/suggestions_helper.dart';
import 'package:qfix_nitmo_new/helper/admin_approval_helper.dart';

enum StockMoveMode { stockIn, stockOut }

class StockInOutScreen extends StatefulWidget {
  static const String routeName = '/stock-in-out';

  final StockMoveMode initialMode;

  const StockInOutScreen({
    super.key,
    this.initialMode = StockMoveMode.stockIn,
  });

  @override
  State<StockInOutScreen> createState() => _StockInOutScreenState();
}

class _StockInOutScreenState extends State<StockInOutScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late StockMoveMode _defaultSheetMode;
  bool _didInitRouteArgs = false;
  Map<String, dynamic>? _initialTargetItem;
  String? _initialTargetItemKey;
  bool _autoOpenInitialSheet = false;
  bool _didTriggerInitialSheet = false;
  String? _redirectNotice;

  // Inventory items (cached + synced)
  List<Map<String, dynamic>> _allItems = [];
  bool _isLoadingItems = true;
  bool _isSyncingItems = false;

  // Google-style Search
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ItemSearchIndex _searchIndex = ItemSearchIndex();
  Timer? _suggestionDebounce;
  List<IndexedInventoryItem> _suggestions = const [];
  List<String> _categorySuggestions = const [];
  List<Map<String, dynamic>> _searchResults = const [];
  String? _typoSuggestion;
  bool _isTypoCorrected = false;
  String _typingQuery = '';
  String _submittedQuery = '';
  bool _showSuggestions = false;
  bool _isSearchFocused = false;

  // History tab state
  List<Map<String, dynamic>> _logs = [];
  bool _isLoadingLogs = true;
  String _historyFilter = 'ALL'; // ALL, STOCK_IN, STOCK_OUT
  bool _todayOnly = false;
  final TextEditingController _historySearchController = TextEditingController();
  Timer? _historySearchDebounce;
  String _historyQuery = '';

  static const List<String> _stockInPresets = [
    'Supplier Delivery',
    'Customer Return',
    'Branch Transfer In',
    'Stock Audit (+)',
  ];

  static const List<String> _stockOutPresets = [
    'Job Issue',
    'Customer Sale',
    'Technician Use',
    'Damaged / Defective',
    'Branch Transfer Out',
  ];

  @override
  void initState() {
    super.initState();
    _defaultSheetMode = widget.initialMode;
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index == 1 && !_tabController.indexIsChanging) {
        _loadStockLogs();
      }
    });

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

    _loadInventoryItems();
    _loadStockLogs();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInitRouteArgs) return;
    _didInitRouteArgs = true;
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is StockMoveMode) {
      _defaultSheetMode = args;
    } else if (args is String) {
      final upper = args.toUpperCase();
      if (upper == 'OUT' || upper == 'STOCK_OUT') {
        _defaultSheetMode = StockMoveMode.stockOut;
      } else if (upper == 'IN' || upper == 'STOCK_IN') {
        _defaultSheetMode = StockMoveMode.stockIn;
      }
    } else if (args is Map) {
      final modeArg = args['mode'];
      if (modeArg is StockMoveMode) {
        _defaultSheetMode = modeArg;
      } else if (modeArg is String) {
        final upper = modeArg.toUpperCase();
        if (upper == 'OUT' || upper == 'STOCK_OUT') {
          _defaultSheetMode = StockMoveMode.stockOut;
        } else if (upper == 'IN' || upper == 'STOCK_IN') {
          _defaultSheetMode = StockMoveMode.stockIn;
        }
      }

      final rawItem = args['item'];
      if (rawItem is Map) {
        _initialTargetItem = Map<String, dynamic>.from(rawItem);
      }
      final rawKey = args['itemKey']?.toString().trim() ?? '';
      if (rawKey.isNotEmpty) {
        _initialTargetItemKey = rawKey;
      } else if (_initialTargetItem != null) {
        final resolved = _resolveItemKey(_initialTargetItem!);
        if (resolved.isNotEmpty) _initialTargetItemKey = resolved;
      }

      _autoOpenInitialSheet = args['autoOpenSheet'] == true;
      final noticeArg = args['redirectNotice']?.toString().trim() ?? '';
      if (noticeArg.isNotEmpty) {
        _redirectNotice = noticeArg;
      }

      String initialQuery = args['searchQuery']?.toString().trim() ?? '';
      if (initialQuery.isEmpty && _initialTargetItem != null) {
        final numericSku =
            (_initialTargetItem!['numeric_sku'] ?? '').toString().trim();
        final sku = numericSku.isNotEmpty
            ? numericSku
            : (_initialTargetItem!['sku'] ??
                    _initialTargetItem!['item_code'] ??
                    '')
                .toString()
                .trim();
        final name = (_initialTargetItem!['item_name'] ??
                _initialTargetItem!['itemName'] ??
                _initialTargetItem!['name'] ??
                '')
            .toString()
            .trim();
        initialQuery = sku.isNotEmpty ? sku : name;
      }

      if (initialQuery.isNotEmpty) {
        _searchController.text = initialQuery;
        _typingQuery = initialQuery;
        _submittedQuery = initialQuery;
      }
      if (_initialTargetItem != null && _searchResults.isEmpty) {
        _searchResults = [_initialTargetItem!];
      }

      if (!_isLoadingItems || _allItems.isNotEmpty) {
        _tryApplyInitialItem();
      }
    }
  }

  void _showErrorSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13.5,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: Colors.red.shade700,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        showCloseIcon: true,
        closeIconColor: Colors.white,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _tryApplyInitialItem() {
    if (!mounted) return;
    if (_initialTargetItem == null &&
        (_initialTargetItemKey == null || _initialTargetItemKey!.isEmpty)) {
      return;
    }

    Map<String, dynamic>? targetItem;
    if (_initialTargetItemKey != null && _initialTargetItemKey!.isNotEmpty) {
      final idx = _allItems
          .indexWhere((it) => _resolveItemKey(it) == _initialTargetItemKey);
      if (idx != -1) {
        targetItem = _allItems[idx];
      }
    }
    targetItem ??= _initialTargetItem;

    if (targetItem != null && _submittedQuery.isNotEmpty) {
      final List<Map<String, dynamic>> nextResults;
      if (_allItems.isNotEmpty) {
        final res = _searchIndex.search(
          _submittedQuery,
          allowTypoCorrection: true,
          prioritizeKey: _initialTargetItemKey,
          maxResults: 60,
        );
        nextResults = List<Map<String, dynamic>>.from(res.items);
        final tKey = _resolveItemKey(targetItem);
        if (tKey.isNotEmpty &&
            !nextResults.any((it) => _resolveItemKey(it) == tKey)) {
          nextResults.insert(0, targetItem);
        }
      } else {
        nextResults = [targetItem];
      }
      setState(() {
        _searchResults = nextResults;
        _showSuggestions = false;
      });
    }

    if (_autoOpenInitialSheet && !_didTriggerInitialSheet && targetItem != null) {
      _didTriggerInitialSheet = true;
      final itemToOpen = targetItem;
      final noticeToShow = _redirectNotice;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _openItemStockBottomSheet(itemToOpen, infoNotice: noticeToShow);
      });
    }
  }

  @override
  void dispose() {
    _suggestionDebounce?.cancel();
    _historySearchDebounce?.cancel();
    _tabController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _historySearchController.dispose();
    super.dispose();
  }

  Future<void> _loadInventoryItems({bool forceRemote = false}) async {
    if (!forceRemote) {
      final cached = await ItemsStorageHelper.instance.getItems();
      if (cached.isNotEmpty && mounted) {
        setState(() {
          _allItems = cached;
          _isLoadingItems = false;
          _rebuildSearchIndex();
        });
        _tryApplyInitialItem();
      }
    }

    if (forceRemote || _allItems.isEmpty) {
      await _syncItemsFromFirebase(showToast: forceRemote);
      _tryApplyInitialItem();
    }
  }

  Future<void> _syncItemsFromFirebase({bool showToast = false}) async {
    if (_isSyncingItems) return;
    if (mounted) {
      setState(() {
        _isSyncingItems = true;
      });
    }

    try {
      final resp = await FirebaseAuthHelper.rtdbGet(
        '/vijaya_holding/items.json',
        timeout: const Duration(seconds: 12),
      );
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map) {
          final List<Map<String, dynamic>> fetched = [];
          decoded.forEach((k, v) {
            if (v is Map) {
              final item = Map<String, dynamic>.from(v);
              item['_key'] = k.toString();
              item['photo_url'] = (item['photo_url'] ?? '').toString();
              fetched.add(item);
            }
          });

          // Sort most recently updated/created first
          fetched.sort((a, b) {
            final bTime = _parseTime(b['updated_at'] ?? b['timestamp'] ?? b['created_at']);
            final aTime = _parseTime(a['updated_at'] ?? a['timestamp'] ?? a['created_at']);
            return bTime.compareTo(aTime);
          });

          if (fetched.isNotEmpty) {
            await ItemsStorageHelper.instance.setItems(fetched);
            if (mounted) {
              setState(() {
                _allItems = fetched;
                _rebuildSearchIndex();
              });
            }
            if (showToast) {
              Fluttertoast.showToast(
                msg: 'Synced ${fetched.length} items',
                backgroundColor: Colors.green.shade700,
                textColor: Colors.white,
              );
            }
          }
        }
      }
    } catch (_) {
      if (showToast) {
        _showErrorSnackBar(
          'Could not sync latest items from server. Showing cached data.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingItems = false;
          _isSyncingItems = false;
        });
      }
    }
  }

  num _parseTime(dynamic raw) {
    if (raw is num) return raw;
    if (raw is String) return num.tryParse(raw) ?? 0;
    return 0;
  }

  Future<void> _loadStockLogs() async {
    if (mounted) {
      setState(() => _isLoadingLogs = true);
    }
    final logs = await StockLogHelper.getRecentStockLogs(limit: 200);
    if (mounted) {
      setState(() {
        _logs = logs;
        _isLoadingLogs = false;
      });
    }
  }

  String _resolveItemKey(Map<String, dynamic> item) {
    return (item['_key'] ?? item['timestamp'] ?? '').toString().trim();
  }

  void _rebuildSearchIndex() {
    _searchIndex.rebuild(_allItems);
    if (_submittedQuery.isNotEmpty) {
      final res = _searchIndex.search(
        _submittedQuery,
        allowTypoCorrection: true,
        maxResults: 60,
      );
      _searchResults = res.items;
      _typoSuggestion = res.typoSuggestion;
      _isTypoCorrected = res.isTypoCorrected;
    }
    if (_showSuggestions && _typingQuery.trim().isNotEmpty) {
      _suggestions = _searchIndex.getSuggestions(_typingQuery, limit: 8);
      _categorySuggestions =
          _searchIndex.getCategorySuggestions(_typingQuery, limit: 2);
    }
  }

  /// Google-style typing handler: only computes up to 8 lightweight text
  /// suggestions after a 150ms debounce. Does not reload item cards or photos.
  void _onSearchChanged(String val) {
    final trimmed = val.trim();
    _suggestionDebounce?.cancel();

    if (trimmed.isEmpty) {
      setState(() {
        _typingQuery = '';
        _submittedQuery = '';
        _suggestions = const [];
        _categorySuggestions = const [];
        _searchResults = const [];
        _typoSuggestion = null;
        _isTypoCorrected = false;
        _showSuggestions = false;
      });
      return;
    }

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

  /// Executes the full search (cards + photos + typo correction) ONLY on submit.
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
      prioritizeKey: prioritizeKey,
      maxResults: 60,
    );

    setState(() {
      _typingQuery = trimmed;
      _submittedQuery = trimmed;
      _showSuggestions = false;
      _searchResults = res.items;
      _typoSuggestion = res.typoSuggestion;
      _isTypoCorrected = res.isTypoCorrected;
    });
  }

  void _selectSuggestion(IndexedInventoryItem entry) {
    _submitSearch(entry.displayTitle, prioritizeKey: entry.key);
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
      _typingQuery = '';
      _submittedQuery = '';
      _suggestions = const [];
      _categorySuggestions = const [];
      _searchResults = const [];
      _typoSuggestion = null;
      _isTypoCorrected = false;
      _showSuggestions = false;
    });
  }

  void _onHistorySearchChanged(String val) {
    _historySearchDebounce?.cancel();
    if (val.trim().isEmpty) {
      setState(() => _historyQuery = '');
      return;
    }
    _historySearchDebounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      setState(() => _historyQuery = val);
    });
  }

  Future<Map<String, dynamic>?> _findItemByBarcode(String rawCode) async {
    final code = rawCode.trim();
    if (code.isEmpty) return null;
    final lower = code.toLowerCase();

    // 1. Check locally cached items across latest numeric_sku, sku, item_code,
    //    _key, AND all previous SKUs preserved in sku_history.
    for (final item in _allItems) {
      if (NumericSkuHelper.matchesAnySku(item, code) ||
          _resolveItemKey(item).toLowerCase() == lower) {
        return item;
      }
    }

    // 2. O(1) lookup via 1-to-1 sku_registry (finds item even when scanning an old SKU)
    try {
      final reservedItemKey = await NumericSkuHelper.lookupItemKeyBySku(code);
      if (reservedItemKey != null && reservedItemKey.isNotEmpty) {
        final localHit = _allItems.where(
          (it) => _resolveItemKey(it) == reservedItemKey,
        );
        if (localHit.isNotEmpty) {
          return localHit.first;
        }
        final resp = await FirebaseAuthHelper.rtdbGet(
          '/vijaya_holding/items/$reservedItemKey.json',
          timeout: const Duration(seconds: 6),
        );
        if (resp.statusCode == 200 && resp.body.trim() != 'null') {
          final decoded = jsonDecode(resp.body);
          if (decoded is Map) {
            final item = Map<String, dynamic>.from(decoded);
            item['_key'] = reservedItemKey;
            return item;
          }
        }
      }
    } catch (_) {}

    // 3. Fallback query for older items not yet registered in sku_registry
    for (final field in const ['numeric_sku', 'sku']) {
      try {
        final snap = await FirebaseDatabase.instance
            .ref('vijaya_holding/items')
            .orderByChild(field)
            .equalTo(code)
            .once();
        final val = snap.snapshot.value;
        if (val is Map && val.isNotEmpty) {
          final firstEntry = val.entries.first;
          if (firstEntry.value is Map) {
            final item = Map<String, dynamic>.from(firstEntry.value as Map);
            item['_key'] = firstEntry.key.toString();
            return item;
          }
        }
      } catch (_) {}
    }

    return null;
  }

  Future<void> _openBarcodeScanner() async {
    final scannedCode = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _StockBarcodeScannerSheet(),
    );

    if (scannedCode == null || scannedCode.trim().isEmpty || !mounted) return;

    final found = await _findItemByBarcode(scannedCode);
    if (!mounted) return;

    if (found != null) {
      HapticFeedback.mediumImpact();
      final latestSku = NumericSkuHelper.extractLatestSku(found);
      final scannedTrimmed = scannedCode.trim();
      final matchedOldSku = latestSku.isNotEmpty &&
          scannedTrimmed.toLowerCase() != latestSku.toLowerCase() &&
          NumericSkuHelper.extractPreviousSkus(found).any(
            (s) => s.toLowerCase() == scannedTrimmed.toLowerCase(),
          );
      await _openItemStockBottomSheet(
        found,
        infoNotice: matchedOldSku
            ? 'Matched via previous SKU $scannedTrimmed • Latest SKU: $latestSku'
            : null,
      );
    } else {
      _showErrorSnackBar(
        'No item found for "$scannedCode". Please check the barcode or SKU and try again.',
      );
    }
  }

  /// Opens the bottom sheet for a selected item:
  /// - Type item count directly
  /// - Optional Reason
  /// - Stock IN / Stock OUT toggle at the bottom of the sheet
  /// - Proceeds to Confirmation Dialog before saving
  Future<void> _openItemStockBottomSheet(
    Map<String, dynamic> item, {
    String? infoNotice,
  }) async {
    final itemKey = _resolveItemKey(item);
    if (itemKey.isEmpty) {
      _showErrorSnackBar(
        'Unable to adjust stock: invalid item record. Please refresh and try again.',
      );
      return;
    }

    final name = (item['item_name'] ?? item['itemName'] ?? item['name'] ?? 'Item')
        .toString()
        .trim();
    final numericSku = (item['numeric_sku'] ?? '').toString().trim();
    final legacySku = (item['sku'] ?? item['item_code'] ?? '').toString().trim();
    final sku = numericSku.isNotEmpty ? numericSku : legacySku;
    final category = (item['category'] ?? '').toString().trim();
    final model = (item['model'] ?? '').toString().trim();
    final photoUrl = (item['photo_url'] ?? '').toString().trim();
    final itemLocation = (item['location'] ?? '').toString().trim();
    final currentQty =
        int.tryParse((item['quantity'] ?? item['itemQuantity'] ?? '0').toString()) ??
            0;
    final currentUser = StockLogHelper.getCurrentUserName();

    final locSet = <String>{
      if (itemLocation.isNotEmpty) itemLocation,
      ...SuggestionsHelper.instance.locationSuggestions,
    };
    for (final it in _allItems) {
      final l = (it['location'] ?? '').toString().trim();
      if (l.isNotEmpty) locSet.add(l);
      if (locSet.length >= 20) break;
    }

    final isApprovalPending = AdminApprovalHelper.isPending(item);
    final pendingApprovalComment = AdminApprovalHelper.getComment(item);
    final pendingApprovalRequestedBy = AdminApprovalHelper.getRequestedBy(item);

    final updateResult = await showModalBottomSheet<_ItemStockUpdateResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ItemStockBottomSheet(
        itemKey: itemKey,
        name: name,
        sku: sku,
        category: category,
        model: model,
        photoUrl: photoUrl,
        initialLocation: itemLocation,
        locationSuggestions: locSet.toList(),
        currentQty: currentQty,
        currentUser: currentUser,
        initialIsStockIn: _defaultSheetMode == StockMoveMode.stockIn,
        stockInPresets: _stockInPresets,
        stockOutPresets: _stockOutPresets,
        isAdminApprovalPending: isApprovalPending,
        pendingApprovalComment: pendingApprovalComment,
        pendingApprovalRequestedBy: pendingApprovalRequestedBy,
        infoNotice: infoNotice,
      ),
    );

    if (updateResult == null || !mounted) return;

    final res = updateResult.movement;
    final idx = _allItems.indexWhere((it) => _resolveItemKey(it) == itemKey);
    if (idx != -1) {
      _allItems[idx]['quantity'] = res.newQty.toString();
      _allItems[idx]['itemQuantity'] = res.newQty;
      _allItems[idx]['updated_at'] = DateTime.now().millisecondsSinceEpoch;
      _allItems[idx]['updated_by'] = updateResult.updatedBy;
      if (updateResult.needAdminApproval) {
        _allItems[idx].addAll(
          AdminApprovalHelper.buildFlagPayload(
            comment: updateResult.adminApprovalComment,
            requestedBy: updateResult.updatedBy,
          ),
        );
      }
      await ItemsStorageHelper.instance.setItems(_allItems);
    }

    if (!mounted) return;
    setState(() {
      _defaultSheetMode = updateResult.isStockIn
          ? StockMoveMode.stockIn
          : StockMoveMode.stockOut;
      _rebuildSearchIndex();
    });
    _loadStockLogs();

    final accent =
        updateResult.isStockIn ? Colors.green.shade700 : Colors.red.shade700;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: accent,
        content: Text(
          updateResult.isStockIn
              ? '$name: ${res.previousQty} ➔ ${res.newQty} (+${updateResult.enteredQty} IN)'
              : '$name: ${res.previousQty} ➔ ${res.newQty} (-${updateResult.enteredQty} OUT)',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey.shade100,
      appBar: AppBar(
        backgroundColor: ColorsRes.appBarBG,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'STOCK IN / OUT',
          style: TextStyle(
            letterSpacing: 2,
            fontWeight: FontWeight.bold,
            fontSize: 17,
          ),
        ),
        centerTitle: true,
        actions: [
          if (_isSyncingItems)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.sync),
              tooltip: 'Sync Items & Logs',
              onPressed: () {
                _syncItemsFromFirebase(showToast: true);
                _loadStockLogs();
              },
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          indicatorWeight: 3,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
          tabs: const [
            Tab(
              icon: Icon(Icons.inventory_2_outlined, size: 20),
              text: 'Items',
            ),
            Tab(
              icon: Icon(Icons.history_rounded, size: 20),
              text: 'History',
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildItemsTab(),
          _buildHistoryTab(),
        ],
      ),
    );
  }

  Widget _buildItemsTab() {
    final bool showingSuggestions =
        _showSuggestions && _typingQuery.trim().isNotEmpty;
    final List<Map<String, dynamic>> displayedItems = _submittedQuery.isNotEmpty
        ? _searchResults
        : _allItems.take(60).toList();

    return Column(
      children: [
        if (_redirectNotice != null && _redirectNotice!.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.info_outline_rounded,
                    color: Colors.amber.shade900,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _redirectNotice!,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.amber.shade900,
                      height: 1.35,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: Colors.amber.shade900,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  tooltip: 'Dismiss message',
                  onPressed: () => setState(() => _redirectNotice = null),
                ),
              ],
            ),
          ),

        // Keyed Google-style Search + Barcode Scanner Bar
        Container(
          key: const ValueKey('stock_search_bar_container'),
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                key: const ValueKey('stock_search_expanded'),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  decoration: BoxDecoration(
                    color:
                        _isSearchFocused ? Colors.white : Colors.grey.shade100,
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
                    key: const ValueKey('stock_search_textfield'),
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    showCursor: true,
                    cursorColor: Colors.blue.shade700,
                    cursorWidth: 2.2,
                    textInputAction: TextInputAction.search,
                    onChanged: _onSearchChanged,
                    onSubmitted: _submitSearch,
                    decoration: InputDecoration(
                      hintText: 'Search Name, Category, Model, SKU...',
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
                              : Colors.grey.shade700,
                        ),
                        tooltip:
                            showingSuggestions ? 'Close suggestions' : 'Search',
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
                      prefixIconConstraints: const BoxConstraints(minWidth: 42),
                      suffixIcon: (_typingQuery.isNotEmpty ||
                              _submittedQuery.isNotEmpty)
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.clear, size: 19),
                                  tooltip: 'Clear',
                                  onPressed: _clearSearch,
                                ),
                                if (_typingQuery.trim().isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: Material(
                                      color: ColorsRes.appBarBG,
                                      borderRadius: BorderRadius.circular(20),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(20),
                                        onTap: () =>
                                            _submitSearch(_typingQuery),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                              horizontal: 11, vertical: 7),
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
                      contentPadding: const EdgeInsets.symmetric(
                          vertical: 12, horizontal: 14),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
              ),
              Visibility(
                key: const ValueKey('stock_scan_button_visibility'),
                visible: !showingSuggestions,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 10),
                    Material(
                      color: ColorsRes.appBarBG,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: _openBarcodeScanner,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          child: Row(
                            children: [
                              Icon(Icons.qr_code_scanner_rounded,
                                  color: Colors.white, size: 22),
                              SizedBox(width: 5),
                              Text(
                                'Scan',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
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
            ],
          ),
        ),
        const Divider(height: 1),

        if (showingSuggestions)
          Expanded(
            child: GoogleStyleSuggestionsList(
              query: _typingQuery,
              suggestions: _suggestions,
              categorySuggestions: _categorySuggestions,
              showStockQty: true,
              onSuggestionTap: _selectSuggestion,
              onFillQueryTap: _fillSearchQuery,
              onCategoryTap: (cat) => _submitSearch(cat),
              onSubmitQuery: () => _submitSearch(_typingQuery),
            ),
          )
        else ...[
          // Results banner when search is submitted, or subtle helper banner otherwise
          if (_submittedQuery.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: _isTypoCorrected
                  ? Colors.amber.shade50
                  : Colors.blue.shade50,
              child: Row(
                children: [
                  Icon(
                    _isTypoCorrected ? Icons.spellcheck : Icons.search,
                    size: 16,
                    color: _isTypoCorrected
                        ? Colors.amber.shade900
                        : Colors.blue.shade700,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: RichText(
                      text: TextSpan(
                        style: TextStyle(
                          fontSize: 12,
                          color: _isTypoCorrected
                              ? Colors.brown.shade900
                              : Colors.blue.shade800,
                        ),
                        children: [
                          TextSpan(
                            text:
                                'Found ${displayedItems.length} item${displayedItems.length == 1 ? '' : 's'} for ',
                          ),
                          TextSpan(
                            text:
                                "'${_isTypoCorrected ? _typoSuggestion : _submittedQuery}'",
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          if (_isTypoCorrected)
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
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _clearSearch,
                    child: Text(
                      'Clear',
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
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: Colors.grey.shade200,
              child: Row(
                children: [
                  Icon(Icons.touch_app_outlined,
                      size: 16, color: Colors.grey.shade700),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Tap any item or scan barcode to update Stock IN / OUT',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade700,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Text(
                    '${_allItems.length} items',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.grey.shade600,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),

          // Items List
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _syncItemsFromFirebase(showToast: true),
              child: _isLoadingItems && _allItems.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : displayedItems.isEmpty
                      ? ListView(
                          children: [
                            const SizedBox(height: 80),
                            Center(
                              child: Column(
                                children: [
                                  Icon(Icons.inventory_2_outlined,
                                      size: 48, color: Colors.grey.shade400),
                                  const SizedBox(height: 10),
                                  Text(
                                    _submittedQuery.isNotEmpty
                                        ? 'No items matched "$_submittedQuery"'
                                        : 'No items found',
                                    style: TextStyle(
                                      fontSize: 15,
                                      color: Colors.grey.shade600,
                                    ),
                                  ),
                                  if (_submittedQuery.isNotEmpty) ...[
                                    const SizedBox(height: 14),
                                    OutlinedButton.icon(
                                      icon: const Icon(Icons.clear, size: 16),
                                      label: const Text('Clear Search'),
                                      onPressed: _clearSearch,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
                        itemCount: displayedItems.length,
                        itemBuilder: (ctx, i) {
                          final item = displayedItems[i];
                          final name =
                              (item['item_name'] ?? item['itemName'] ?? 'Item')
                                  .toString()
                                  .trim();
                          final numericSku =
                              (item['numeric_sku'] ?? '').toString().trim();
                          final legacySku =
                              (item['sku'] ?? item['item_code'] ?? '')
                                  .toString()
                                  .trim();
                          final sku =
                              numericSku.isNotEmpty ? numericSku : legacySku;
                          final model = (item['model'] ?? '').toString().trim();
                          final category =
                              (item['category'] ?? '').toString().trim();
                          final photoUrl = (item['photo_url'] ?? '').toString().trim();
                          final qty = int.tryParse(
                                (item['quantity'] ?? item['itemQuantity'] ?? '0')
                                    .toString(),
                              ) ??
                              0;
                          final isPending = AdminApprovalHelper.isPending(item);
                          final pendingComment =
                              AdminApprovalHelper.getComment(item);

                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: isPending
                                    ? Colors.amber.shade600
                                    : Colors.grey.shade200,
                                width: isPending ? 1.3 : 1.0,
                              ),
                            ),
                            color: Colors.white,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => _openItemStockBottomSheet(item),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    _StockItemImage(
                                      photoUrl: photoUrl,
                                      size: 50,
                                      radius: 10,
                                    ),
                                    const SizedBox(width: 12),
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
                                                child: Text(
                                                  name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 14.5,
                                                    color: Colors.black87,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                              if (sku.isNotEmpty ||
                                                  model.isNotEmpty ||
                                                  category.isNotEmpty)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          top: 3),
                                                  child: Text(
                                                    [
                                                      if (sku.isNotEmpty)
                                                        'SKU: $sku',
                                                      if (model.isNotEmpty)
                                                        model,
                                                      if (category.isNotEmpty)
                                                        category,
                                                    ].join(' • '),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color:
                                                          Colors.grey.shade600,
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: qty > 0
                                                ? Colors.blue.shade50
                                                : Colors.red.shade50,
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                '$qty',
                                                style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.bold,
                                                  color: qty > 0
                                                      ? Colors.blue.shade800
                                                      : Colors.red.shade800,
                                                ),
                                              ),
                                              Text(
                                                'in stock',
                                                style: TextStyle(
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: qty > 0
                                                      ? Colors.blue.shade600
                                                      : Colors.red.shade600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          color: Colors.grey.shade400,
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
    );
  }

  Widget _buildHistoryTab() {
    final now = DateTime.now();

    bool isSameDay(DateTime dt) =>
        dt.year == now.year && dt.month == now.month && dt.day == now.day;

    DateTime? parseLogDate(Map<String, dynamic> log) {
      final raw = log['created_at'] ?? log['timestamp'];
      if (raw is num) {
        return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
      }
      if (raw is String) {
        final ms = int.tryParse(raw);
        if (ms != null) return DateTime.fromMillisecondsSinceEpoch(ms);
        return DateTime.tryParse(raw);
      }
      return null;
    }

    int todayInUnits = 0;
    int todayOutUnits = 0;
    int todayTxCount = 0;

    for (final log in _logs) {
      final dt = parseLogDate(log);
      if (dt != null && isSameDay(dt)) {
        todayTxCount++;
        final type = (log['type'] ?? '').toString().toUpperCase();
        final qty =
            int.tryParse((log['qty_changed'] ?? log['quantity'] ?? '0').toString()) ??
                0;
        if (type == 'STOCK_IN') {
          todayInUnits += qty;
        } else if (type == 'STOCK_OUT') {
          todayOutUnits += qty;
        }
      }
    }

    final q = _historyQuery.trim().toLowerCase();
    final filteredLogs = _logs.where((log) {
      final type = (log['type'] ?? '').toString().toUpperCase();
      if (_historyFilter != 'ALL' && type != _historyFilter) return false;
      if (_todayOnly) {
        final dt = parseLogDate(log);
        if (dt == null || !isSameDay(dt)) return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          log['item_name'],
          log['sku'],
          log['reference_no'],
          log['reason'],
          log['location'],
          log['user_name'],
          log['user'],
        ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        // Today's Summary Cards
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Row(
            children: [
              _summaryCard(
                label: 'Today IN',
                value: '+$todayInUnits',
                color: Colors.green.shade700,
                bg: Colors.green.shade50,
              ),
              const SizedBox(width: 8),
              _summaryCard(
                label: 'Today OUT',
                value: '-$todayOutUnits',
                color: Colors.red.shade700,
                bg: Colors.red.shade50,
              ),
              const SizedBox(width: 8),
              _summaryCard(
                label: 'Movements',
                value: '$todayTxCount',
                color: Colors.blue.shade800,
                bg: Colors.blue.shade50,
              ),
            ],
          ),
        ),

        // Search + Filter Chips
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: Column(
            children: [
              TextField(
                controller: _historySearchController,
                textInputAction: TextInputAction.search,
                onChanged: _onHistorySearchChanged,
                onSubmitted: (v) {
                  _historySearchDebounce?.cancel();
                  FocusScope.of(context).unfocus();
                  setState(() => _historyQuery = v);
                },
                decoration: InputDecoration(
                  hintText: 'Filter by item, SKU, reason, location, staff...',
                  hintStyle: TextStyle(fontSize: 13, color: Colors.grey.shade500),
                  prefixIcon: const Icon(Icons.search, size: 20, color: Colors.grey),
                  suffixIcon: (_historyQuery.isNotEmpty ||
                          _historySearchController.text.isNotEmpty)
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _historySearchDebounce?.cancel();
                            _historySearchController.clear();
                            FocusScope.of(context).unfocus();
                            setState(() => _historyQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: Colors.grey.shade100,
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(20),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _filterChip('All', _historyFilter == 'ALL',
                        () => setState(() => _historyFilter = 'ALL')),
                    const SizedBox(width: 6),
                    _filterChip(
                      'Stock IN (+)',
                      _historyFilter == 'STOCK_IN',
                      () => setState(() => _historyFilter = 'STOCK_IN'),
                      selectedColor: Colors.green.shade700,
                    ),
                    const SizedBox(width: 6),
                    _filterChip(
                      'Stock OUT (-)',
                      _historyFilter == 'STOCK_OUT',
                      () => setState(() => _historyFilter = 'STOCK_OUT'),
                      selectedColor: Colors.red.shade700,
                    ),
                    const SizedBox(width: 6),
                    FilterChip(
                      label: Text(
                        'Today Only',
                        style: TextStyle(
                          fontSize: 12,
                          color: _todayOnly ? Colors.white : Colors.black87,
                        ),
                      ),
                      selected: _todayOnly,
                      selectedColor: Colors.deepPurple.shade600,
                      checkmarkColor: Colors.white,
                      backgroundColor: Colors.grey.shade100,
                      onSelected: (val) => setState(() => _todayOnly = val),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Logs List
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadStockLogs,
            child: _isLoadingLogs
                ? const Center(child: CircularProgressIndicator())
                : filteredLogs.isEmpty
                    ? ListView(
                        children: [
                          const SizedBox(height: 80),
                          Center(
                            child: Column(
                              children: [
                                Icon(Icons.receipt_long_outlined,
                                    size: 48, color: Colors.grey.shade400),
                                const SizedBox(height: 10),
                                Text(
                                  'No stock movements found',
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
                        itemCount: filteredLogs.length,
                        itemBuilder: (ctx, i) {
                          final log = filteredLogs[i];
                          final type = (log['type'] ?? '').toString().toUpperCase();
                          final isIn = type == 'STOCK_IN';
                          final itemName = (log['item_name'] ?? 'Item').toString();
                          final sku = (log['sku'] ?? '').toString();
                          final prevQty = log['previous_qty'] ?? 0;
                          final newQty = log['new_qty'] ?? 0;
                          final qtyChanged =
                              log['qty_changed'] ?? log['quantity'] ?? 0;
                          final reason = (log['reason'] ?? '').toString();
                          final refNo = (log['reference_no'] ?? '').toString();
                          final location = (log['location'] ?? '').toString().trim();
                          final user =
                              (log['user_name'] ?? log['user'] ?? 'Staff').toString();
                          final dt = parseLogDate(log);
                          final dateStr = dt != null
                              ? DateFormat('dd MMM yyyy, hh:mm a').format(dt)
                              : '';

                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.grey.shade200),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: isIn
                                        ? Colors.green.shade50
                                        : Colors.red.shade50,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    isIn
                                        ? Icons.arrow_downward_rounded
                                        : Icons.arrow_upward_rounded,
                                    color: isIn
                                        ? Colors.green.shade700
                                        : Colors.red.shade700,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              itemName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 14,
                                              ),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isIn
                                                  ? Colors.green.shade700
                                                  : Colors.red.shade700,
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              '${isIn ? '+' : '-'}$qtyChanged',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 12.5,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            '$prevQty ➔ $newQty',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.grey.shade800,
                                            ),
                                          ),
                                          if (sku.isNotEmpty)
                                            Text(
                                              'SKU: $sku',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: Colors.grey.shade600,
                                              ),
                                            ),
                                          if (location.isNotEmpty)
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 1.5,
                                              ),
                                              decoration: BoxDecoration(
                                                color: Colors.indigo.shade50,
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.location_on_outlined,
                                                    size: 11,
                                                    color: Colors.indigo.shade700,
                                                  ),
                                                  const SizedBox(width: 2),
                                                  Text(
                                                    location,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight: FontWeight.w600,
                                                      color: Colors.indigo.shade800,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          if (refNo.isNotEmpty)
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 1,
                                              ),
                                              decoration: BoxDecoration(
                                                color: Colors.blue.shade50,
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                refNo,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: Colors.blue.shade800,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (reason.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 4),
                                          child: Text(
                                            reason,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey.shade700,
                                            ),
                                          ),
                                        ),
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          Icon(Icons.person_outline,
                                              size: 13, color: Colors.grey.shade500),
                                          const SizedBox(width: 3),
                                          Text(
                                            user,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.grey.shade600,
                                            ),
                                          ),
                                          const Spacer(),
                                          Text(
                                            dateStr,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.grey.shade500,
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
                        },
                      ),
          ),
        ),
      ],
    );
  }

  Widget _summaryCard({
    required String label,
    required String value,
    required Color color,
    required Color bg,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color.withValues(alpha: 0.85),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(
    String label,
    bool selected,
    VoidCallback onTap, {
    Color? selectedColor,
  }) {
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: selected ? Colors.white : Colors.black87,
        ),
      ),
      selected: selected,
      selectedColor: selectedColor ?? ColorsRes.appBarBG,
      backgroundColor: Colors.grey.shade100,
      onSelected: (_) => onTap(),
    );
  }
}

class _StockBarcodeScannerSheet extends StatefulWidget {
  const _StockBarcodeScannerSheet();

  @override
  State<_StockBarcodeScannerSheet> createState() =>
      _StockBarcodeScannerSheetState();
}

class _StockBarcodeScannerSheetState extends State<_StockBarcodeScannerSheet> {
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
    torchEnabled: false,
  );

  bool _torchOn = false;
  bool _hasPopped = false;

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }

  void _handleDetect(BarcodeCapture capture) {
    if (_hasPopped) return;
    final raw = capture.barcodes.isNotEmpty
        ? capture.barcodes.first.rawValue?.trim()
        : null;
    if (raw == null || raw.isEmpty) return;

    _hasPopped = true;
    Navigator.pop(context, raw);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.65,
      decoration: const BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.grey.shade900,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.qr_code_scanner_rounded,
                  color: Colors.white,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Scan Item Barcode / QR',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(
                    _torchOn ? Icons.flash_on : Icons.flash_off,
                    color: _torchOn ? Colors.amber : Colors.white70,
                  ),
                  onPressed: () async {
                    await _scannerController.toggleTorch();
                    setState(() => _torchOn = !_torchOn);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                MobileScanner(
                  controller: _scannerController,
                  onDetect: _handleDetect,
                ),
                Center(
                  child: Container(
                    width: 250,
                    height: 150,
                    decoration: BoxDecoration(
                      border: Border.all(color: ColorsRes.appBarBG, width: 3),
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemStockUpdateResult {
  final StockMovementResult movement;
  final bool isStockIn;
  final int enteredQty;
  final String updatedBy;
  final bool needAdminApproval;
  final String adminApprovalComment;

  const _ItemStockUpdateResult({
    required this.movement,
    required this.isStockIn,
    required this.enteredQty,
    required this.updatedBy,
    this.needAdminApproval = false,
    this.adminApprovalComment = '',
  });
}

class _ItemStockBottomSheet extends StatefulWidget {
  final String itemKey;
  final String name;
  final String sku;
  final String category;
  final String model;
  final String photoUrl;
  final String initialLocation;
  final List<String> locationSuggestions;
  final int currentQty;
  final String currentUser;
  final bool initialIsStockIn;
  final List<String> stockInPresets;
  final List<String> stockOutPresets;
  final bool isAdminApprovalPending;
  final String pendingApprovalComment;
  final String pendingApprovalRequestedBy;
  final String? infoNotice;

  const _ItemStockBottomSheet({
    required this.itemKey,
    required this.name,
    required this.sku,
    required this.category,
    required this.model,
    required this.photoUrl,
    required this.initialLocation,
    required this.locationSuggestions,
    required this.currentQty,
    required this.currentUser,
    required this.initialIsStockIn,
    required this.stockInPresets,
    required this.stockOutPresets,
    this.isAdminApprovalPending = false,
    this.pendingApprovalComment = '',
    this.pendingApprovalRequestedBy = '',
    this.infoNotice,
  });

  @override
  State<_ItemStockBottomSheet> createState() => _ItemStockBottomSheetState();
}

class _ItemStockBottomSheetState extends State<_ItemStockBottomSheet> {
  late bool _isStockIn;
  late final TextEditingController _qtyController;
  late final TextEditingController _reasonController;
  late final TextEditingController _locationController;
  late final TextEditingController _adminApprovalCommentController;
  bool _needAdminApproval = false;
  late bool _isAdminApprovalPending;
  late String _pendingApprovalComment;
  late String _pendingApprovalRequestedBy;
  String? _activeInfoNotice;
  String? _submitErrorMessage;
  StreamSubscription<DatabaseEvent>? _approvalFlagSub;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _isStockIn = widget.initialIsStockIn;
    _qtyController = TextEditingController();
    _reasonController = TextEditingController();
    _locationController = TextEditingController(text: widget.initialLocation);
    _adminApprovalCommentController = TextEditingController();
    _isAdminApprovalPending = widget.isAdminApprovalPending;
    _pendingApprovalComment = widget.pendingApprovalComment;
    _pendingApprovalRequestedBy = widget.pendingApprovalRequestedBy;
    final trimmedNotice = widget.infoNotice?.trim() ?? '';
    _activeInfoNotice = trimmedNotice.isNotEmpty ? trimmedNotice : null;

    if (widget.itemKey.trim().isNotEmpty) {
      _approvalFlagSub = FirebaseDatabase.instance
          .ref('vijaya_holding/items')
          .child(widget.itemKey)
          .onValue
          .listen((event) {
        if (!mounted) return;
        if (event.snapshot.value is Map) {
          final liveItem =
              Map<String, dynamic>.from(event.snapshot.value as Map);
          final livePending = AdminApprovalHelper.isPending(liveItem);
          final liveComment = AdminApprovalHelper.getComment(liveItem);
          final liveReqBy = AdminApprovalHelper.getRequestedBy(liveItem);
          if (livePending != _isAdminApprovalPending ||
              liveComment != _pendingApprovalComment ||
              liveReqBy != _pendingApprovalRequestedBy) {
            setState(() {
              _isAdminApprovalPending = livePending;
              _pendingApprovalComment = liveComment;
              _pendingApprovalRequestedBy = liveReqBy;
            });
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _approvalFlagSub?.cancel();
    _qtyController.dispose();
    _reasonController.dispose();
    _locationController.dispose();
    _adminApprovalCommentController.dispose();
    super.dispose();
  }

  Future<void> _handleProceed() async {
    final enteredQty = int.tryParse(_qtyController.text.trim()) ?? 0;
    final previewQty = _isStockIn
        ? (widget.currentQty + enteredQty)
        : (widget.currentQty - enteredQty);
    final bool isNegative = !_isStockIn && previewQty < 0;

    if (enteredQty <= 0 || isNegative || _isSubmitting) return;

    final Color accent =
        _isStockIn ? Colors.green.shade700 : Colors.red.shade700;
    final finalReason = _reasonController.text.trim().isNotEmpty
        ? _reasonController.text.trim()
        : (_isStockIn ? 'Stock Received (IN)' : 'Stock Issued (OUT)');
    final finalLocation = _locationController.text.trim();
    final finalApprovalComment = _adminApprovalCommentController.text.trim();

    // Unfocus keyboard cleanly before showing confirmation dialog
    FocusScope.of(context).unfocus();

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _isStockIn ? Colors.green.shade50 : Colors.red.shade50,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                _isStockIn
                    ? Icons.arrow_downward_rounded
                    : Icons.arrow_upward_rounded,
                color: accent,
                size: 24,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _isStockIn ? 'Confirm Stock IN' : 'Confirm Stock OUT',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.name,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: Colors.black87,
              ),
            ),
            if (widget.sku.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  'SKU: ${widget.sku}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _isStockIn ? Colors.green.shade50 : Colors.red.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color:
                      _isStockIn ? Colors.green.shade200 : Colors.red.shade200,
                ),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Action',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Colors.black54,
                        ),
                      ),
                      Text(
                        _isStockIn
                            ? 'STOCK IN (+$enteredQty)'
                            : 'STOCK OUT (-$enteredQty)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                          color: accent,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Stock Change',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Colors.black54,
                        ),
                      ),
                      Text(
                        '${widget.currentQty}  ➔  $previewQty',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: Colors.black87,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _confirmMetaRow('Reason', finalReason),
            if (finalLocation.isNotEmpty)
              _confirmMetaRow('Location', finalLocation),
            _confirmMetaRow('Staff', widget.currentUser),
            if (_needAdminApproval) ...[
              _confirmMetaRow('Approval', 'Need Admin Approval'),
              if (finalApprovalComment.isNotEmpty)
                _confirmMetaRow('Comment', finalApprovalComment),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text(
              'Confirm',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isSubmitting = true);

    final res = await StockLogHelper.applyStockMovement(
      itemKey: widget.itemKey,
      itemName: widget.name,
      sku: widget.sku,
      qty: enteredQty,
      isStockIn: _isStockIn,
      category: widget.category,
      model: widget.model,
      reason: finalReason,
      location: finalLocation,
      customUser: widget.currentUser,
      needAdminApproval: _needAdminApproval,
      adminApprovalComment: finalApprovalComment,
    );

    if (res.success && finalLocation.isNotEmpty) {
      SuggestionsHelper.instance.saveNewItemWords(location: finalLocation);
    }

    if (!mounted) return;

    if (!res.success) {
      setState(() {
        _isSubmitting = false;
        _submitErrorMessage = res.errorMessage?.trim().isNotEmpty == true
            ? res.errorMessage!.trim()
            : 'Stock update failed. Please check your internet connection and try again.';
      });
      return;
    }

    Navigator.pop(
      context,
      _ItemStockUpdateResult(
        movement: res,
        isStockIn: _isStockIn,
        enteredQty: enteredQty,
        updatedBy: widget.currentUser,
        needAdminApproval: _needAdminApproval,
        adminApprovalComment: finalApprovalComment,
      ),
    );
  }

  Widget _confirmMetaRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 62,
            child: Text(
              '$label:',
              style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final enteredQty = int.tryParse(_qtyController.text.trim()) ?? 0;
    final previewQty = _isStockIn
        ? (widget.currentQty + enteredQty)
        : (widget.currentQty - enteredQty);
    final bool isNegative = !_isStockIn && previewQty < 0;
    final Color accent =
        _isStockIn ? Colors.green.shade700 : Colors.red.shade700;
    final presets = _isStockIn ? widget.stockInPresets : widget.stockOutPresets;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 12,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Redirect notice banner (when navigated from Edit Item's read-only Quantity)
            if (_activeInfoNotice != null && _activeInfoNotice!.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.amber.shade300),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.info_outline_rounded,
                        color: Colors.amber.shade900,
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _activeInfoNotice!,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.amber.shade900,
                          height: 1.35,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: Colors.amber.shade900,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      tooltip: 'Dismiss message',
                      onPressed: () => setState(() => _activeInfoNotice = null),
                    ),
                  ],
                ),
              ),

            // Persistent submit error banner (never auto-hides quickly)
            if (_submitErrorMessage != null && _submitErrorMessage!.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.red.shade300),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.error_outline_rounded,
                        color: Colors.red.shade700,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _submitErrorMessage!,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.red.shade800,
                          height: 1.35,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: Colors.red.shade700,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      tooltip: 'Dismiss error',
                      onPressed: () =>
                          setState(() => _submitErrorMessage = null),
                    ),
                  ],
                ),
              ),

            // Admin Approval Pending banner at the very top when flagged
            if (_isAdminApprovalPending)
              AdminApprovalPendingBanner(
                comment: _pendingApprovalComment,
                requestedBy: _pendingApprovalRequestedBy,
                margin: const EdgeInsets.only(bottom: 14),
              ),

            // Item Header
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _StockItemImage(
                  photoUrl: widget.photoUrl,
                  size: 52,
                  radius: 12,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                        ),
                      ),
                      if (widget.sku.isNotEmpty || widget.model.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            [
                              if (widget.sku.isNotEmpty) 'SKU: ${widget.sku}',
                              if (widget.model.isNotEmpty) widget.model,
                            ].join(' • '),
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.grey),
                  onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                ),
              ],
            ),

            const SizedBox(height: 14),

            // Live Stock Preview Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: isNegative ? Colors.red.shade50 : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color:
                      isNegative ? Colors.red.shade300 : Colors.grey.shade300,
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Current Stock',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                      Text(
                        '${widget.currentQty}',
                        style: const TextStyle(
                          fontSize: 19,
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
                        'New Stock',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                      Text(
                        '$previewQty',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                          color: isNegative ? Colors.red.shade700 : accent,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            if (isNegative) ...[
              const SizedBox(height: 6),
              Text(
                'Available stock is only ${widget.currentQty} — cannot take out $enteredQty!',
                style: TextStyle(
                  color: Colors.red.shade700,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],

            const SizedBox(height: 14),

            // Need Admin Approval checkbox + popping comment (before text fields)
            if (!_isAdminApprovalPending) ...[
              AdminApprovalCheckboxSection(
                value: _needAdminApproval,
                onChanged: (val) => setState(() => _needAdminApproval = val),
                commentController: _adminApprovalCommentController,
                enabled: !_isSubmitting,
              ),
              const SizedBox(height: 12),
            ],

            // Item Count Input (Direct Type)
            TextField(
              controller: _qtyController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              autofocus: true,
              enabled: !_isSubmitting,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Item Count (Quantity)',
                hintText: 'Type quantity (e.g. 10, 25, 100)',
                prefixIcon: Icon(
                  _isStockIn ? Icons.add_rounded : Icons.remove_rounded,
                  color: accent,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: accent, width: 2),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Reason Presets
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: presets.map((preset) {
                  final selected = _reasonController.text.trim() == preset;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(
                        preset,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: selected ? Colors.white : Colors.black87,
                        ),
                      ),
                      selected: selected,
                      selectedColor: accent,
                      backgroundColor: Colors.grey.shade100,
                      onSelected: (_) {
                        setState(() {
                          _reasonController.text = preset;
                        });
                      },
                    ),
                  );
                }).toList(),
              ),
            ),

            const SizedBox(height: 10),

            // Full-width Reason Input
            TextField(
              controller: _reasonController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Reason (Optional)',
                hintText: _isStockIn
                    ? 'e.g. Supplier delivery, Customer return'
                    : 'e.g. Job issue, Customer sale',
                prefixIcon: const Icon(Icons.notes_rounded, size: 20),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Location Input + Quick Suggestions
            TextField(
              controller: _locationController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Location (ස්ථානය)',
                hintText: _isStockIn
                    ? 'e.g. Main Store, Rack A1, Branch'
                    : 'e.g. Workshop, Galle Branch, Counter',
                prefixIcon: const Icon(Icons.location_on_outlined, size: 20),
                suffixIcon: _locationController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () =>
                            setState(() => _locationController.clear()),
                      )
                    : null,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),

            if (widget.locationSuggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: widget.locationSuggestions.take(10).map((loc) {
                    final selected = _locationController.text.trim() == loc;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        avatar: Icon(
                          Icons.location_on_outlined,
                          size: 14,
                          color: selected ? Colors.white : Colors.grey.shade700,
                        ),
                        label: Text(
                          loc,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: selected ? Colors.white : Colors.black87,
                          ),
                        ),
                        selected: selected,
                        selectedColor: Colors.indigo.shade600,
                        backgroundColor: Colors.grey.shade100,
                        onSelected: (_) {
                          setState(() {
                            _locationController.text = loc;
                          });
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],

            const SizedBox(height: 16),

            // Stock IN / Stock OUT Toggle at the bottom of the Bottom Sheet
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: _isSubmitting
                          ? null
                          : () => setState(() => _isStockIn = true),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(vertical: 11),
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
                              Icons.arrow_downward_rounded,
                              size: 18,
                              color: _isStockIn
                                  ? Colors.white
                                  : Colors.grey.shade700,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'STOCK IN (+)',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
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
                          : () => setState(() => _isStockIn = false),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(vertical: 11),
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
                              Icons.arrow_upward_rounded,
                              size: 18,
                              color: !_isStockIn
                                  ? Colors.white
                                  : Colors.grey.shade700,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'STOCK OUT (-)',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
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

            const SizedBox(height: 14),

            // Submit Button -> Triggers Confirmation Dialog
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: (enteredQty <= 0 || isNegative || _isSubmitting)
                    ? null
                    : _handleProceed,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(_isStockIn
                        ? Icons.add_circle_outline
                        : Icons.remove_circle_outline),
                label: Text(
                  _isSubmitting
                      ? 'Updating Stock...'
                      : (_isStockIn
                          ? 'Stock IN (+$enteredQty)'
                          : 'Stock OUT (-$enteredQty)'),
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

class _StockItemImage extends StatelessWidget {
  final String photoUrl;
  final double size;
  final double radius;

  const _StockItemImage({
    required this.photoUrl,
    this.size = 52,
    this.radius = 10,
  });

  Widget _placeholder() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Icon(
        Icons.inventory_2_outlined,
        color: Colors.grey.shade400,
        size: size * 0.48,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = photoUrl.trim();
    if (trimmed.isEmpty) {
      return _placeholder();
    }

    Widget img;
    try {
      if (trimmed.startsWith('rtdb://') || trimmed.startsWith('firestore://')) {
        img = FutureBuilder<Uint8List?>(
          future: FirebaseImageHelper.getFirestoreImageBytes(trimmed),
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.done &&
                snap.data != null) {
              return Image.memory(
                snap.data!,
                width: size,
                height: size,
                cacheWidth: 200,
                cacheHeight: 200,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _placeholder(),
              );
            }
            return _placeholder();
          },
        );
      } else if (trimmed.startsWith('http://') ||
          trimmed.startsWith('https://')) {
        img = CachedNetworkImage(
          imageUrl: trimmed,
          width: size,
          height: size,
          fit: BoxFit.cover,
          memCacheWidth: 200,
          memCacheHeight: 200,
          placeholder: (_, __) => _placeholder(),
          errorWidget: (_, __, ___) => _placeholder(),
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
            width: size,
            height: size,
            cacheWidth: 200,
            cacheHeight: 200,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _placeholder(),
          );
        } else {
          img = _placeholder();
        }
      } else {
        String clean = trimmed;
        if (clean.contains(',')) {
          clean = clean.split(',').last;
        }
        clean = clean.replaceAll(RegExp(r'\s+'), '');
        final bytes = base64Decode(clean);
        img = Image.memory(
          bytes,
          width: size,
          height: size,
          cacheWidth: 200,
          cacheHeight: 200,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _placeholder(),
        );
      }
    } catch (_) {
      return _placeholder();
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: img,
    );
  }
}


