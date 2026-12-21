import 'dart:convert';
import 'package:firebase_database/firebase_database.dart';
import 'package:localstorage/localstorage.dart';
import 'package:qfix_nitmo_new/helper/firebase_auth_helper.dart';
import 'package:qfix_nitmo_new/helper/stock_reservation_helper.dart';

class StockLogHelper {
  static final LocalStorage _storage = LocalStorage('qfix');

  /// Gets the currently active logged in user's display name (canonical username)
  static String getCurrentUserName() {
    final authName = FirebaseAuthHelper.currentUserName.trim();
    if (authName.isNotEmpty) return authName;
    try {
      final name = _storage.getItem('user_name') ??
          _storage.getItem('name') ??
          _storage.getItem('userName') ??
          '';
      final trimmed = name.toString().trim();
      return trimmed.isNotEmpty ? trimmed : 'Staff Member';
    } catch (_) {
      return 'Staff Member';
    }
  }

  /// Gets the currently active logged in user's Firebase UID
  static String getCurrentUserId() {
    final authUid = FirebaseAuthHelper.currentUserId.trim();
    if (authUid.isNotEmpty) return authUid;
    try {
      final id = _storage.getItem('user_id') ??
          _storage.getItem('userId') ??
          _storage.getItem('emp_id') ??
          '';
      return id.toString().trim();
    } catch (_) {
      return '';
    }
  }

