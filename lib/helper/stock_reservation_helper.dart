import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:qfix_nitmo_new/helper/firebase_auth_helper.dart';

/// Represents a single active soft-lock (reservation) held by a user typing
/// a Stock OUT quantity before clicking Confirm.
class ActiveStockReservation {
  final String sessionId;
  final int qty;
  final String user;
  final String userId;
  final int updatedAt;
  final int expiresAt;

  const ActiveStockReservation({
    required this.sessionId,
    required this.qty,
    required this.user,
    required this.userId,
    required this.updatedAt,
    required this.expiresAt,
  });

  bool isExpired(int nowMs) => expiresAt <= nowMs;
}

/// Aggregated view of active stock reservations for a single item.
class StockReservationSummary {
  final int otherReservedQty;
  final int myReservedQty;
  final List<ActiveStockReservation> otherReservations;

  const StockReservationSummary({
    this.otherReservedQty = 0,
    this.myReservedQty = 0,
    this.otherReservations = const [],
  });

  static const StockReservationSummary empty = StockReservationSummary();

  int get totalReservedQty => otherReservedQty + myReservedQty;

  bool get hasOtherReservations => otherReservedQty > 0;

  bool get hasAnyReservations => totalReservedQty > 0;

  /// Human-readable label of the other user(s) holding reservations.
  String get reservedByLabel {
    if (otherReservations.isEmpty) return '';
    final names = <String>[];
    for (final r in otherReservations) {
      final n = r.user.trim().isNotEmpty ? r.user.trim() : 'Another user';
      if (!names.contains(n)) {
        names.add(n);
      }
    }
    if (names.length == 1) return names.first;
    if (names.length == 2) return '${names[0]} & ${names[1]}';
    return '${names.first} +${names.length - 1} others';
  }
}

/// Result returned when attempting to reserve a Stock OUT quantity.
class StockReservationResult {
  final bool success;
  final int reservedQty;
  final int availableQty;
  final int otherReservedQty;
  final String reservedByLabel;
  final String? errorMessage;

  const StockReservationResult({
    required this.success,
    required this.reservedQty,
    required this.availableQty,
    required this.otherReservedQty,
    this.reservedByLabel = '',
    this.errorMessage,
  });
}

/// Manages live Stock OUT soft-lock reservations under
/// `vijaya_holding/stock_reservations/<itemKey>/<sessionId>`.
///
/// How it works:
/// - While User A types a Stock OUT quantity, that quantity is reserved under
///   `vijaya_holding/stock_reservations/<itemKey>/<sessionId>` (real DB stock
///   under `vijaya_holding/items/<itemKey>` is NOT modified yet).
/// - Other users immediately see `availableQty = dbQty - reservedByOthers`
///   both on the item list and inside the Stock In/Out sheet.
/// - Only when User A clicks Confirm does `StockLogHelper.applyStockMovement`
///   deduct from `vijaya_holding/items/<itemKey>` and release the reservation.
/// - If User A clears input, switches to Stock IN, closes the sheet, or loses
///   connection/crashes (`onDisconnect().remove()` + 3-minute TTL), the
///   reservation is automatically released and other users immediately see
///   the full stock again.
class StockReservationHelper {
  static const String rtdbPath = 'vijaya_holding/stock_reservations';

  /// Reservation time-to-live if a client freezes or drops without cleanly
  /// closing its socket. Refreshed periodically while the sheet stays open.
  static const Duration reservationTtl = Duration(minutes: 3);

  /// Heartbeat interval to keep an open sheet's reservation alive.
  static const Duration heartbeatInterval = Duration(seconds: 45);

  static final Random _random = Random();

  /// Generates a unique session ID per open Stock In/Out sheet instance.
  static String createSessionId() {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final rand = _random.nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0');
    return 'res_${ts}_$rand';
  }

  /// Computes effective available stock after subtracting active reservations.
  static int effectiveAvailableQty({
    required int dbQty,
    required int reservedQty,
  }) {
    final diff = dbQty - reservedQty;
    return diff < 0 ? 0 : diff;
  }

