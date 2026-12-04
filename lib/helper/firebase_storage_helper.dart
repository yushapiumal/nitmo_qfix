import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_database/firebase_database.dart';

/// Helper to manage uploading images to Cloud Firestore and Firebase Cloud Storage,
/// and linking the reference URL in Firebase Realtime Database (RTDB).
class FirebaseImageHelper {
  static const String bucketName = "queuefix-d8ec5.appspot.com";
  static final FirebaseDatabase _rtdb = FirebaseDatabase.instance;
  static final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  // In-memory cache for fast display without re-fetching Firestore documents
  static final Map<String, Uint8List> _memoryCache = {};

  /// Saves the image directly to a dedicated separate RTDB node: 'item_photos/$cleanKey'.
  /// Returns "rtdb://item_photos/$cleanKey" link to be saved in 'vijaya_holding/items/$key/photo_url'.
  /// This completely bypasses Datastore mode restrictions while keeping the main items list lightweight.
  static Future<String?> saveImageToSeparateNode({
    required String itemKey,
    required Uint8List bytes,
    String? base64String,
  }) async {
    try {
      final cleanKey = itemKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final b64 = base64String ?? base64Encode(bytes);
      final rtdbUri = "rtdb://item_photos/$cleanKey";

      _memoryCache[rtdbUri] = bytes;
      _memoryCache["firestore://item_photos/$cleanKey"] = bytes;
      _memoryCache[cleanKey] = bytes;

      final payload = {
        'item_key': cleanKey,
        'image_base64': b64,
        'size_bytes': bytes.length,
        'content_type': 'image/jpeg',
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      };

      try {
        final uri = Uri.https(
          'queuefix-d8ec5-default-rtdb.firebaseio.com',
          '/item_photos/$cleanKey.json',
        );
        final res = await http
            .put(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 10));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          return rtdbUri;
        }
      } catch (restErr) {
        debugPrint("RTDB REST photo save notice for $cleanKey: $restErr");
      }

      await _rtdb
          .ref('item_photos/$cleanKey')
          .set(payload)
          .timeout(const Duration(seconds: 8));

