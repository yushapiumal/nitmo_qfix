import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;
import 'package:localstorage/localstorage.dart';

/// Authenticated QFix user returned by CentAuth Mobile SSO.
class SsoUser {
  final String id;
  final String username;
  final String fullName;
  final String email;
  final String role;
  final String? avatar;
  final String status;
  final List<String> permissions;
  final bool isRootUser;

  const SsoUser({
    required this.id,
    required this.username,
    required this.fullName,
    required this.email,
    required this.role,
    this.avatar,
    this.status = 'active',
    this.permissions = const [],
    this.isRootUser = false,
  });

  String get displayName {
    if (fullName.trim().isNotEmpty) return fullName.trim();
    if (username.trim().isNotEmpty) return username.trim();
    if (email.contains('@')) return email.split('@').first;
    return 'User';
  }

  /// Normalized role key compatible with existing app permission checks.
  String get normalizedRole {
    if (isRootUser) return 'admin';
    final r = role
        .trim()
        .toLowerCase()
        .replaceAll(' ', '_')
        .replaceAll('-', '_');
    switch (r) {
      case 'admin':
      case 'administrator':
      case 'super_admin':
      case 'superadmin':
      case 'root':
      case 'owner':
        return 'admin';
      case 'stock_manager':
      case 'stockmanager':
      case 'stk_control':
      case 'inventory_manager':
      case 'manager':
        return 'stock_manager';
      default:
        return r.isEmpty ? 'staff' : r;
    }
  }

  bool get isPending => status.trim().toLowerCase() == 'pending';

  factory SsoUser.fromJson(
    Map<dynamic, dynamic> json, {
    bool isRootUser = false,
  }) {
    final rawPerms = json['permissions'];
    final perms = <String>[];
    if (rawPerms is List) {
      for (final p in rawPerms) {
        final s = p?.toString().trim() ?? '';
        if (s.isNotEmpty) perms.add(s);
      }
    }

    final rootFlag = isRootUser ||
        json['is_root_user'] == true ||
        json['isRootUser'] == true;

    return SsoUser(
      id: (json['id'] ?? json['user_id'] ?? json['uid'] ?? '').toString().trim(),
      username: (json['username'] ?? json['user_name'] ?? '').toString().trim(),
      fullName: (json['fullName'] ?? json['full_name'] ?? json['name'] ?? '')
          .toString()
          .trim(),
      email: (json['email'] ?? '').toString().trim(),
      role: (json['role'] ?? 'staff').toString().trim(),
      avatar: json['avatar']?.toString().trim(),
      status: (json['status'] ?? 'active').toString().trim(),
      permissions: perms,
      isRootUser: rootFlag,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'fullName': fullName,
        'email': email,
        'role': role,
        'avatar': avatar,
        'status': status,
        'permissions': permissions,
        'is_root_user': isRootUser,
      };
}

/// Result returned by CentAuth Mobile SSO authentication operations.
class SsoAuthResult {
  final bool success;
  final bool isPending;
  final bool isDeactivated;
  final bool isCancelled;
  final SsoUser? user;
  final String? token;
  final String? refreshToken;
  final String? tenant;
  final String? message;

  const SsoAuthResult({
    required this.success,
    this.isPending = false,
    this.isDeactivated = false,
    this.isCancelled = false,
    this.user,
    this.token,
    this.refreshToken,
    this.tenant,
    this.message,
  });
}

/// Result returned by `POST /sso/auth-pin-mobile`.
class SsoPinResult {
  final bool success;
  final String? pin;
  final String? message;

  const SsoPinResult({
    required this.success,
    this.pin,
    this.message,
  });
}

/// Device metadata payload sent to `POST /sso/mobile-start`.
class SsoDeviceMetadata {
  final String deviceId;
  final String deviceBrand;
  final String deviceModel;
  final String devicePlatform;

  const SsoDeviceMetadata({
    required this.deviceId,
    required this.deviceBrand,
    required this.deviceModel,
    required this.devicePlatform,
  });

  Map<String, dynamic> toJson() => {
        'device_id': deviceId,
        'device_brand': deviceBrand,
        'device_model': deviceModel,
        'device_platform': devicePlatform,
      };
}

/// CentAuth Mobile SSO (OAuth 2.0 + PKCE) integration for QFix Mobile App.
///
/// Endpoints (per MOBILE_SSO_GUIDE.md):
/// - `POST /sso/mobile-start`
/// - `POST /sso/mobile-callback`
/// - `GET /api/auth/me`
/// - `POST /sso/refresh`
/// - `POST /sso/auth-pin-mobile`
/// - Protected stock APIs with `Authorization: Bearer <token>`
class CentAuthSsoService {
  static const String defaultTenant = 'wijaya';
  static const String callbackScheme = 'qfix';
  static const String defaultRedirectUri = 'qfix://callback/qfix-app/callback';

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static final LocalStorage _localStorage = LocalStorage('qfix');