  static int _parseInt(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim()) ?? 0;
    return 0;
  }

  /// Parses active (non-expired) reservations for a single item node.
  static StockReservationSummary parseItemReservations(
    Object? raw, {
    String? excludeSessionId,
    int? nowMs,
  }) {
    if (raw is! Map) return StockReservationSummary.empty;
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final String excluded = (excludeSessionId ?? '').trim();

    int otherTotal = 0;
    int myTotal = 0;
    final List<ActiveStockReservation> others = [];

    raw.forEach((k, v) {
      if (v is! Map) return;
      final sessionId = k.toString().trim();
      if (sessionId.isEmpty) return;

      final qty = _parseInt(v['qty']);
      if (qty <= 0) return;

      final expiresAt = _parseInt(v['expires_at']);
      if (expiresAt > 0 && expiresAt <= now) return;

      final updatedAt = _parseInt(v['updated_at']);
      // Safety guard if expires_at was somehow missing: use updated_at + TTL
      if (expiresAt <= 0 &&
          updatedAt > 0 &&
          updatedAt + reservationTtl.inMilliseconds <= now) {
        return;
      }

      if (excluded.isNotEmpty && sessionId == excluded) {
        myTotal += qty;
      } else {
        otherTotal += qty;
        others.add(
          ActiveStockReservation(
            sessionId: sessionId,
            qty: qty,
            user: (v['user'] ?? 'Staff Member').toString().trim(),
            userId: (v['user_id'] ?? '').toString().trim(),
            updatedAt: updatedAt,
            expiresAt: expiresAt,
          ),
        );
      }
    });

    others.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    return StockReservationSummary(
      otherReservedQty: otherTotal,
      myReservedQty: myTotal,
      otherReservations: others,
    );
  }

  /// Parses the full `vijaya_holding/stock_reservations` map into a map of
  /// `itemKey -> StockReservationSummary` (only including items with active reservations).
  static Map<String, StockReservationSummary> parseAllReservations(
    Object? raw, {
    String? excludeSessionId,
    int? nowMs,
  }) {
    if (raw is! Map) return const {};
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final Map<String, StockReservationSummary> result = {};

    raw.forEach((itemKey, itemVal) {
      final cleanKey = itemKey.toString().trim();
      if (cleanKey.isEmpty) return;
      final summary = parseItemReservations(
        itemVal,
        excludeSessionId: excludeSessionId,
        nowMs: now,
      );
      if (summary.hasAnyReservations) {
        result[cleanKey] = summary;
      }
    });

    return result;
  }

  /// Watches all active stock reservations across the inventory.
  /// This node is tiny (only currently-typed Stock OUT sessions), so it is safe
  /// for real-time listening on mobile without saturating the RTDB WebSocket.
  static Stream<Map<String, StockReservationSummary>> watchAllReservations({
    String? excludeSessionId,
  }) {
    return FirebaseDatabase.instance.ref(rtdbPath).onValue.map((event) {
      return parseAllReservations(
        event.snapshot.value,
        excludeSessionId: excludeSessionId,
      );
    });
  }

  /// Watches active reservations for a specific item key.
  static Stream<StockReservationSummary> watchItemReservations(
    String itemKey, {
    String? excludeSessionId,
  }) {
    final cleanKey = itemKey.trim();
    if (cleanKey.isEmpty) {
      return Stream<StockReservationSummary>.value(
        StockReservationSummary.empty,
      );
    }
    return FirebaseDatabase.instance
        .ref(rtdbPath)
        .child(cleanKey)
        .onValue
        .map((event) {
      return parseItemReservations(
        event.snapshot.value,
        excludeSessionId: excludeSessionId,
      );
    });
  }

  /// Reads current active reservations for an item once (SDK with REST fallback).
  static Future<StockReservationSummary> getItemReservationsOnce(
    String itemKey, {
    String? excludeSessionId,
  }) async {
    final cleanKey = itemKey.trim();
    if (cleanKey.isEmpty) return StockReservationSummary.empty;

    try {
      await FirebaseAuthHelper.ensureSignedIn();
      final snap = await FirebaseDatabase.instance
          .ref(rtdbPath)
          .child(cleanKey)
          .once()
          .timeout(const Duration(seconds: 4));
      return parseItemReservations(
        snap.snapshot.value,
        excludeSessionId: excludeSessionId,
      );
    } catch (_) {
      try {
        final resp = await FirebaseAuthHelper.rtdbGet(
          '/$rtdbPath/$cleanKey.json',
          timeout: const Duration(seconds: 4),
        );
        if (resp.statusCode == 200) {
          final decoded = jsonDecode(resp.body);
          return parseItemReservations(
            decoded,
            excludeSessionId: excludeSessionId,
          );
        }
      } catch (_) {}
    }

    return StockReservationSummary.empty;
  }

  /// Atomically reserves [requestedQty] units of [itemKey] for [sessionId]
  /// while checking live DB stock and other users' active reservations.
  ///
  /// Does NOT modify `vijaya_holding/items/<itemKey>` — only writes to
  /// `vijaya_holding/stock_reservations/<itemKey>/<sessionId>`.
  static Future<StockReservationResult> reserveQuantity({
    required String itemKey,
    required String sessionId,
    required int requestedQty,
    required int liveDbQty,
    String? userName,
    String? userId,
  }) async {
    final cleanKey = itemKey.trim();
    final cleanSession = sessionId.trim();
    if (cleanKey.isEmpty || cleanSession.isEmpty) {
      return StockReservationResult(
        success: false,
        reservedQty: 0,
        availableQty: liveDbQty,
        otherReservedQty: 0,
        errorMessage: 'Invalid item or session',
      );
    }

    if (requestedQty <= 0) {
      await releaseReservation(itemKey: cleanKey, sessionId: cleanSession);
      return StockReservationResult(
        success: true,
        reservedQty: 0,
        availableQty: liveDbQty,
        otherReservedQty: 0,
      );
    }

    final String user = (userName != null && userName.trim().isNotEmpty)
        ? userName.trim()
        : 'Staff Member';
    final String uid = (userId ?? '').trim();

    await FirebaseAuthHelper.ensureSignedIn();

    // Fetch freshest DB quantity quickly; fall back to caller's liveDbQty
    int effectiveDbQty = liveDbQty;
    try {
      final itemSnap = await FirebaseDatabase.instance
          .ref('vijaya_holding/items')
          .child(cleanKey)
          .once()
          .timeout(const Duration(seconds: 3));
      final val = itemSnap.snapshot.value;
      if (val is Map) {
        effectiveDbQty = _parseInt(val['quantity'] ?? val['itemQuantity'] ?? liveDbQty);
      }
    } catch (_) {}

    final itemResRef = FirebaseDatabase.instance.ref(rtdbPath).child(cleanKey);
    final sessionRef = itemResRef.child(cleanSession);

    bool insufficient = false;
    int availableForMe = effectiveDbQty;
    int otherReservedQty = 0;
    String otherLabel = '';

    try {
      final txResult = await itemResRef
          .runTransaction(
            (Object? currentData) {
              insufficient = false;
              final int now = DateTime.now().millisecondsSinceEpoch;
              final Map<String, dynamic> cleaned = {};

              if (currentData is Map) {
                currentData.forEach((k, v) {
                  if (v is! Map) return;
                  final sid = k.toString().trim();
                  if (sid.isEmpty) return;
                  final q = _parseInt(v['qty']);
                  final exp = _parseInt(v['expires_at']);
                  if (q > 0 && (exp == 0 || exp > now)) {
                    cleaned[sid] = Map<String, dynamic>.from(v);
                  }
                });
              }

              final summary = parseItemReservations(
                cleaned,
                excludeSessionId: cleanSession,
                nowMs: now,
              );
              otherReservedQty = summary.otherReservedQty;
              otherLabel = summary.reservedByLabel;
              availableForMe = effectiveAvailableQty(
                dbQty: effectiveDbQty,
                reservedQty: otherReservedQty,
              );

              if (requestedQty > availableForMe) {
                insufficient = true;
                cleaned.remove(cleanSession);
                return Transaction.success(cleaned.isEmpty ? null : cleaned);
              }

              cleaned[cleanSession] = {
                'qty': requestedQty,
                'user': user,
                'user_id': uid,
                'session_id': cleanSession,
                'updated_at': now,
                'expires_at': now + reservationTtl.inMilliseconds,
              };

              return Transaction.success(cleaned);
            },
            applyLocally: false,
          )
          .timeout(const Duration(seconds: 5));

      if (insufficient) {
        try {
          await sessionRef.onDisconnect().cancel();
        } catch (_) {}
        return StockReservationResult(
          success: false,
          reservedQty: 0,
          availableQty: availableForMe,
          otherReservedQty: otherReservedQty,
          reservedByLabel: otherLabel,
          errorMessage: otherReservedQty > 0
              ? 'Only $availableForMe available ($otherReservedQty reserved by $otherLabel)'
              : 'Only $availableForMe available in stock',
        );
      }

      if (txResult.committed) {
        try {
          await sessionRef.onDisconnect().remove();
        } catch (_) {}
        return StockReservationResult(
          success: true,
          reservedQty: requestedQty,
          availableQty: availableForMe,
          otherReservedQty: otherReservedQty,
          reservedByLabel: otherLabel,
        );
      }
    } catch (e) {
      debugPrint('StockReservationHelper.reserveQuantity tx fallback: $e');
    }

    // REST fallback when RTDB SDK transaction times out or stalls
    return _reserveQuantityViaRest(
      itemKey: cleanKey,
      sessionId: cleanSession,
      requestedQty: requestedQty,
      liveDbQty: effectiveDbQty,
      user: user,
      uid: uid,
    );
  }

  static Future<StockReservationResult> _reserveQuantityViaRest({
    required String itemKey,
    required String sessionId,
    required int requestedQty,
    required int liveDbQty,
    required String user,
    required String uid,
  }) async {
    try {
      final summary = await getItemReservationsOnce(
        itemKey,
        excludeSessionId: sessionId,
      );
      final availableForMe = effectiveAvailableQty(
        dbQty: liveDbQty,
        reservedQty: summary.otherReservedQty,
      );

      if (requestedQty > availableForMe) {
        await releaseReservation(itemKey: itemKey, sessionId: sessionId);
        return StockReservationResult(
          success: false,
          reservedQty: 0,
          availableQty: availableForMe,
          otherReservedQty: summary.otherReservedQty,
          reservedByLabel: summary.reservedByLabel,
          errorMessage: summary.otherReservedQty > 0
              ? 'Only $availableForMe available (${summary.otherReservedQty} reserved by ${summary.reservedByLabel})'
              : 'Only $availableForMe available in stock',
        );
      }

      final now = DateTime.now().millisecondsSinceEpoch;
      final payload = {
        'qty': requestedQty,
        'user': user,
        'user_id': uid,
        'session_id': sessionId,
        'updated_at': now,
        'expires_at': now + reservationTtl.inMilliseconds,
      };

      final putResp = await FirebaseAuthHelper.rtdbPut(
        '/$rtdbPath/$itemKey/$sessionId.json',
        payload,
        timeout: const Duration(seconds: 5),
      );

      if (putResp.statusCode >= 200 && putResp.statusCode < 300) {
        try {
          await FirebaseDatabase.instance
              .ref(rtdbPath)
              .child(itemKey)
              .child(sessionId)
              .onDisconnect()
              .remove();
        } catch (_) {}
        return StockReservationResult(
          success: true,
          reservedQty: requestedQty,
          availableQty: availableForMe,
          otherReservedQty: summary.otherReservedQty,
          reservedByLabel: summary.reservedByLabel,
        );
      }

      return StockReservationResult(
        success: false,
        reservedQty: 0,
        availableQty: availableForMe,
        otherReservedQty: summary.otherReservedQty,
        reservedByLabel: summary.reservedByLabel,
        errorMessage: 'Failed to reserve stock (HTTP ${putResp.statusCode})',
      );
    } catch (e) {
      return StockReservationResult(
        success: false,
        reservedQty: 0,
        availableQty: liveDbQty,
        otherReservedQty: 0,
        errorMessage: 'Failed to reserve stock: $e',
      );
    }
  }

  /// Releases the soft-lock reservation for [sessionId] on [itemKey].
  /// Safe to call multiple times or when no reservation exists.
  static Future<void> releaseReservation({
    required String itemKey,
    required String sessionId,
  }) async {
    final cleanKey = itemKey.trim();
    final cleanSession = sessionId.trim();
    if (cleanKey.isEmpty || cleanSession.isEmpty) return;

    final sessionRef = FirebaseDatabase.instance
        .ref(rtdbPath)
        .child(cleanKey)
        .child(cleanSession);

    try {
      await sessionRef.onDisconnect().cancel();
    } catch (_) {}

    try {
      await FirebaseAuthHelper.ensureSignedIn();
      await sessionRef.remove().timeout(const Duration(seconds: 4));
      return;
    } catch (_) {}

    // REST fallback so release succeeds even if SDK WebSocket is stalled
    try {
      await FirebaseAuthHelper.rtdbDelete(
        '/$rtdbPath/$cleanKey/$cleanSession.json',
        timeout: const Duration(seconds: 5),
      );
    } catch (e) {
      debugPrint('StockReservationHelper.releaseReservation notice: $e');
    }
  }

  /// Fetches a single item from `vijaya_holding/items/<itemKey>` so lists can
  /// sync the committed DB quantity right after a reservation finishes.
  static Future<Map<String, dynamic>?> fetchSingleItemFromRtdb(
    String itemKey,
  ) async {
    final cleanKey = itemKey.trim();
    if (cleanKey.isEmpty) return null;
    try {
      final resp = await FirebaseAuthHelper.rtdbGet(
        '/vijaya_holding/items/$cleanKey.json',
        timeout: const Duration(seconds: 6),
      );
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map) {
          final item = Map<String, dynamic>.from(decoded);
          item['_key'] = cleanKey;
          item['photo_url'] = (item['photo_url'] ?? '').toString();
          return item;
        }
      }
    } catch (_) {}
    return null;
  }
}