      return rtdbUri;
    } catch (e) {
      debugPrint("FirebaseImageHelper.saveImageToSeparateNode error: $e");
      return null;
    }
  }

  /// Primary image saver: Saves image to separate node and returns the reference link.
  static Future<String?> saveImageToFirestore({
    required String itemKey,
    required Uint8List bytes,
    String? base64String,
  }) async {
    final cleanKey = itemKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final b64 = base64String ?? base64Encode(bytes);

    // Save to dedicated separate RTDB photo node
    final rtdbLink = await saveImageToSeparateNode(
      itemKey: cleanKey,
      bytes: bytes,
      base64String: b64,
    );
    if (rtdbLink != null && rtdbLink.isNotEmpty) {
      return rtdbLink;
    }

    return null;
  }

  /// Uploads image bytes to Firebase Cloud Storage via REST API.
  /// Returns the public HTTPS download URL on success, or null on error.
  static Future<String?> uploadImageBytesToStorage({
    required Uint8List bytes,
    required String itemKey,
  }) async {
    try {
      final cleanKey = itemKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final String filename = "item_photos/${cleanKey}_${DateTime.now().millisecondsSinceEpoch}.jpg";
      final Uri uploadUri = Uri.parse(
        "https://firebasestorage.googleapis.com/v0/b/$bucketName/o?name=${Uri.encodeComponent(filename)}&uploadType=media",
      );

      final response = await http.post(
        uploadUri,
        headers: {
          'Content-Type': 'image/jpeg',
        },
        body: bytes,
      ).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final Map<String, dynamic> data = jsonDecode(response.body);
        final String? downloadTokens = data['downloadTokens'];
        final String downloadUrl = downloadTokens != null && downloadTokens.isNotEmpty
            ? "https://firebasestorage.googleapis.com/v0/b/$bucketName/o/${Uri.encodeComponent(filename)}?alt=media&token=$downloadTokens"
            : "https://firebasestorage.googleapis.com/v0/b/$bucketName/o/${Uri.encodeComponent(filename)}?alt=media";
        return downloadUrl;
      }
    } catch (e) {
      debugPrint("Firebase Storage REST upload notice: $e");
    }
    return null;
  }

  /// Saves image in separate storage and links reference to RTDB.
  static Future<String?> saveImageAndLinkToRtdb({
    required Uint8List bytes,
    required String itemKey,
    String? base64String,
    String rtdbNodePath = 'vijaya_holding/items',
  }) async {
    try {
      final linkToSave = await saveImageToFirestore(
        itemKey: itemKey,
        bytes: bytes,
        base64String: base64String,
      );

      if (linkToSave != null && linkToSave.isNotEmpty) {
        await saveImageLinkToRtdb(
          itemKey: itemKey,
          photoUrl: linkToSave,
          rtdbNodePath: rtdbNodePath,
        );
        return linkToSave;
      }
    } catch (e) {
      debugPrint("saveImageAndLinkToRtdb error: $e");
    }
    return null;
  }

  /// Retrieves image bytes given an "rtdb://item_photos/$itemKey" or "firestore://item_photos/$itemKey" URI.
  static Future<Uint8List?> getFirestoreImageBytes(String uri) async {
    final cleanUri = uri.trim();
    if (_memoryCache.containsKey(cleanUri)) {
      return _memoryCache[cleanUri];
    }

    final docId = cleanUri
        .replaceFirst(RegExp(r'^(rtdb|firestore)://item_photos/'), '')
        .split('/')
        .first;

    // 1. Check RTDB dedicated 'item_photos/$docId' node via fast REST GET first
    try {
      final uri = Uri.https(
        'queuefix-d8ec5-default-rtdb.firebaseio.com',
        '/item_photos/$docId.json',
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map) {
          final b64 = (decoded['image_base64'] ?? '').toString();
          if (b64.isNotEmpty) {
            String clean = b64.contains(',') ? b64.split(',').last : b64;
            clean = clean.replaceAll(RegExp(r'\s+'), '');
            final bytes = base64Decode(clean);
            _memoryCache[cleanUri] = bytes;
            _memoryCache["rtdb://item_photos/$docId"] = bytes;
            _memoryCache["firestore://item_photos/$docId"] = bytes;
            return bytes;
          }
        }
      }
    } catch (e) {
      debugPrint("RTDB REST photo fetch notice for $docId: $e");
    }

    // 2. Fallback to RTDB SDK
    try {
      final snap = await _rtdb.ref('item_photos/$docId').get().timeout(const Duration(seconds: 5));
      if (snap.exists && snap.value != null) {
        final data = Map<String, dynamic>.from(snap.value as Map);
        final b64 = (data['image_base64'] ?? '').toString();
        if (b64.isNotEmpty) {
          String clean = b64.contains(',') ? b64.split(',').last : b64;
          clean = clean.replaceAll(RegExp(r'\s+'), '');
          final bytes = base64Decode(clean);
          _memoryCache[cleanUri] = bytes;
          _memoryCache["rtdb://item_photos/$docId"] = bytes;
          _memoryCache["firestore://item_photos/$docId"] = bytes;
          return bytes;
        }
      }
    } catch (e) {
      debugPrint("RTDB photo fetch notice for $docId: $e");
    }

    // 2. Fallback to Firestore if document exists
    try {
      final doc = await _firestore.collection('item_photos').doc(docId).get().timeout(const Duration(seconds: 4));
      if (doc.exists && doc.data() != null) {
        final data = doc.data()!;
        final b64 = (data['image_base64'] ?? '').toString();
        if (b64.isNotEmpty) {
          String clean = b64.contains(',') ? b64.split(',').last : b64;
          clean = clean.replaceAll(RegExp(r'\s+'), '');
          final bytes = base64Decode(clean);
          _memoryCache[cleanUri] = bytes;
          return bytes;
        }
      }
    } catch (e) {
      debugPrint("Firestore fetch notice: $e");
    }
    return null;
  }

  /// Updates RTDB node with the photo URL.
  static Future<void> saveImageLinkToRtdb({
    required String itemKey,
    required String photoUrl,
    String rtdbNodePath = 'vijaya_holding/items',
  }) async {
    try {
      await _rtdb.ref('$rtdbNodePath/$itemKey').update({
        'photo_url': photoUrl,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (e) {
      debugPrint("Error updating RTDB photo_url: $e");
    }
  }
}