  // Secure storage keys
  static const String _kToken = 'centauth_sso_token';
  static const String _kRefreshToken = 'centauth_sso_refresh_token';
  static const String _kExpiresIn = 'centauth_sso_expires_in';
  static const String _kTenant = 'centauth_sso_tenant';
  static const String _kCustomBaseUrl = 'centauth_sso_custom_base_url';
  static const String _kUserJson = 'centauth_sso_user_json';
  static const String _kIsRootUser = 'centauth_sso_is_root_user';
  static const String _kPendingVerifier = 'centauth_sso_pkce_verifier';
  static const String _kPendingState = 'centauth_sso_pkce_state';
  static const String _kPendingTenant = 'centauth_sso_pkce_tenant';
  static const String _kPendingApprovalUser = 'centauth_sso_pending_user';
  static const String _kPendingApprovalMessage = 'centauth_sso_pending_message';
  static const String _kDeviceId = 'centauth_sso_device_id';

  // In-memory active session cache
  static String? _token;
  static String? _refreshToken;
  static String? _tenant;
  static String? _customBaseUrl;
  static SsoUser? _currentUser;

  static SsoUser? get currentUser => _currentUser;
  static String? get currentToken => _token;
  static String? get currentTenant => _tenant;
  static String? get currentCustomBaseUrl => _customBaseUrl;

  /// True when an active CentAuth SSO JWT session is loaded in memory.
  static bool get isAuthenticated =>
      _token != null && _token!.isNotEmpty && _currentUser != null;

  /// Resolves the QFix backend base URL for either Live or Local Dev mode.
  ///
  /// - Local Dev: e.g. `http://<YOUR_PC_IP>:3007` (when [customBaseUrl] is provided)
  /// - Live: `https://qfix.<tenant>.go.digitable.io`
  static String resolveBaseUrl({
    required String tenant,
    String? customBaseUrl,
  }) {
    final override = (customBaseUrl ?? '').trim();
    if (override.isNotEmpty) {
      return override.endsWith('/')
          ? override.substring(0, override.length - 1)
          : override;
    }
    final cleanTenant = tenant.trim().toLowerCase();
    return 'https://qfix.$cleanTenant.go.digitable.io';
  }

  /// Validates the callback URI returned by CentAuth against the saved PKCE state.
  ///
  /// Returns a map with `code` and `state` when valid, or throws a [FormatException]
  /// describing the mismatch or OAuth error.
  static Map<String, String> validateCallbackUri({
    required Uri callbackUri,
    required String expectedState,
  }) {
    final oauthError = callbackUri.queryParameters['error'];
    if (oauthError != null && oauthError.isNotEmpty) {
      final desc = callbackUri.queryParameters['error_description'] ??
          callbackUri.queryParameters['message'] ??
          oauthError;
      throw FormatException('SSO authentication failed: $desc');
    }

    final code = (callbackUri.queryParameters['code'] ?? '').trim();
    final returnedState = (callbackUri.queryParameters['state'] ?? '').trim();

    if (code.isEmpty) {
      throw const FormatException(
        'SSO callback did not contain an authorization code.',
      );
    }
    if (returnedState.isEmpty || returnedState != expectedState) {
      throw const FormatException(
        'SSO state verification failed. Please try signing in again.',
      );
    }

    return {'code': code, 'state': returnedState};
  }

  /// Loads the last used tenant and optional custom/local server URL for the login form.
  static Future<Map<String, String>> loadSavedConnectionConfig() async {
    try {
      final savedTenant = await _secureStorage.read(key: _kTenant);
      final savedCustomUrl = await _secureStorage.read(key: _kCustomBaseUrl);
      return {
        'tenant': (savedTenant != null && savedTenant.trim().isNotEmpty)
            ? savedTenant.trim()
            : defaultTenant,
        'customBaseUrl': (savedCustomUrl ?? '').trim(),
      };
    } catch (_) {
      return {'tenant': defaultTenant, 'customBaseUrl': ''};
    }
  }

  /// Loads any saved pending-approval state so the login UI can show it cleanly.
  static Future<Map<String, dynamic>?> loadPendingApprovalNotice() async {
    try {
      final msg = await _secureStorage.read(key: _kPendingApprovalMessage);
      if (msg == null || msg.trim().isEmpty) return null;
      final userRaw = await _secureStorage.read(key: _kPendingApprovalUser);
      SsoUser? user;
      if (userRaw != null && userRaw.isNotEmpty) {
        final decoded = jsonDecode(userRaw);
        if (decoded is Map) {
          user = SsoUser.fromJson(decoded);
        }
      }
      return {'message': msg.trim(), 'user': user};
    } catch (_) {
      return null;
    }
  }

