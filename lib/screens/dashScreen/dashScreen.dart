import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:qfix_nitmo_new/helper/ColorsRes.dart';
import 'package:qfix_nitmo_new/helper/Drawer.dart';
import 'package:qfix_nitmo_new/helper/items_storage_helper.dart';
import 'package:qfix_nitmo_new/helper/suggestions_helper.dart';
import 'package:qfix_nitmo_new/helper/firebase_storage_helper.dart';
import 'package:qfix_nitmo_new/screens/addNewItemScreen/addNewItemScreen.dart';
import 'package:qfix_nitmo_new/helper/barcode_printer_helper.dart';
import 'package:localstorage/localstorage.dart';

class DashScreen extends StatefulWidget {
  static const String routeName = "/dash";
  const DashScreen({super.key});

  @override
  State<DashScreen> createState() => _DashScreenState();
}

class _DashScreenState extends State<DashScreen> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  StreamSubscription<DatabaseEvent>? _firebaseSubscription;
  Timer? _searchDebounce;
  List<Map<String, dynamic>> _items = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _isSearchingDb = false;
  bool _hasMore = true;
  int _totalDbCount = 0;
  String? _oldestKey;
  String _searchQuery = "";
  String? _firebaseStatusMessage;
  final LocalStorage _localStorage = LocalStorage('qfix');
  String _currentUserName = "";
  int _todayUserItemCount = 0;

  @override
  void initState() {
    super.initState();
    // Cap in-memory image cache to prevent OOM crashes after continuous hours of use
    PaintingBinding.instance.imageCache.maximumSizeBytes = 40 * 1024 * 1024;
    PaintingBinding.instance.imageCache.maximumSize = 100;

    _scrollController.addListener(() {
      if (_scrollController.hasClients &&
          _scrollController.position.pixels >=
              _scrollController.position.maxScrollExtent - 250) {
        if (!_isLoadingMore && _hasMore && _searchQuery.isEmpty) {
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

  void _calculateTodayUserCount() {
    if (_currentUserName.trim().isEmpty) {
      if (mounted) setState(() => _todayUserItemCount = 0);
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
      });
    }
  }

  void _setupRealtimeListeners() {
    _firebaseSubscription?.cancel();
    _firebaseSubscription = FirebaseDatabase.instance
        .ref('vijaya_holding/items')
        .limitToFirst(25)
        .onChildAdded
        .listen((event) {
      if (event.snapshot.value is Map) {
        final item = Map<String, dynamic>.from(event.snapshot.value as Map);
        item['_key'] = event.snapshot.key ?? item['_key'];
        item['photo_url'] = (item['photo_url'] ?? '').toString();
        final existingIdx = _items.indexWhere((e) => e['_key'] == item['_key']);
        if (existingIdx == -1 && mounted) {
          setState(() {
            _items.insert(0, item);
          });
          ItemsStorageHelper.instance.setItems(_items);
          _calculateTodayUserCount();
        }
      }
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _firebaseSubscription?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String val) {
    final query = val.trim().toLowerCase();
    setState(() {
      _searchQuery = query;
    });

    _searchDebounce?.cancel();
    if (query.length >= 2) {
      _searchDebounce = Timer(const Duration(milliseconds: 300), () {
        _searchFirebaseDb(query);
      });
    }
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
        });
      }
    }
  }

  Future<void> _fetchTotalDbCount() async {
    try {
      final uri = Uri.parse(
        'https://queuefix-d8ec5-default-rtdb.firebaseio.com/vijaya_holding/items.json?shallow=true',
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 5));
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

      // 1. Direct fast full fetch (all items in 1 request, ~2MB text JSON)
      bool fullFetchDone = false;
      try {
        final uriFull = Uri.https(
          'queuefix-d8ec5-default-rtdb.firebaseio.com',
          '/vijaya_holding/items.json',
        );
        final respFull = await http.get(uriFull).timeout(const Duration(seconds: 12));
        if (respFull.statusCode == 200) {
          final decoded = jsonDecode(respFull.body);
          if (decoded is Map && decoded.isNotEmpty) {
            processData(decoded);
            fullFetchDone = true;
          }
        }
      } catch (e) {
        print("Direct full fetch notice: $e");
      }

      // 2. Fallback chunked fetch if direct fetch failed (e.g. slow connection)
      if (!fullFetchDone) {
        String? currentEndKey;
        bool hasMore = true;
        int chunk = 0;

        while (hasMore && chunk < 60) {
          chunk++;
          try {
            final queryParams = <String, String>{
              'orderBy': '"\$key"',
              'limitToLast': currentEndKey == null ? '80' : '81',
              if (currentEndKey != null) 'endAt': '"$currentEndKey"',
            };
            final uri = Uri.https(
              'queuefix-d8ec5-default-rtdb.firebaseio.com',
              '/vijaya_holding/items.json',
              queryParams,
            );

            final resp = await http.get(uri).timeout(const Duration(seconds: 15));
            if (resp.statusCode == 200) {
              final decoded = jsonDecode(resp.body);
              if (decoded is Map && decoded.isNotEmpty) {
                final sortedKeys = decoded.keys.map((e) => e.toString()).toList()..sort();
                int newAdded = 0;

                for (final k in sortedKeys) {
                  final v = decoded[k];
                  if (v is Map && !collectedKeys.contains(k)) {
                    collectedKeys.add(k);
                    final item = Map<String, dynamic>.from(v);
                    item['_key'] = k;
                    item['photo_url'] = (item['photo_url'] ?? '').toString();
                    fbList.add(item);
                    newAdded++;
                  }
                }

                currentEndKey = sortedKeys.first;

                // Immediately display items on screen after the very first batch (~2s)!
                if (chunk == 1 && mounted && fbList.isNotEmpty) {
                  setState(() {
                    _items = List.from(fbList);
                    _isLoading = false;
                  });
                  ItemsStorageHelper.instance.setItems(_items);
                  SuggestionsHelper.instance.collectFromItems(_items);
                  _calculateTodayUserCount();
                } else if (mounted && fbList.length % 160 == 0) {
                  setState(() {
                    _items = List.from(fbList);
                  });
                  _calculateTodayUserCount();
                }

                if (sortedKeys.length < 80 || newAdded == 0) {
                  hasMore = false;
                }
              } else {
                hasMore = false;
              }
            } else {
              hasMore = false;
            }
          } catch (e) {
            print("HTTP REST backwards chunk $chunk notice: $e");
            hasMore = false;
          }
        }
      }

      // Fallback: If REST returned empty, check wijaya_holding path
      if (fbList.isEmpty) {
        try {
          final uriAlt = Uri.https(
            'queuefix-d8ec5-default-rtdb.firebaseio.com',
            '/wijaya_holding/items.json',
            {
              'orderBy': '"\$key"',
              'limitToLast': '80',
            },
          );
          final respAlt = await http.get(uriAlt).timeout(const Duration(seconds: 8));
          if (respAlt.statusCode == 200) {
            final decodedAlt = jsonDecode(respAlt.body);
            processData(decodedAlt);
          }
        } catch (_) {}
      }

      if (fbList.isNotEmpty) {
        _oldestKey = fbList.first['_key']?.toString();

        // Merge with existing local items
        final Set<String> existingKeys =
            fbList.map((e) => e['_key'].toString()).toSet();
        final List<Map<String, dynamic>> merged = List.from(fbList);

        for (var local in _items) {
          final key = local['_key'] ?? local['timestamp'].toString();
          if (!existingKeys.contains(key)) {
            merged.add(local);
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

  /// Loads older batches of 50 items on scroll or user request via HTTP REST
  Future<void> _loadMoreItems() async {
    if (_isLoadingMore || !_hasMore || _oldestKey == null) return;

    setState(() {
      _isLoadingMore = true;
    });

    try {
      final uri = Uri.https(
        'queuefix-d8ec5-default-rtdb.firebaseio.com',
        '/vijaya_holding/items.json',
        {
          'orderBy': '"\$key"',
          'endAt': '"$_oldestKey"',
          'limitToLast': '50',
        },
      );

      final resp = await http.get(uri).timeout(const Duration(seconds: 7));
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
      });
      await ItemsStorageHelper.instance.setItems(_items);

      try {
        await FirebaseDatabase.instance.ref('vijaya_holding/items').child(itemKey).remove();
        // Record deletion event in activity log
        final userName = (_localStorage.getItem('user_name') ?? _localStorage.getItem('name') ?? 'App User').toString().trim();
        await FirebaseDatabase.instance.ref('vijaya_holding/activity_logs').push().set({
          'action': 'DELETED',
          'item_key': itemKey,
          'item_name': itemName,
          'timestamp': DateTime.now().millisecondsSinceEpoch,
          'created_at': DateTime.now().millisecondsSinceEpoch,
          'user': userName.isNotEmpty ? userName : 'App User',
          'details': 'Deleted from mobile app',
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

  int _levenshteinDistance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    List<int> prev = List<int>.generate(b.length + 1, (i) => i);
    List<int> curr = List<int>.filled(b.length + 1, 0);

    for (int i = 0; i < a.length; i++) {
      curr[0] = i + 1;
      for (int j = 0; j < b.length; j++) {
        final cost = (a.codeUnitAt(i) == b.codeUnitAt(j)) ? 0 : 1;
        final val1 = curr[j] + 1;
        final val2 = prev[j + 1] + 1;
        final val3 = prev[j] + cost;
        curr[j + 1] = val1 < val2 ? (val1 < val3 ? val1 : val3) : (val2 < val3 ? val2 : val3);
      }
      for (int j = 0; j <= b.length; j++) {
        prev[j] = curr[j];
      }
    }
    return curr[b.length];
  }

  bool _itemsMatchQueryWord(String word) {
    final w = word.toLowerCase().trim();
    if (w.isEmpty) return false;
    for (final it in _items) {
      final name = (it['item_name'] ?? it['itemName'] ?? '').toString().toLowerCase();
      final sku = (it['sku'] ?? it['item_code'] ?? '').toString().toLowerCase();
      final model = (it['model'] ?? '').toString().toLowerCase();
      final category = (it['category'] ?? '').toString().toLowerCase();
      if (name.contains(w) || sku.contains(w) || model.contains(w) || category.contains(w)) {
        return true;
      }
    }
    return false;
  }

  String? _findTypoCorrection(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.length < 3) return null;

    // 1. Direct visual / keyboard substitution (e.g. 'l' <-> 'i', '0' <-> 'o')
    final substitutions = <String>[];
    if (q.contains('l')) substitutions.add(q.replaceAll('l', 'i'));
    if (q.contains('i')) substitutions.add(q.replaceAll('i', 'l'));
    if (q.contains('0')) substitutions.add(q.replaceAll('0', 'o'));
    if (q.contains('o')) substitutions.add(q.replaceAll('o', '0'));

    for (final sub in substitutions) {
      if (_itemsMatchQueryWord(sub)) {
        return sub;
      }
    }

    // 2. Levenshtein edit distance <= 1 for candidates from item text
    final candidateWords = <String>{};
    for (final it in _items) {
      final name = (it['item_name'] ?? it['itemName'] ?? '').toString().toLowerCase();
      for (final w in name.split(RegExp(r'[^a-z0-9]+'))) {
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
        if (_itemsMatchQueryWord(cw)) {
          minDistance = dist;
          bestCandidate = cw;
        }
      }
    }

    return bestCandidate;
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
    // Do not show items when dash opens; only show suggestions and matched items when user searches!
    List<Map<String, dynamic>> displayed = const [];
    String? typoSuggestion;
    bool isTypoCorrected = false;

    if (_searchQuery.isNotEmpty) {
      final searchWords = _searchQuery
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), ' ')
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();

      List<Map<String, dynamic>> filterItems(List<String> words) {
        if (words.isEmpty) return [];
        return _items.where((data) {
          final name = (data['item_name'] ?? data['itemName'] ?? '').toString();
          final sku = (data['sku'] ?? data['item_code'] ?? '').toString();
          final qty = (data['quantity'] ?? data['itemQuantity'] ?? '').toString();
          final price = (data['price'] ?? data['itemRetailPrice'] ?? data['item_price'] ?? '').toString();
          final workIn = (data['work_in_price'] ?? '').toString();
          final priority = (data['priority_price'] ?? '').toString();
          final tech = (data['technician_price'] ?? '').toString();
          final category = (data['category'] ?? '').toString();
          final model = (data['model'] ?? '').toString();
          final options = (data['options'] ?? data['item_options'] ?? data['option_1'] ?? '').toString();
          final opt2 = (data['option_2'] ?? '').toString();
          final loc = (data['location'] ?? '').toString();
          final desc = (data['description'] ?? '').toString();

          final rawText = '$name $sku $qty $price $workIn $priority $tech $category $model $options $opt2 $loc $desc';
          final cleanText = rawText.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ' ');

          return words.every((word) => cleanText.contains(word));
        }).toList();
      }

      displayed = filterItems(searchWords);

      // If exact query returns 0 matches, check for typo / spelling correction (e.g. 'ploneer' -> 'pioneer')
      if (displayed.isEmpty && searchWords.isNotEmpty) {
        final suggestion = _findTypoCorrection(_searchQuery);
        if (suggestion != null) {
          final correctedWords = suggestion
              .toLowerCase()
              .replaceAll(RegExp(r'[^a-z0-9]'), ' ')
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty)
              .toList();
          final typoResults = filterItems(correctedWords);
          if (typoResults.isNotEmpty) {
            displayed = typoResults;
            typoSuggestion = suggestion;
            isTypoCorrected = true;
          }
        }
      }
    }

    return Scaffold(
      backgroundColor: ColorsRes.backgroundColor,
      drawer: const CustomDrawer(),
      appBar: AppBar(
        title: const Text(
          "DASH",
          style: TextStyle(
            letterSpacing: 3,
            fontWeight: FontWeight.bold,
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
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: ColorsRes.secondaryButton,
        foregroundColor: Colors.black,
        icon: const Icon(Icons.add),
        label: const Text(
          "Add Item",
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        onPressed: () async {
          final result = await Navigator.pushNamed(context, AddNewItemScreen.routeName);
          await _loadItems();
          _calculateTodayUserCount();
          if (result != null && mounted) {
            _showFeedbackSnackBar(result is String ? result : "Item saved successfully!");
          }
        },
      ),
      body: Column(
        children: [
          _buildTodayCountBanner(),
          if (_firebaseStatusMessage != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: Colors.amber[100],
              child: Row(
                children: [
                  const Icon(Icons.info_outline, size: 18, color: Colors.brown),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _firebaseStatusMessage!,
                      style: const TextStyle(fontSize: 12, color: Colors.brown),
                    ),
                  ),
                ],
              ),
            ),
          // Search box with live suggestions
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            color: Colors.white,
            child: TextField(
              controller: _searchController,
              onChanged: _onSearchChanged,
              decoration: InputDecoration(
                hintText: "Search by Name, SKU, Price, Options, Model...",
                hintStyle: const TextStyle(color: Colors.grey, fontSize: 14),
                prefixIcon: const Icon(Icons.search, color: Colors.grey),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 20),
                        onPressed: () {
                          _searchController.clear();
                          _onSearchChanged("");
                        },
                      )
                    : null,
                filled: true,
                fillColor: Colors.grey[100],
                contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),

          // Suggested Matched Items Section (shown when typing on search bar)
          if (_searchQuery.isNotEmpty)
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.tips_and_updates_outlined, size: 15, color: Colors.amber.shade800),
                      const SizedBox(width: 6),
                      const Text(
                        "Suggested Matched Items",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                        ),
                      ),
                      if (_isSearchingDb) ...[
                        const SizedBox(width: 8),
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          "Searching DB...",
                          style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                        ),
                      ],
                      const Spacer(),
                      Text(
                        "${displayed.length} found",
                        style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (displayed.isNotEmpty)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: displayed.take(12).map((item) {
                          final name = (item['item_name'] ?? '').toString();
                          final sku = (item['sku'] ?? item['item_code'] ?? '').toString();
                          final title = name.isNotEmpty ? name : (sku.isNotEmpty ? sku : 'Item');
                          final price = (item['price'] ?? item['itemRetailPrice'] ?? item['item_price'] ?? '').toString();
                          final key = (item['_key'] ?? item['timestamp'] ?? '').toString();
                          final photoUrl = (item['photo_url'] ?? '').toString();
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ActionChip(
                              avatar: ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: _buildItemImage(
                                  photoUrl,
                                  width: 22,
                                  height: 22,
                                ),
                              ),
                              backgroundColor: Colors.blue.shade50,
                              side: BorderSide(color: Colors.blue.shade200),
                              label: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 220),
                                    child: Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.blue.shade900,
                                      ),
                                    ),
                                  ),
                                  if (price.isNotEmpty) ...[
                                    const SizedBox(width: 5),
                                    Text(
                                      "Rs.$price",
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.green.shade800,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              onPressed: () => _showItemDetails(item, key),
                            ),
                          );
                        }).toList(),
                      ),
                    )
                  else if (!_isSearchingDb)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        "No direct matches in loaded items. Tap below to search all in DB.",
                        style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                      ),
                    ),
                ],
              ),
            ),
          const Divider(height: 1),
          // Results banner if search is active
          if (_searchQuery.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: isTypoCorrected ? Colors.amber.shade50 : Colors.blue.shade50,
              child: Row(
                children: [
                  Icon(
                    isTypoCorrected ? Icons.spellcheck : Icons.search,
                    size: 16,
                    color: isTypoCorrected ? Colors.amber.shade900 : Colors.blue.shade700,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: RichText(
                      text: TextSpan(
                        style: TextStyle(
                          fontSize: 12,
                          color: isTypoCorrected ? Colors.brown.shade900 : Colors.blue.shade800,
                        ),
                        children: [
                          TextSpan(
                            text: isTypoCorrected
                                ? "Found ${displayed.length} item${displayed.length == 1 ? '' : 's'} for "
                                : "Found ${displayed.length} item${displayed.length == 1 ? '' : 's'} for ",
                          ),
                          TextSpan(
                            text: "'${isTypoCorrected ? typoSuggestion : _searchQuery}'",
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          if (isTypoCorrected)
                            TextSpan(
                              text: " (corrected from '$_searchQuery')",
                              style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Colors.grey.shade700),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (_totalDbCount > _items.length && !_isSearchingDb) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => _searchFirebaseDb(_searchQuery),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
                    onTap: () {
                      _searchController.clear();
                      _onSearchChanged("");
                    },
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
          if (_searchQuery.isEmpty && displayed.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: Colors.grey.shade100,
              child: Row(
                children: [
                  Icon(Icons.inventory_2_outlined, size: 16, color: Colors.blueGrey.shade700),
                  const SizedBox(width: 8),
                  Text(
                    "Showing ${displayed.length}${_totalDbCount > 0 ? ' of $_totalDbCount items in DB' : ' items'}",
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.blueGrey.shade800,
                    ),
                  ),
                  const Spacer(),
                  if (_hasMore)
                    GestureDetector(
                      onTap: _isLoadingMore ? null : _loadMoreItems,
                      child: Text(
                        _isLoadingMore ? "Loading..." : "Load 50 More",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: _isLoadingMore ? Colors.grey : Colors.blue.shade700,
                        ),
                      ),
                    ),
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
                        onRefresh: () => _manualRefreshFromFirebase(showToast: false),
                        child: ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.only(
                              left: 14, right: 14, top: 14, bottom: 80),
                          itemCount: displayed.length +
                              (_searchQuery.isEmpty && (_hasMore || _isLoadingMore) ? 1 : 0),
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
                            final model = (data['model'] ?? '').toString();
                            final options = (data['options'] ??
                                    data['item_options'] ??
                                    data['option_1'] ??
                                    '')
                                .toString();
                            final location = (data['location'] ?? '').toString();
                            final uom = (data['uom'] ?? '').toString();

                            return Card(
                              elevation: 2,
                              margin: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => _showItemDetails(data, itemKey),
                                child: Padding(
                                  padding: const EdgeInsets.all(12.0),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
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
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              name.isNotEmpty
                                                  ? name
                                                  : (sku.isNotEmpty
                                                      ? sku
                                                      : "Unnamed Item"),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.bold,
                                                color: Colors.black87,
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            // Chips / tags
                                            Wrap(
                                              spacing: 6,
                                              runSpacing: 4,
                                              children: [
                                                if (qty.isNotEmpty)
                                                  _badge("Qty: $qty",
                                                      Colors.blueGrey[50]!,
                                                      Colors.blueGrey[900]!),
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
                                                if (sku.isNotEmpty)
                                                  _badge("SKU: $sku",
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
                                                if (category.isNotEmpty)
                                                  _badge("Cat: $category",
                                                      Colors.orange[50]!,
                                                      Colors.orange[900]!),
                                              ],
                                            ),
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
                                          if (value == 'edit') {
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
      ),
    );
  }

  Widget _buildEmptyOrSearchPrompt() {
    if (_searchQuery.isEmpty) {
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
                      ? "$_totalDbCount items indexed in database.\nType in the search bar above to see suggested items and search results."
                      : "Type in the search bar above to see suggested items and search results.",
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
                "No items match '$_searchQuery'",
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
                onPressed: () {
                  _searchController.clear();
                  _onSearchChanged("");
                },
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
