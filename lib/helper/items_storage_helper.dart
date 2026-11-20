import 'dart:async';
import 'package:localstorage/localstorage.dart';

/// Thread-safe singleton manager for `qfix_items` LocalStorage.
/// Solves `FileSystemException: An async operation is currently pending` by serializing
/// all reads and writes through an in-memory queue and caching data in memory.
class ItemsStorageHelper {
  static final ItemsStorageHelper instance = ItemsStorageHelper._internal();
  ItemsStorageHelper._internal();

  final LocalStorage _storage = LocalStorage('qfix_items');
  List<Map<String, dynamic>>? _memoryCache;
  Future<void>? _activeWrite;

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
        _memoryCache = raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        return List<Map<String, dynamic>>.from(_memoryCache!);
      }
    } catch (e) {
      print("ItemsStorageHelper getItems error: $e");
    }

    return _memoryCache != null ? List<Map<String, dynamic>>.from(_memoryCache!) : [];
  }

  /// Sets the items list with serialized disk writing to prevent `FileSystemException`.
  Future<void> setItems(List items) async {
    // 1. Update memory cache immediately so UI has zero delay
    _memoryCache = items.map((e) => Map<String, dynamic>.from(e as Map)).toList();

    // 2. Queue the disk write safely
    final completer = Completer<void>();
    final previousWrite = _activeWrite;
    _activeWrite = completer.future;

    try {
      if (previousWrite != null) {
        await previousWrite;
      }

      await _storage.ready;
      await _storage.setItem('items_list', items);
    } catch (e) {
      print("ItemsStorageHelper setItems error: $e");
      // Retry once after brief delay if disk operation was busy
      try {
        await Future.delayed(const Duration(milliseconds: 150));
        await _storage.ready;
        await _storage.setItem('items_list', items);
      } catch (retryErr) {
        print("ItemsStorageHelper setItems retry error: $retryErr");
      }
    } finally {
      _activeWrite = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  /// Clears in-memory cache and reloads from disk
  void invalidateCache() {
    _memoryCache = null;
  }
}