  /// Clears any saved pending-approval notice.
  static Future<void> clearPendingApprovalNotice() async {
    try {
      await _secureStorage.delete(key: _kPendingApprovalUser);
      await _secureStorage.delete(key: _kPendingApprovalMessage);
    } catch (_) {}
  }

  /// Collects device metadata (`device_id`, `device_brand`, `device_model`, `device_platform`).
  static Future<SsoDeviceMetadata> getDeviceMetadata() async {
    String deviceId = '';
    String brand = 'Unknown';
    String model = 'Unknown';
    String platform = 'mobile';

    try {
      deviceId = (await _secureStorage.read(key: _kDeviceId) ?? '').trim();
    } catch (_) {}

    try {
      final plugin = DeviceInfoPlugin();
      if (kIsWeb) {
        platform = 'web';
        brand = 'Web';
        model = 'Browser';
      } else if (Platform.isAndroid) {
        final info = await plugin.androidInfo;
        platform = 'android';
        brand = info.brand.trim().isNotEmpty ? info.brand.trim() : 'Android';
        model = info.model.trim().isNotEmpty ? info.model.trim() : 'Android';
        if (deviceId.isEmpty) {
          deviceId = info.id.trim();
        }
      } else if (Platform.isIOS) {
        final info = await plugin.iosInfo;
        platform = 'ios';
        brand = 'Apple';
        model = info.utsname.machine.trim().isNotEmpty
            ? info.utsname.machine.trim()
            : info.model;
        if (deviceId.isEmpty) {
          deviceId = (info.identifierForVendor ?? '').trim();
        }
      } else if (Platform.isLinux) {
        platform = 'linux';
        brand = 'Linux';
        model = 'Desktop';
      } else if (Platform.isMacOS) {
        platform = 'macos';
        brand = 'Apple';
        model = 'Mac';
      } else if (Platform.isWindows) {
        platform = 'windows';
        brand = 'Windows';
        model = 'PC';
      }
    } catch (e) {
      debugPrint('CentAuthSsoService.getDeviceMetadata notice: $e');
    }

    if (deviceId.isEmpty) {
      deviceId = _generateStableDeviceId();
    }

    try {
      await _secureStorage.write(key: _kDeviceId, value: deviceId);
    } catch (_) {}

    return SsoDeviceMetadata(
      deviceId: deviceId,
      deviceBrand: brand,
      deviceModel: model,
      devicePlatform: platform,
    );
  }

  static String _generateStableDeviceId() {
    final rand = Random.secure();
    final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'qfix-$hex';
  }

