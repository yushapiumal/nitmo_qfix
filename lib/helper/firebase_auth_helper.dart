import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Centralized Firebase Authentication helper for both SDK and REST access
/// to Firebase Realtime Database (`queuefix-d8ec5-default-rtdb`).
///
/// Ensures an active Firebase Auth session exists (via Anonymous Auth for
/// mobile staff authenticated through the app's backend API) and automatically
/// attaches a fresh `?auth=<idToken>` query parameter to direct RTDB REST calls
/// with a single automatic token-refresh retry on HTTP 401.
class FirebaseAuthHelper {
  static const String rtdbHost = 'queuefix-d8ec5-default-rtdb.firebaseio.com';

  static Future<User?>? _pendingSignIn;

  /// Ensures the app is signed into Firebase Auth. Safe to call repeatedly
  /// and concurrently; failures (e.g., offline startup) are caught gracefully.
  static Future<User?> ensureSignedIn() async {
    final existing = FirebaseAuth.instance.currentUser;
    if (existing != null) return existing;

    if (_pendingSignIn != null) return _pendingSignIn;

    _pendingSignIn = _signInAnonymouslyInternal();
    try {
      return await _pendingSignIn;
    } finally {
      _pendingSignIn = null;
    }
  }

  static Future<User?> _signInAnonymouslyInternal() async {
    try {
      final credential = await FirebaseAuth.instance
          .signInAnonymously()
          .timeout(const Duration(seconds: 10));
      return credential.user;
    } catch (e) {
      debugPrint('FirebaseAuthHelper.ensureSignedIn notice: $e');
      return FirebaseAuth.instance.currentUser;
    }
  }

  /// Returns a valid Firebase ID token, signing in first if needed.
  static Future<String?> getIdToken({bool forceRefresh = false}) async {
    try {
      final user = await ensureSignedIn();
      if (user == null) return null;
      return await user
          .getIdToken(forceRefresh)
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('FirebaseAuthHelper.getIdToken notice: $e');
      return null;
    }
  }

  /// Builds a `Uri.https` for Firebase Realtime Database REST API with `?auth=<idToken>`.
  static Future<Uri> buildRtdbUri(
    String path, {
    Map<String, String>? queryParameters,
    bool forceRefreshToken = false,
  }) async {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final params = <String, String>{};
    if (queryParameters != null) {
      params.addAll(queryParameters);
    }

    final token = await getIdToken(forceRefresh: forceRefreshToken);
    if (token != null && token.isNotEmpty) {
      params['auth'] = token;
    }

    return Uri.https(
      rtdbHost,
      normalizedPath,
      params.isEmpty ? null : params,
    );
  }

  /// Authenticated RTDB REST GET with automatic single retry on HTTP 401.
  static Future<http.Response> rtdbGet(
    String path, {
    Map<String, String>? queryParameters,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final uri = await buildRtdbUri(path, queryParameters: queryParameters);
    final resp = await http.get(uri).timeout(timeout);
    if (resp.statusCode == 401) {
      final retryUri = await buildRtdbUri(
        path,
        queryParameters: queryParameters,
        forceRefreshToken: true,
      );
      return await http.get(retryUri).timeout(timeout);
    }
    return resp;
  }

  /// Authenticated RTDB REST POST with automatic single retry on HTTP 401.
  static Future<http.Response> rtdbPost(
    String path,
    Object body, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final encoded = body is String ? body : jsonEncode(body);
    final uri = await buildRtdbUri(path);
    final resp = await http
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: encoded,
        )
        .timeout(timeout);
    if (resp.statusCode == 401) {
      final retryUri = await buildRtdbUri(path, forceRefreshToken: true);
      return await http
          .post(
            retryUri,
            headers: const {'Content-Type': 'application/json'},
            body: encoded,
          )
          .timeout(timeout);
    }
    return resp;
  }

  /// Authenticated RTDB REST PUT with automatic single retry on HTTP 401.
  static Future<http.Response> rtdbPut(
    String path,
    Object body, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final encoded = body is String ? body : jsonEncode(body);
    final uri = await buildRtdbUri(path);
    final resp = await http
        .put(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: encoded,
        )
        .timeout(timeout);
    if (resp.statusCode == 401) {
      final retryUri = await buildRtdbUri(path, forceRefreshToken: true);
      return await http
          .put(
            retryUri,
            headers: const {'Content-Type': 'application/json'},
            body: encoded,
          )
          .timeout(timeout);
    }
    return resp;
  }

  /// Authenticated RTDB REST PATCH with automatic single retry on HTTP 401.
  static Future<http.Response> rtdbPatch(
    String path,
    Object body, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final encoded = body is String ? body : jsonEncode(body);
    final uri = await buildRtdbUri(path);
    final resp = await http
        .patch(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: encoded,
        )
        .timeout(timeout);
    if (resp.statusCode == 401) {
      final retryUri = await buildRtdbUri(path, forceRefreshToken: true);
      return await http
          .patch(
            retryUri,
            headers: const {'Content-Type': 'application/json'},
            body: encoded,
          )
          .timeout(timeout);
    }
    return resp;
  }

  /// Builds headers for Firebase Cloud Storage REST uploads with Firebase Auth token.
  static Future<Map<String, String>> buildStorageHeaders({
    String contentType = 'image/jpeg',
  }) async {
    final headers = <String, String>{'Content-Type': contentType};
    final token = await getIdToken();
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Firebase $token';
    }
    return headers;
  }
}