  /// Logs a stock movement (Stock In or Stock Out) with quantity change and user attribution.
  /// Records to both 'vijaya_holding/stock_logs' (ledger) and 'vijaya_holding/activity_logs' (audit dashboard).
  static Future<void> logStockChange({
    required String itemKey,
    required String itemName,
    required String sku,
    required int previousQty,
    required int newQty,
    String? category,
    String? model,
    String? reason,
    String? location,
    String? referenceNo,
    String? customUser,
  }) async {
    if (previousQty == newQty) return;

    final int diff = newQty - previousQty;
    final bool isAddition = diff > 0;
    final String type = isAddition ? 'STOCK_IN' : 'STOCK_OUT';
    final int absQty = diff.abs();
    final String user = (customUser != null && customUser.trim().isNotEmpty)
        ? customUser.trim()
        : getCurrentUserName();
    final String userId = getCurrentUserId();
    final int now = DateTime.now().millisecondsSinceEpoch;

    final String defaultReason = isAddition
        ? (previousQty == 0 ? 'Initial Stock' : 'Stock Added / Received')
        : 'Stock Deducted / Issued';
    final String finalReason = (reason != null && reason.trim().isNotEmpty)
        ? reason.trim()
        : defaultReason;
    final String finalLocation = (location ?? '').trim();
    final String locSuffix =
        finalLocation.isNotEmpty ? '. Location: $finalLocation' : '';

    final String detailStr = isAddition
        ? 'Stock increased: $previousQty ➔ $newQty (+$absQty units) by $user. Reason: $finalReason$locSuffix'
        : 'Stock decreased: $previousQty ➔ $newQty (-$absQty units) by $user. Reason: $finalReason$locSuffix';

    final Map<String, dynamic> restPayload = {
      'action': isAddition ? 'STOCK_ADDED' : 'STOCK_DEDUCTED',
      'type': type,
      'item_key': itemKey,
      'item_name': itemName,
      'sku': sku,
      'category': category ?? '',
      'model': model ?? '',
      'previous_qty': previousQty,
      'new_qty': newQty,
      'qty_changed': absQty,
      'quantity': absQty,
      'user': user,
      'user_name': user,
      'user_id': userId,
      'reason': finalReason,
      'location': finalLocation,
      'reference_no': referenceNo ?? '',
      'details': detailStr,
      'timestamp': now,
      'created_at': now,
    };

    try {
      // 1. Dedicated stock transactions ledger (REST-first for speed & reliability)
      final res = await FirebaseAuthHelper.rtdbPost(
        '/vijaya_holding/stock_logs.json',
        restPayload,
        timeout: const Duration(seconds: 6),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await FirebaseAuthHelper.ensureSignedIn();
        await FirebaseDatabase.instance
            .ref('vijaya_holding/stock_logs')
            .push()
            .set(restPayload)
            .timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      try {
        await FirebaseAuthHelper.ensureSignedIn();
        await FirebaseDatabase.instance
            .ref('vijaya_holding/stock_logs')
            .push()
            .set(restPayload)
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
    }

    try {
      // 2. Main activity logs node (live-synced with web dashboard)
      final res = await FirebaseAuthHelper.rtdbPost(
        '/vijaya_holding/activity_logs.json',
        restPayload,
        timeout: const Duration(seconds: 6),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await FirebaseAuthHelper.ensureSignedIn();
        await FirebaseDatabase.instance
            .ref('vijaya_holding/activity_logs')
            .push()
            .set(restPayload)
            .timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      try {
        await FirebaseAuthHelper.ensureSignedIn();
        await FirebaseDatabase.instance
            .ref('vijaya_holding/activity_logs')
            .push()
            .set(restPayload)
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
  }

  /// Logs when an initial new item is created with starting stock
  static Future<void> logNewItemStock({
    required String itemKey,
    required String itemName,
    required String sku,
    required int initialQty,
    String? category,
    String? model,
    String? customUser,
  }) async {
    if (initialQty <= 0) return;
    await logStockChange(
      itemKey: itemKey,
      itemName: itemName,
      sku: sku,
      previousQty: 0,
      newQty: initialQty,
      category: category,
      model: model,
      reason: 'New Item Creation',
      customUser: customUser,
    );
  }

  /// Fetches stock movement history for a specific item key (REST-first with SDK fallback).
  static Future<List<Map<String, dynamic>>> getItemStockHistory(String itemKey) async {
    final cleanKey = itemKey.trim();
    if (cleanKey.isEmpty) return [];

    // 1. Fast RTDB REST indexed query
    try {
      final resp = await FirebaseAuthHelper.rtdbGet(
        '/vijaya_holding/stock_logs.json',
        queryParameters: {
          'orderBy': '"item_key"',
          'equalTo': '"$cleanKey"',
        },
        timeout: const Duration(seconds: 8),
      );
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map) {
          final List<Map<String, dynamic>> list = [];
          decoded.forEach((k, v) {
            if (v is Map) {
              list.add(Map<String, dynamic>.from(v)..['_key'] = k.toString());
            }
          });
          list.sort((a, b) {
            final num bTime = _parseTimestampNum(b['created_at'] ?? b['timestamp']);
            final num aTime = _parseTimestampNum(a['created_at'] ?? a['timestamp']);
            return bTime.compareTo(aTime);
          });
          return list;
        }
        return [];
      }
    } catch (_) {}

    // 2. Fallback to Firebase RTDB SDK
    try {
      final snap = await FirebaseDatabase.instance
          .ref('vijaya_holding/stock_logs')
          .orderByChild('item_key')
          .equalTo(cleanKey)
          .once()
          .timeout(const Duration(seconds: 8));
      final val = snap.snapshot.value;
      if (val is Map) {
        final List<Map<String, dynamic>> list = [];
        val.forEach((k, v) {
          if (v is Map) {
            list.add(Map<String, dynamic>.from(v)..['_key'] = k.toString());
          }
        });
        list.sort((a, b) {
          final num bTime = _parseTimestampNum(b['created_at'] ?? b['timestamp']);
          final num aTime = _parseTimestampNum(a['created_at'] ?? a['timestamp']);
          return bTime.compareTo(aTime);
        });
        return list;
      }
    } catch (_) {}
    return [];
  }

  /// Atomically applies a Stock IN or Stock OUT change to `vijaya_holding/items/$itemKey`
  /// using a Firebase RTDB transaction so concurrent edits never overwrite each other,
  /// and Stock OUT respects other users' active reservations and never pushes inventory below 0.
  static Future<StockMovementResult> applyStockMovement({
    required String itemKey,
    required String itemName,
    required String sku,
    required int qty,
    required bool isStockIn,
    String? category,
    String? model,
    String? reason,
    String? location,
    String? referenceNo,
    String? customUser,
    bool needAdminApproval = false,
    String? adminApprovalComment,
    String? reservationSessionId,
  }) async {
    if (!FirebaseAuthHelper.canStockInOut) {
      return StockMovementResult(
        success: false,
        itemKey: itemKey,
        itemName: itemName,
        sku: sku,
        previousQty: 0,
        newQty: 0,
        errorMessage: FirebaseAuthHelper.stockInOutPermissionError,
      );
    }

    if (qty <= 0) {
      return StockMovementResult(
        success: false,
        itemKey: itemKey,
        itemName: itemName,
        sku: sku,
        previousQty: 0,
        newQty: 0,
        errorMessage: 'Quantity must be greater than 0',
      );
    }

    final String user = (customUser != null && customUser.trim().isNotEmpty)
        ? customUser.trim()
        : getCurrentUserName();
    final String userId = getCurrentUserId();
    final itemRef = FirebaseDatabase.instance.ref('vijaya_holding/items').child(itemKey);

    // Check active soft-lock reservations held by OTHER users before deducting Stock OUT
    StockReservationSummary otherReservations = StockReservationSummary.empty;
    if (!isStockIn) {
      otherReservations = await StockReservationHelper.getItemReservationsOnce(
        itemKey,
        excludeSessionId: reservationSessionId,
      );
    }

    int prevQty = 0;
    int updatedQty = 0;
    String? abortReason;

    try {
      final txResult = await itemRef
          .runTransaction(
            (Object? currentData) {
              abortReason = null;

              if (currentData == null) {
                return Transaction.success(null);
              }

              if (currentData is! Map) {
                abortReason = 'Unexpected item data format in database';
                return Transaction.abort();
              }

              final Map<String, dynamic> map =
                  Map<String, dynamic>.from(currentData);

              final int currentQty = int.tryParse(
                    (map['quantity'] ?? map['itemQuantity'] ?? '0').toString(),
                  ) ??
                  0;

              if (!isStockIn) {
                final int availableQty =
                    StockReservationHelper.effectiveAvailableQty(
                  dbQty: currentQty,
                  reservedQty: otherReservations.otherReservedQty,
                );
                if (qty > availableQty) {
                  prevQty = currentQty;
                  abortReason = otherReservations.hasOtherReservations
                      ? 'Insufficient stock (available: $availableQty, ${otherReservations.otherReservedQty} reserved by ${otherReservations.reservedByLabel}, requested: $qty)'
                      : 'Insufficient stock (available: $currentQty, requested: $qty)';
                  return Transaction.abort();
                }
              }

              final int nextQty =
                  isStockIn ? (currentQty + qty) : (currentQty - qty);
              prevQty = currentQty;
              updatedQty = nextQty;

              final int nowMs = DateTime.now().millisecondsSinceEpoch;
              map['quantity'] = nextQty.toString();
              map['itemQuantity'] = nextQty;
              map['updated_at'] = nowMs;
              map['updated_by'] = user;
              if (userId.isNotEmpty) {
                map['updated_by_uid'] = userId;
              }

              if (needAdminApproval) {
                map['need_admin_approval'] = true;
                map['admin_approval_comment'] =
                    (adminApprovalComment ?? '').trim();
                map['admin_approval_requested_by'] = user;
                map['admin_approval_requested_at'] = nowMs;
              }

              return Transaction.success(map);
            },
            applyLocally: false,
          )
          .timeout(const Duration(seconds: 6));

      if (!txResult.committed) {
        if (abortReason != null) {
          return StockMovementResult(
            success: false,
            itemKey: itemKey,
            itemName: itemName,
            sku: sku,
            previousQty: prevQty,
            newQty: prevQty,
            errorMessage: abortReason,
          );
        }
        // Fallback to REST if transaction did not commit without a business-rule abort
        return await _applyStockMovementViaRest(
          itemKey: itemKey,
          itemName: itemName,
          sku: sku,
          qty: qty,
          isStockIn: isStockIn,
          category: category,
          model: model,
          reason: reason,
          location: location,
          referenceNo: referenceNo,
          user: user,
          userId: userId,
          needAdminApproval: needAdminApproval,
          adminApprovalComment: adminApprovalComment,
          reservationSessionId: reservationSessionId,
          otherReservations: otherReservations,
        );
      }

      if (txResult.snapshot.value == null) {
        return StockMovementResult(
          success: false,
          itemKey: itemKey,
          itemName: itemName,
          sku: sku,
          previousQty: 0,
          newQty: 0,
          errorMessage: 'Item no longer exists in database',
        );
      }

      // Release this session's reservation right after the real DB deduction commits
      if (reservationSessionId != null &&
          reservationSessionId.trim().isNotEmpty) {
        await StockReservationHelper.releaseReservation(
          itemKey: itemKey,
          sessionId: reservationSessionId,
        );
      }

      await logStockChange(
        itemKey: itemKey,
        itemName: itemName,
        sku: sku,
        previousQty: prevQty,
        newQty: updatedQty,
        category: category,
        model: model,
        reason: reason,
        location: location,
        referenceNo: referenceNo,
        customUser: user,
      );

      return StockMovementResult(
        success: true,
        itemKey: itemKey,
        itemName: itemName,
        sku: sku,
        previousQty: prevQty,
        newQty: updatedQty,
      );
    } catch (_) {
      // Fallback to direct RTDB REST API when SDK transaction times out or WebSocket stalls
      return await _applyStockMovementViaRest(
        itemKey: itemKey,
        itemName: itemName,
        sku: sku,
        qty: qty,
        isStockIn: isStockIn,
        category: category,
        model: model,
        reason: reason,
        location: location,
        referenceNo: referenceNo,
        user: user,
        userId: userId,
        needAdminApproval: needAdminApproval,
        adminApprovalComment: adminApprovalComment,
        reservationSessionId: reservationSessionId,
        otherReservations: otherReservations,
      );
    }
  }

  static Future<StockMovementResult> _applyStockMovementViaRest({
    required String itemKey,
    required String itemName,
    required String sku,
    required int qty,
    required bool isStockIn,
    String? category,
    String? model,
    String? reason,
    String? location,
    String? referenceNo,
    required String user,
    String userId = '',
    bool needAdminApproval = false,
    String? adminApprovalComment,
    String? reservationSessionId,
    StockReservationSummary otherReservations = StockReservationSummary.empty,
  }) async {
    int prevQty = 0;
    try {
      final path = '/vijaya_holding/items/$itemKey.json';
      final getResp = await FirebaseAuthHelper.rtdbGet(
        path,
        timeout: const Duration(seconds: 8),
      );
      if (getResp.statusCode != 200) {
        return StockMovementResult(
          success: false,
          itemKey: itemKey,
          itemName: itemName,
          sku: sku,
          previousQty: 0,
          newQty: 0,
          errorMessage: 'Failed to read current stock (HTTP ${getResp.statusCode})',
        );
      }

      final decoded = jsonDecode(getResp.body);
      if (decoded == null || decoded is! Map) {
        return StockMovementResult(
          success: false,
          itemKey: itemKey,
          itemName: itemName,
          sku: sku,
          previousQty: 0,
          newQty: 0,
          errorMessage: 'Item no longer exists in database',
        );
      }

      final map = Map<String, dynamic>.from(decoded);

      prevQty = int.tryParse(
            (map['quantity'] ?? map['itemQuantity'] ?? '0').toString(),
          ) ??
          0;
      if (!isStockIn) {
        final int availableQty = StockReservationHelper.effectiveAvailableQty(
          dbQty: prevQty,
          reservedQty: otherReservations.otherReservedQty,
        );
        if (qty > availableQty) {
          return StockMovementResult(
            success: false,
            itemKey: itemKey,
            itemName: itemName,
            sku: sku,
            previousQty: prevQty,
            newQty: prevQty,
            errorMessage: otherReservations.hasOtherReservations
                ? 'Insufficient stock (available: $availableQty, ${otherReservations.otherReservedQty} reserved by ${otherReservations.reservedByLabel}, requested: $qty)'
                : 'Insufficient stock (available: $prevQty, requested: $qty)',
          );
        }
      }

      final int nextQty = isStockIn ? (prevQty + qty) : (prevQty - qty);
      final int nowMs = DateTime.now().millisecondsSinceEpoch;
      final Map<String, dynamic> patchPayload = {
        'quantity': nextQty.toString(),
        'itemQuantity': nextQty,
        'updated_at': nowMs,
        'updated_by': user,
        if (userId.isNotEmpty) 'updated_by_uid': userId,
        if (needAdminApproval) ...{
          'need_admin_approval': true,
          'admin_approval_comment': (adminApprovalComment ?? '').trim(),
          'admin_approval_requested_by': user,
          'admin_approval_requested_at': nowMs,
        },
      };

      final patchResp = await FirebaseAuthHelper.rtdbPatch(
        path,
        patchPayload,
        timeout: const Duration(seconds: 8),
      );

      if (patchResp.statusCode < 200 || patchResp.statusCode >= 300) {
        return StockMovementResult(
          success: false,
          itemKey: itemKey,
          itemName: itemName,
          sku: sku,
          previousQty: prevQty,
          newQty: prevQty,
          errorMessage:
              'Failed to update stock in database (HTTP ${patchResp.statusCode})',
        );
      }

      if (reservationSessionId != null &&
          reservationSessionId.trim().isNotEmpty) {
        await StockReservationHelper.releaseReservation(
          itemKey: itemKey,
          sessionId: reservationSessionId,
        );
      }

      await logStockChange(
        itemKey: itemKey,
        itemName: itemName,
        sku: sku,
        previousQty: prevQty,
        newQty: nextQty,
        category: category,
        model: model,
        reason: reason,
        location: location,
        referenceNo: referenceNo,
        customUser: user,
      );

      return StockMovementResult(
        success: true,
        itemKey: itemKey,
        itemName: itemName,
        sku: sku,
        previousQty: prevQty,
        newQty: nextQty,
      );
    } catch (e) {
      return StockMovementResult(
        success: false,
        itemKey: itemKey,
        itemName: itemName,
        sku: sku,
        previousQty: prevQty,
        newQty: prevQty,
        errorMessage: 'Failed to update stock: $e',
      );
    }
  }

  /// Fetches the most recent stock movement logs from `vijaya_holding/stock_logs`,
  /// sorted newest-first. Falls back cleanly if RTDB index is not yet deployed.
  static Future<List<Map<String, dynamic>>> getRecentStockLogs({int limit = 150}) async {
    final ref = FirebaseDatabase.instance.ref('vijaya_holding/stock_logs');
    Object? val;

    try {
      final snap = await ref.limitToLast(limit).once();
      val = snap.snapshot.value;
    } catch (_) {
      try {
        final snap = await ref.once();
        val = snap.snapshot.value;
      } catch (_) {}
    }

    if (val is Map) {
      final List<Map<String, dynamic>> list = [];
      val.forEach((k, v) {
        if (v is Map) {
          list.add(Map<String, dynamic>.from(v)..['_key'] = k.toString());
        }
      });
      list.sort((a, b) {
        final num bTime = _parseTimestampNum(b['created_at'] ?? b['timestamp']);
        final num aTime = _parseTimestampNum(a['created_at'] ?? a['timestamp']);
        return bTime.compareTo(aTime);
      });
      return list;
    }
    return [];
  }

  static num _parseTimestampNum(dynamic raw) {
    if (raw is num) return raw;
    if (raw is String) return num.tryParse(raw) ?? 0;
    return 0;
  }
}

class StockMovementResult {
  final bool success;
  final String itemKey;
  final String itemName;
  final String sku;
  final int previousQty;
  final int newQty;
  final String? errorMessage;

  const StockMovementResult({
    required this.success,
    required this.itemKey,
    required this.itemName,
    required this.sku,
    required this.previousQty,
    required this.newQty,
    this.errorMessage,
  });
}