  /// Runs the full CentAuth Mobile SSO (OAuth 2.0 + PKCE) sign-in flow:
  /// 1. `POST /sso/mobile-start`
  /// 2. Save `verifier` & `state` securely
  /// 3. Launch Chrome Custom Tabs (Android) / `ASWebAuthenticationSession` (iOS)
  /// 4. Validate `returnedState == savedState`
  /// 5. `POST /sso/mobile-callback`
  /// 6. Store JWT + refresh token on `200`, or surface pending approval on `403`.
  static Future<SsoAuthResult> signInWithSso({
    required String tenant,
    String? customBaseUrl,
    http.Client? client,
  }) async {
    final cleanTenant = tenant.trim().toLowerCase();
    final cleanCustomUrl = (customBaseUrl ?? '').trim();

    if (cleanTenant.isEmpty) {
      return const SsoAuthResult(
        success: false,
        message: 'Please enter a valid tenant name (e.g. wijaya).',
      );
    }

    final baseUrl = resolveBaseUrl(
      tenant: cleanTenant,
      customBaseUrl: cleanCustomUrl,
    );
    final httpClient = client ?? http.Client();
    final shouldCloseClient = client == null;

    try {
      // Save connection settings for convenience on next open
      await _secureStorage.write(key: _kTenant, value: cleanTenant);
      await _secureStorage.write(key: _kCustomBaseUrl, value: cleanCustomUrl);

      final device = await getDeviceMetadata();

      // Step 1: POST /sso/mobile-start
      final startUri = Uri.parse('$baseUrl/sso/mobile-start');
      final startPayload = <String, dynamic>{
        'tenant': cleanTenant,
        ...device.toJson(),
        'redirectUri': defaultRedirectUri,
      };

      final startResp = await httpClient
          .post(
            startUri,
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(startPayload),
          )
          .timeout(const Duration(seconds: 15));

      final startBody = _tryDecodeMap(startResp.body);
      if (startResp.statusCode != 200 || startBody['success'] == false) {
        return SsoAuthResult(
          success: false,
          message: _extractErrorMessage(
            startBody,
            fallback:
                'Could not start CentAuth SSO (HTTP ${startResp.statusCode}). Please check your tenant or server URL.',
          ),
        );
      }

      final verifier = (startBody['verifier'] ?? '').toString().trim();
      final state = (startBody['state'] ?? '').toString().trim();
      final authUrl = (startBody['authUrl'] ?? '').toString().trim();
      final effectiveTenant =
          (startBody['tenant'] ?? cleanTenant).toString().trim().toLowerCase();

      if (verifier.isEmpty || state.isEmpty || authUrl.isEmpty) {
        return const SsoAuthResult(
          success: false,
          message:
              'Invalid SSO start response from server (missing verifier, state, or authUrl).',
        );
      }

      // Step 2: Persist verifier & state securely before leaving the app
      await _secureStorage.write(key: _kPendingVerifier, value: verifier);
      await _secureStorage.write(key: _kPendingState, value: state);
      await _secureStorage.write(key: _kPendingTenant, value: effectiveTenant);

      // Step 3: Open Chrome Custom Tabs (Android) / ASWebAuthenticationSession (iOS)
      final String callbackResultUrl;
      try {
        callbackResultUrl = await FlutterWebAuth2.authenticate(
          url: authUrl,
          callbackUrlScheme: callbackScheme,
        );
      } on PlatformException catch (e) {
        await _clearPendingPkce();
        final code = e.code.toUpperCase();
        if (code == 'CANCELED' || code == 'CANCELLED') {
          return const SsoAuthResult(
            success: false,
            isCancelled: true,
            message: 'Sign in was cancelled.',
          );
        }
        return SsoAuthResult(
          success: false,
          message: e.message?.trim().isNotEmpty == true
              ? e.message!.trim()
              : 'Unable to open browser for CentAuth SSO.',
        );
      }

      // Step 4: Verify returnedState == savedState
      final savedVerifier =
          (await _secureStorage.read(key: _kPendingVerifier) ?? '').trim();
      final savedState =
          (await _secureStorage.read(key: _kPendingState) ?? '').trim();
      final savedTenant =
          (await _secureStorage.read(key: _kPendingTenant) ?? effectiveTenant)
              .trim();

      final Map<String, String> validated;
      try {
        validated = validateCallbackUri(
          callbackUri: Uri.parse(callbackResultUrl),
          expectedState: savedState,
        );
      } on FormatException catch (e) {
        await _clearPendingPkce();
        return SsoAuthResult(success: false, message: e.message);
      }

      // Step 5: Exchange authorization code via POST /sso/mobile-callback
      final callbackResult = await exchangeCodeForSession(
        baseUrl: baseUrl,
        customBaseUrl: cleanCustomUrl,
        code: validated['code']!,
        state: validated['state']!,
        verifier: savedVerifier,
        tenant: savedTenant,
        client: httpClient,
      );

      await _clearPendingPkce();
      return callbackResult;
    } on SocketException {
      return SsoAuthResult(
        success: false,
        message:
            'Cannot reach $baseUrl. Check your internet connection or server address.',
      );
    } catch (e) {
      debugPrint('CentAuthSsoService.signInWithSso error: $e');
      return SsoAuthResult(
        success: false,
        message: 'SSO sign in failed: ${e.toString()}',
      );
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }

  /// Exchanges `{ code, state, verifier, tenant }` at `POST /sso/mobile-callback`.
  static Future<SsoAuthResult> exchangeCodeForSession({
    required String baseUrl,
    required String code,
    required String state,
    required String verifier,
    required String tenant,
    String customBaseUrl = '',
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final shouldCloseClient = client == null;

    try {
      final callbackUri = Uri.parse('$baseUrl/sso/mobile-callback');
      final resp = await httpClient
          .post(
            callbackUri,
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'code': code,
              'state': state,
              'verifier': verifier,
              'tenant': tenant,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final body = _tryDecodeMap(resp.body);

      // 403 Forbidden — Pending admin approval or deactivated account
      if (resp.statusCode == 403) {
        final status = (body['status'] ?? '').toString().trim().toLowerCase();
        final rawUser = body['user'];
        final pendingUser =
            rawUser is Map ? SsoUser.fromJson(rawUser) : null;
        final msg = _extractErrorMessage(
          body,
          fallback: status == 'pending'
              ? 'Your account is pending administrator approval in QFix Settings.'
              : 'Your account is inactive or deactivated. Please contact your administrator.',
        );

        if (status == 'pending') {
          await _savePendingApprovalNotice(message: msg, user: pendingUser);
          return SsoAuthResult(
            success: false,
            isPending: true,
            user: pendingUser,
            tenant: (body['tenant'] ?? tenant).toString().trim(),
            message: msg,
          );
        }

        return SsoAuthResult(
          success: false,
          isDeactivated: true,
          user: pendingUser,
          tenant: (body['tenant'] ?? tenant).toString().trim(),
          message: msg,
        );
      }

      if (resp.statusCode != 200 || body['success'] == false) {
        return SsoAuthResult(
          success: false,
          message: _extractErrorMessage(
            body,
            fallback:
                'SSO verification failed (HTTP ${resp.statusCode}). Please try again.',
          ),
        );
      }

      final jwt = (body['token'] ?? body['access_token'] ?? '').toString().trim();
      final refresh = (body['refresh_token'] ?? '').toString().trim();
      final expiresIn = (body['expires_in'] ?? '').toString().trim();
      final resolvedTenant =
          (body['tenant'] ?? tenant).toString().trim().toLowerCase();
      final isRootUser = body['is_root_user'] == true;
      final rawUser = body['user'];

      if (jwt.isEmpty || rawUser is! Map) {
        return const SsoAuthResult(
          success: false,
          message: 'Server returned an incomplete SSO session payload.',
        );
      }

      final user = SsoUser.fromJson(rawUser, isRootUser: isRootUser);

      await _persistActiveSession(
        token: jwt,
        refreshToken: refresh,
        expiresIn: expiresIn,
        tenant: resolvedTenant,
        customBaseUrl: customBaseUrl,
        user: user,
      );
      await clearPendingApprovalNotice();

      // Keep Firebase RTDB data screens accessible alongside CentAuth SSO
      await ensureFirebaseRtdbBridge();

      return SsoAuthResult(
        success: true,
        user: user,
        token: jwt,
        refreshToken: refresh.isNotEmpty ? refresh : null,
        tenant: resolvedTenant,
      );
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }

  /// Restores an existing CentAuth SSO session on app startup.
  ///
  /// 1. Loads token + cached user from `FlutterSecureStorage`.
  /// 2. Verifies against `GET /api/auth/me`.
  /// 3. On `401`, refreshes via `POST /sso/refresh`.
  /// 4. On `403`, clears the active session (account deactivated / pending).
  /// 5. On network offline error, keeps cached session so offline work continues.
  static Future<SsoUser?> restoreSession({http.Client? client}) async {
    final httpClient = client ?? http.Client();
    final shouldCloseClient = client == null;

    try {
      final storedToken = (await _secureStorage.read(key: _kToken) ?? '').trim();
      final storedRefresh =
          (await _secureStorage.read(key: _kRefreshToken) ?? '').trim();
      final storedTenant =
          (await _secureStorage.read(key: _kTenant) ?? defaultTenant).trim();
      final storedCustomUrl =
          (await _secureStorage.read(key: _kCustomBaseUrl) ?? '').trim();
      final storedUserRaw = await _secureStorage.read(key: _kUserJson);
      final storedIsRoot =
          (await _secureStorage.read(key: _kIsRootUser) ?? '') == 'true';

      if (storedToken.isEmpty && storedRefresh.isEmpty) {
        _clearMemoryOnly();
        return null;
      }

      SsoUser? cachedUser;
      if (storedUserRaw != null && storedUserRaw.isNotEmpty) {
        try {
          final decoded = jsonDecode(storedUserRaw);
          if (decoded is Map) {
            cachedUser = SsoUser.fromJson(decoded, isRootUser: storedIsRoot);
          }
        } catch (_) {}
      }

      // Hydrate memory & local storage immediately so offline startup works
      if (storedToken.isNotEmpty && cachedUser != null) {
        _token = storedToken;
        _refreshToken = storedRefresh.isNotEmpty ? storedRefresh : null;
        _tenant = storedTenant;
        _customBaseUrl = storedCustomUrl;
        _currentUser = cachedUser;
        await _syncToLocalStorage(
          token: storedToken,
          tenant: storedTenant,
          user: cachedUser,
        );
        await ensureFirebaseRtdbBridge();
      }

      final baseUrl = resolveBaseUrl(
        tenant: storedTenant,
        customBaseUrl: storedCustomUrl,
      );

      // Verify current JWT with GET /api/auth/me
      if (storedToken.isNotEmpty) {
        try {
          final meResp = await httpClient
              .get(
                Uri.parse('$baseUrl/api/auth/me'),
                headers: {
                  'Accept': 'application/json',
                  'Authorization': 'Bearer $storedToken',
                },
              )
              .timeout(const Duration(seconds: 10));

          if (meResp.statusCode == 200) {
            final body = _tryDecodeMap(meResp.body);
            final rawUser = body['user'];
            final resolvedTenant =
                (body['tenant'] ?? storedTenant).toString().trim().toLowerCase();
            final isRoot = body['is_root_user'] == true || storedIsRoot;
            final liveUser = rawUser is Map
                ? SsoUser.fromJson(rawUser, isRootUser: isRoot)
                : cachedUser;

            if (liveUser != null) {
              await _persistActiveSession(
                token: storedToken,
                refreshToken: storedRefresh,
                expiresIn: await _secureStorage.read(key: _kExpiresIn) ?? '',
                tenant: resolvedTenant,
                customBaseUrl: storedCustomUrl,
                user: liveUser,
              );
              await ensureFirebaseRtdbBridge();
              return liveUser;
            }
          } else if (meResp.statusCode == 401) {
            // Access token expired — attempt refresh
            final refreshed = await refreshSession(client: httpClient);
            if (refreshed.success && refreshed.user != null) {
              return refreshed.user;
            }
            await signOut();
            return null;
          } else if (meResp.statusCode == 403) {
            final body = _tryDecodeMap(meResp.body);
            final status =
                (body['status'] ?? '').toString().trim().toLowerCase();
            if (status == 'pending') {
              await _savePendingApprovalNotice(
                message: _extractErrorMessage(
                  body,
                  fallback:
                      'Your account is pending administrator approval in QFix Settings.',
                ),
                user: cachedUser,
              );
            }
            await signOut(preservePendingNotice: status == 'pending');
            return null;
          }
        } catch (e) {
          // Offline / timeout — keep cached session if available
          debugPrint('CentAuthSsoService.restoreSession offline notice: $e');
          if (cachedUser != null && storedToken.isNotEmpty) {
            return cachedUser;
          }
        }
      } else if (storedRefresh.isNotEmpty) {
        final refreshed = await refreshSession(client: httpClient);
        if (refreshed.success && refreshed.user != null) {
          return refreshed.user;
        }
        await signOut();
        return null;
      }

      return cachedUser;
    } catch (e) {
      debugPrint('CentAuthSsoService.restoreSession error: $e');
      return _currentUser;
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }

  /// Refreshes the QFix JWT using `POST /sso/refresh`.
  static Future<SsoAuthResult> refreshSession({http.Client? client}) async {
    final httpClient = client ?? http.Client();
    final shouldCloseClient = client == null;

    try {
      final refreshToken = _refreshToken?.trim().isNotEmpty == true
          ? _refreshToken!.trim()
          : (await _secureStorage.read(key: _kRefreshToken) ?? '').trim();
      final tenant = _tenant?.trim().isNotEmpty == true
          ? _tenant!.trim()
          : (await _secureStorage.read(key: _kTenant) ?? defaultTenant).trim();
      final customUrl = _customBaseUrl ??
          (await _secureStorage.read(key: _kCustomBaseUrl) ?? '').trim();

      if (refreshToken.isEmpty) {
        return const SsoAuthResult(
          success: false,
          message: 'No refresh token available. Please sign in again.',
        );
      }

      final baseUrl = resolveBaseUrl(tenant: tenant, customBaseUrl: customUrl);
      final resp = await httpClient
          .post(
            Uri.parse('$baseUrl/sso/refresh'),
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'refresh_token': refreshToken,
              'tenant': tenant,
            }),
          )
          .timeout(const Duration(seconds: 12));

      final body = _tryDecodeMap(resp.body);
      if (resp.statusCode == 403) {
        final status = (body['status'] ?? '').toString().trim().toLowerCase();
        return SsoAuthResult(
          success: false,
          isPending: status == 'pending',
          isDeactivated: status != 'pending',
          message: _extractErrorMessage(
            body,
            fallback: 'Account is not active. Please contact your administrator.',
          ),
        );
      }

      if (resp.statusCode != 200 || body['success'] == false) {
        return SsoAuthResult(
          success: false,
          message: _extractErrorMessage(
            body,
            fallback: 'Session expired. Please sign in again.',
          ),
        );
      }

      final newToken =
          (body['token'] ?? body['access_token'] ?? '').toString().trim();
      final newRefresh =
          (body['refresh_token'] ?? refreshToken).toString().trim();
      final expiresIn = (body['expires_in'] ?? '').toString().trim();
      final resolvedTenant =
          (body['tenant'] ?? tenant).toString().trim().toLowerCase();
      final isRoot = body['is_root_user'] == true || (_currentUser?.isRootUser ?? false);
      final rawUser = body['user'];
      final user = rawUser is Map
          ? SsoUser.fromJson(rawUser, isRootUser: isRoot)
          : _currentUser;

      if (newToken.isEmpty || user == null) {
        return const SsoAuthResult(
          success: false,
          message: 'Invalid token refresh response from server.',
        );
      }

      await _persistActiveSession(
        token: newToken,
        refreshToken: newRefresh,
        expiresIn: expiresIn,
        tenant: resolvedTenant,
        customBaseUrl: customUrl,
        user: user,
      );
      await ensureFirebaseRtdbBridge();

      return SsoAuthResult(
        success: true,
        user: user,
        token: newToken,
        refreshToken: newRefresh,
        tenant: resolvedTenant,
      );
    } catch (e) {
      debugPrint('CentAuthSsoService.refreshSession error: $e');
      return SsoAuthResult(
        success: false,
        message: 'Could not refresh session: $e',
      );
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }

  /// Requests a mobile auth PIN via `POST /sso/auth-pin-mobile`.
  static Future<SsoPinResult> requestMobilePin({
    required String nic,
    String? tenant,
    String? customBaseUrl,
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final shouldCloseClient = client == null;

    try {
      final cleanTenant = (tenant ?? _tenant ?? defaultTenant).trim().toLowerCase();
      final cleanNic = nic.trim();
      if (cleanNic.isEmpty) {
        return const SsoPinResult(
          success: false,
          message: 'Please enter your NIC number.',
        );
      }

      final device = await getDeviceMetadata();
      final baseUrl = resolveBaseUrl(
        tenant: cleanTenant,
        customBaseUrl: customBaseUrl ?? _customBaseUrl,
      );

      final resp = await httpClient
          .post(
            Uri.parse('$baseUrl/sso/auth-pin-mobile'),
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'tenant': cleanTenant,
              'nic': cleanNic,
              'device_id': device.deviceId,
            }),
          )
          .timeout(const Duration(seconds: 12));

      final body = _tryDecodeMap(resp.body);
      if (resp.statusCode == 200 && body['success'] != false) {
        return SsoPinResult(
          success: true,
          pin: (body['pin'] ?? '').toString().trim(),
        );
      }

      return SsoPinResult(
        success: false,
        message: _extractErrorMessage(
          body,
          fallback: 'Could not generate mobile PIN (HTTP ${resp.statusCode}).',
        ),
      );
    } catch (e) {
      return SsoPinResult(
        success: false,
        message: 'PIN request failed: $e',
      );
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }

  /// Returns `Authorization: Bearer <token>` headers for protected QFix APIs.
  static Future<Map<String, String>> buildAuthHeaders({
    Map<String, String>? extra,
  }) async {
    final token = _token?.trim().isNotEmpty == true
        ? _token!.trim()
        : (await _secureStorage.read(key: _kToken) ?? '').trim();
    return {
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      if (extra != null) ...extra,
    };
  }

  /// Performs an authenticated `GET` against the active QFix backend,
  /// automatically refreshing once on `401 Unauthorized`.
  static Future<http.Response> authenticatedGet(
    String path, {
    Duration timeout = const Duration(seconds: 15),
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final shouldCloseClient = client == null;

    try {
      final uri = await _buildApiUri(path);
      final headers = await buildAuthHeaders();
      final resp = await httpClient.get(uri, headers: headers).timeout(timeout);
      if (resp.statusCode == 401) {
        final refreshed = await refreshSession(client: httpClient);
        if (refreshed.success) {
          final retryHeaders = await buildAuthHeaders();
          return await httpClient
              .get(uri, headers: retryHeaders)
              .timeout(timeout);
        }
      }
      return resp;
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }

  /// Performs an authenticated `POST` against the active QFix backend,
  /// automatically refreshing once on `401 Unauthorized`.
  static Future<http.Response> authenticatedPost(
    String path,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 15),
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    final shouldCloseClient = client == null;

    try {
      final uri = await _buildApiUri(path);
      final headers = await buildAuthHeaders();
      final encoded = jsonEncode(payload);
      final resp = await httpClient
          .post(uri, headers: headers, body: encoded)
          .timeout(timeout);
      if (resp.statusCode == 401) {
        final refreshed = await refreshSession(client: httpClient);
        if (refreshed.success) {
          final retryHeaders = await buildAuthHeaders();
          return await httpClient
              .post(uri, headers: retryHeaders, body: encoded)
              .timeout(timeout);
        }
      }
      return resp;
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }

  /// Protected Stock API helpers (Bearer token required per MOBILE_SSO_GUIDE.md).
  static Future<http.Response> postStockInward(Map<String, dynamic> payload) =>
      authenticatedPost('/stock/inward', payload);

  static Future<http.Response> postTransferFloor(Map<String, dynamic> payload) =>
      authenticatedPost('/stock/transfer-floor', payload);

  static Future<http.Response> postTransaction(
    String type,
    Map<String, dynamic> payload,
  ) =>
      authenticatedPost('/transactions/$type', payload);

  /// Signs out from CentAuth SSO and clears stored tokens and local session cache.
  static Future<void> signOut({bool preservePendingNotice = false}) async {
    _clearMemoryOnly();
    try {
      await _secureStorage.delete(key: _kToken);
      await _secureStorage.delete(key: _kRefreshToken);
      await _secureStorage.delete(key: _kExpiresIn);
      await _secureStorage.delete(key: _kUserJson);
      await _secureStorage.delete(key: _kIsRootUser);
      await _clearPendingPkce();
      if (!preservePendingNotice) {
        await clearPendingApprovalNotice();
      }
    } catch (e) {
      debugPrint('CentAuthSsoService.signOut secure storage notice: $e');
    }

    try {
      await _localStorage.ready;
      await _localStorage.clear();
    } catch (_) {}

    // Sign out anonymous Firebase bridge user if active
    try {
      final fbUser = FirebaseAuth.instance.currentUser;
      if (fbUser != null && fbUser.isAnonymous) {
        await FirebaseAuth.instance.signOut();
      }
    } catch (_) {}
  }

  /// Signs in anonymously to Firebase Auth in the background so existing
  /// Firebase RTDB inventory screens continue working while authenticated via CentAuth SSO.
  static Future<User?> ensureFirebaseRtdbBridge() async {
    if (!isAuthenticated) return null;
    try {
      final existing = FirebaseAuth.instance.currentUser;
      if (existing != null) return existing;
      final cred = await FirebaseAuth.instance
          .signInAnonymously()
          .timeout(const Duration(seconds: 8));
      return cred.user;
    } catch (e) {
      debugPrint('CentAuthSsoService.ensureFirebaseRtdbBridge notice: $e');
      return FirebaseAuth.instance.currentUser;
    }
  }

  static Future<Uri> _buildApiUri(String path) async {
    final tenant = _tenant?.trim().isNotEmpty == true
        ? _tenant!.trim()
        : (await _secureStorage.read(key: _kTenant) ?? defaultTenant).trim();
    final customUrl = _customBaseUrl ??
        (await _secureStorage.read(key: _kCustomBaseUrl) ?? '').trim();
    final baseUrl = resolveBaseUrl(tenant: tenant, customBaseUrl: customUrl);
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$baseUrl$normalizedPath');
  }

  static Future<void> _persistActiveSession({
    required String token,
    required String refreshToken,
    required String expiresIn,
    required String tenant,
    required String customBaseUrl,
    required SsoUser user,
  }) async {
    _token = token;
    _refreshToken = refreshToken.isNotEmpty ? refreshToken : null;
    _tenant = tenant;
    _customBaseUrl = customBaseUrl;
    _currentUser = user;

    await _secureStorage.write(key: _kToken, value: token);
    if (refreshToken.isNotEmpty) {
      await _secureStorage.write(key: _kRefreshToken, value: refreshToken);
    }
    if (expiresIn.isNotEmpty) {
      await _secureStorage.write(key: _kExpiresIn, value: expiresIn);
    }
    await _secureStorage.write(key: _kTenant, value: tenant);
    await _secureStorage.write(key: _kCustomBaseUrl, value: customBaseUrl);
    await _secureStorage.write(key: _kUserJson, value: jsonEncode(user.toJson()));
    await _secureStorage.write(
      key: _kIsRootUser,
      value: user.isRootUser ? 'true' : 'false',
    );

    await _syncToLocalStorage(token: token, tenant: tenant, user: user);
  }

  static Future<void> _syncToLocalStorage({
    required String token,
    required String tenant,
    required SsoUser user,
  }) async {
    try {
      await _localStorage.ready;
      await _localStorage.setItem('auth_provider', 'centauth_sso');
      await _localStorage.setItem('token', token);
      await _localStorage.setItem('tenant', tenant);
      await _localStorage.setItem('user_id', user.id);
      await _localStorage.setItem('userId', user.id);
      await _localStorage.setItem('user_name', user.displayName);
      await _localStorage.setItem('name', user.displayName);
      await _localStorage.setItem('email', user.email);
      await _localStorage.setItem('role', user.normalizedRole);
    } catch (e) {
      debugPrint('CentAuthSsoService._syncToLocalStorage notice: $e');
    }
  }

  static Future<void> _savePendingApprovalNotice({
    required String message,
    SsoUser? user,
  }) async {
    try {
      await _secureStorage.write(key: _kPendingApprovalMessage, value: message);
      if (user != null) {
        await _secureStorage.write(
          key: _kPendingApprovalUser,
          value: jsonEncode(user.toJson()),
        );
      }
    } catch (_) {}
  }

  static Future<void> _clearPendingPkce() async {
    try {
      await _secureStorage.delete(key: _kPendingVerifier);
      await _secureStorage.delete(key: _kPendingState);
      await _secureStorage.delete(key: _kPendingTenant);
    } catch (_) {}
  }

  static void _clearMemoryOnly() {
    _token = null;
    _refreshToken = null;
    _currentUser = null;
  }

  static Map<dynamic, dynamic> _tryDecodeMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return decoded;
    } catch (_) {}
    return const {};
  }

  static String _extractErrorMessage(
    Map<dynamic, dynamic> body, {
    required String fallback,
  }) {
    final candidate =
        (body['message'] ?? body['error_description'] ?? body['error'] ?? '')
            .toString()
            .trim();
    return candidate.isNotEmpty ? candidate : fallback;
  }
}
