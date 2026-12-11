import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:localstorage/localstorage.dart';

/// Thread-safe singleton manager for `qfix_items` LocalStorage.
///
/// Optimizations for low-end mobile devices (prevents Android ANR):
/// - Keeps full items in memory for instant reads.
/// - Strips large inline Base64 `photo_url` blobs (> 400 chars) before writing
///   to disk so the JSON cache stays lightweight (~1 MB instead of 7+ MB).
/// - Debounces rapid disk writes (e.g. startup realtime listener bursts) so
///   disk serialization only runs once after bursts settle.
class ItemsStorageHelper {
  static final ItemsStorageHelper instance = ItemsStorageHelper._internal();
  ItemsStorageHelper._internal();

  final LocalStorage _storage = LocalStorage('qfix_items');
  List<Map<String, dynamic>>? _memoryCache;
  Future<void>? _activeWrite;
  Timer? _writeDebounce;
  List<Map<String, dynamic>>? _pendingDiskItems;

  /// Returns a lightweight copy safe for fast disk persistence (no huge Base64 blobs).
  static List<Map<String, dynamic>> _stripLargePhotosForDisk(List items) {
    final light = <Map<String, dynamic>>[];
    for (final raw in items) {
      if (raw is! Map) continue;
      final copy = Map<String, dynamic>.from(raw);
      final photo = copy['photo_url'];
      if (photo is String &&
          photo.length > 400 &&
          !photo.startsWith('rtdb://') &&
          !photo.startsWith('firestore://') &&
          !photo.startsWith('http://') &&
          !photo.startsWith('https://')) {
        copy['photo_url'] = '';
      }
      light.add(copy);
    }
    return light;
  }

  /// Returns the current list of items. Uses memory cache when available,
  /// falling back to safe serialized disk access.
  Future<List<Map<String, dynamic>>> getItems() async {
    if (_memoryCache != null) {
      return List<Map<String, dynamic>>.from(_memoryCache!);
    }

    // Wait for any pending write to finish before reading from disk
    if (_activeWrite != null) {
      try {
        await _activeWrite;
      } catch (_) {}
    }

    try {
      await _storage.ready;
      final raw = _storage.getItem('items_list');
      if (raw is List) {
        _memoryCache = raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        return List<Map<String, dynamic>>.from(_memoryCache!);
      }
    } catch (e) {
      debugPrint("ItemsStorageHelper getItems error: $e");
    }

    return _memoryCache != null
        ? List<Map<String, dynamic>>.from(_memoryCache!)
        : [];
  }

  /// Updates in-memory cache immediately and debounces lightweight disk writes
  /// to prevent UI thread stalls / Android ANR during realtime sync bursts.
  Future<void> setItems(List items, {bool immediate = false}) async {
    final snapshot = items
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    // 1. Update memory cache immediately so UI has zero delay
    _memoryCache = snapshot;
    _pendingDiskItems = snapshot;

    _writeDebounce?.cancel();
    if (immediate) {
      await _flushToDisk();
    } else {
      _writeDebounce = Timer(const Duration(milliseconds: 600), () {
        unawaited(_flushToDisk());
      });
    }
  }

  Future<void> _flushToDisk() async {
    final toWrite = _pendingDiskItems;
    if (toWrite == null) return;
    _pendingDiskItems = null;

    final completer = Completer<void>();
    final previousWrite = _activeWrite;
    _activeWrite = completer.future;

    try {
      if (previousWrite != null) {
        await previousWrite;
      }

      // Strip giant inline base64 strings before disk serialization (5x smaller/faster)
      final lightPayload = _stripLargePhotosForDisk(toWrite);
      await _storage.ready;
      await _storage.setItem('items_list', lightPayload);
    } catch (e) {
      debugPrint("ItemsStorageHelper setItems error: $e");
    } finally {
      if (_activeWrite == completer.future) {
        _activeWrite = null;
      }
      if (!completer.isCompleted) completer.complete();
    }
  }

  /// Clears in-memory cache and reloads from disk
  void invalidateCache() {
    _memoryCache = null;
  }
}
