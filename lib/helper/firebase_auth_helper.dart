import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:localstorage/localstorage.dart';

/// Application user roles for Wijaya Holding Inventory.
enum UserRole {
  admin,
  stockManager,
  staff;

  String get key {
    switch (this) {
      case UserRole.admin:
        return 'admin';
      case UserRole.stockManager:
        return 'stock_manager';
      case UserRole.staff:
        return 'staff';
    }
  }

  String get displayLabel {
    switch (this) {
      case UserRole.admin:
        return 'Admin';
      case UserRole.stockManager:
        return 'Stock Manager';
      case UserRole.staff:
        return 'Staff';
    }
  }

  bool get canManageUsers => this == UserRole.admin;
  bool get canStockInOut =>
      this == UserRole.admin || this == UserRole.stockManager;
  bool get canDeleteItems =>
      this == UserRole.admin || this == UserRole.stockManager;
  bool get canAddEditItems => true;
  bool get canViewHistory => true;

  static UserRole fromString(dynamic raw) {
    final normalized = (raw ?? '')
        .toString()
        .trim()
        .toLowerCase()
        .replaceAll(' ', '_')
        .replaceAll('-', '_');
    switch (normalized) {
      case 'admin':
      case 'administrator':
        return UserRole.admin;
      case 'stock_manager':
      case 'stockmanager':
      case 'stk_control':
      case 'manager':
        return UserRole.stockManager;
      default:
        return UserRole.staff;
    }
  }
}

/// Authenticated user profile stored at `vijaya_holding/users/{uid}`.
class AppUserProfile {
  final String uid;
  final String username;
  final String email;
  final UserRole role;
  final bool active;
  final String status; // 'pending' | 'approved' | 'rejected'
  final bool approvalNotified;

  const AppUserProfile({
    required this.uid,
    required this.username,
    required this.email,
    required this.role,
    this.active = true,
    this.status = 'approved',
    this.approvalNotified = true,
  });

  bool get isPending => status == 'pending';
  bool get isRejected => status == 'rejected';

  factory AppUserProfile.fromMap(Map<dynamic, dynamic> map, {String? fallbackUid}) {
    final uid = (map['uid'] ?? fallbackUid ?? '').toString().trim();
    final email = (map['email'] ?? '').toString().trim();
    final rawName = (map['username'] ?? map['user_name'] ?? map['name'] ?? '')
        .toString()
        .trim();
    final username = rawName.isNotEmpty
        ? rawName
        : (email.contains('@') ? email.split('@').first : 'User');
    final activeRaw = map['active'];
    final active = activeRaw == null
        ? true
        : (activeRaw is bool
            ? activeRaw
            : activeRaw.toString().toLowerCase() != 'false');
    final rawStatus = (map['status'] ?? (active ? 'approved' : 'pending'))
        .toString()
        .trim()
        .toLowerCase();
    final notifiedRaw = map['approval_notified'];
    final approvalNotified = notifiedRaw == null
        ? true
        : (notifiedRaw is bool
            ? notifiedRaw
            : notifiedRaw.toString().toLowerCase() != 'false');

    return AppUserProfile(
      uid: uid,
      username: username,
      email: email,
      role: UserRole.fromString(map['role']),
      active: active,
      status: rawStatus.isEmpty ? 'approved' : rawStatus,
      approvalNotified: approvalNotified,
    );
  }

  Map<String, dynamic> toMap() => {
        'uid': uid,
        'username': username,
        'email': email,
        'role': role.key,
        'active': active,
        'status': status,
        'approval_notified': approvalNotified,
      };
}

class AuthSignInResult {
  final bool success;
  final AppUserProfile? profile;
  final String? errorMessage;
  final bool justApproved;
  final bool isPendingApproval;

  const AuthSignInResult({
    required this.success,
    this.profile,
    this.errorMessage,
    this.justApproved = false,
    this.isPendingApproval = false,
  });
}

class AuthSignUpResult {
  final bool success;
  final String? errorMessage;

  const AuthSignUpResult({
    required this.success,
    this.errorMessage,
  });
}

/// Centralized Firebase Authentication helper for both SDK and REST access
/// to Firebase Realtime Database (`queuefix-d8ec5-default-rtdb`).
///
/// Supports:
/// - Self-signup (`pending` approval until an Admin sets role & approves)
/// - Guaranteed Master Admin login (`wijayaadmin@gmail.com`) across Web & Mobile
/// - One-time approval notification on a newly approved user's first login
class FirebaseAuthHelper {
  static const String rtdbHost = 'queuefix-d8ec5-default-rtdb.firebaseio.com';
  static const String masterAdminEmail = 'wijayaadmin@gmail.com';
  static final LocalStorage _storage = LocalStorage('qfix');

  static AppUserProfile? _currentProfile;

  static AppUserProfile? get currentProfile => _currentProfile;

  static bool isMasterAdminEmail(String? email) =>
      (email ?? '').trim().toLowerCase() == masterAdminEmail;

  static UserRole get currentRole {
    if (_currentProfile != null) return _currentProfile!.role;
    try {
      final cachedRole = _storage.getItem('role');
      if (cachedRole != null) return UserRole.fromString(cachedRole);
    } catch (_) {}
    return UserRole.staff;
  }

  static String get currentUserName {
    if (_currentProfile != null && _currentProfile!.username.trim().isNotEmpty) {
      return _currentProfile!.username.trim();
    }
    try {
      final cached = _storage.getItem('user_name') ??
          _storage.getItem('name') ??
          _storage.getItem('userName');
      final trimmed = (cached ?? '').toString().trim();
      if (trimmed.isNotEmpty) return trimmed;
    } catch (_) {}
    final fbUser = FirebaseAuth.instance.currentUser;
    if (fbUser != null && !fbUser.isAnonymous) {
      final dn = (fbUser.displayName ?? '').trim();
      if (dn.isNotEmpty) return dn;
      final em = (fbUser.email ?? '').trim();
      if (em.contains('@')) return em.split('@').first;
    }
    return '';
  }

  static String get currentUserId {
    if (_currentProfile != null && _currentProfile!.uid.trim().isNotEmpty) {
      return _currentProfile!.uid.trim();
    }
    final fbUser = FirebaseAuth.instance.currentUser;
    if (fbUser != null && !fbUser.isAnonymous) return fbUser.uid;
    try {
      return (_storage.getItem('user_id') ?? _storage.getItem('userId') ?? '')
          .toString()
          .trim();
    } catch (_) {
      return '';
    }
  }

  static String get currentUserEmail {
    if (_currentProfile != null && _currentProfile!.email.trim().isNotEmpty) {
      return _currentProfile!.email.trim();
    }
    final fbUser = FirebaseAuth.instance.currentUser;
    if (fbUser != null && !fbUser.isAnonymous) {
      return (fbUser.email ?? '').trim();
    }
    try {
      return (_storage.getItem('email') ?? '').toString().trim();
    } catch (_) {
      return '';
    }
  }

  static bool get canManageUsers => currentRole.canManageUsers;
  static bool get canStockInOut => currentRole.canStockInOut;
  static bool get canDeleteItems => currentRole.canDeleteItems;

  static const String stockInOutPermissionError =
      'Permission denied: Only Admin or Stock Manager can perform Stock IN / OUT.';

  static const String deleteItemPermissionError =
      'Permission denied: Only Admin or Stock Manager can delete items.';

  /// Returns the currently authenticated non-anonymous Firebase user, or null.
  static Future<User?> ensureSignedIn() async {
    final existing = FirebaseAuth.instance.currentUser;
    if (existing != null && !existing.isAnonymous) {
      return existing;
    }
    return null;
  }

  /// Registers a new user account in Firebase Auth and creates a pending
  /// approval request in `vijaya_holding/users/{uid}` for the Admin Dashboard.
  /// Signs out immediately so the user waits until Admin approves & assigns a role.
  static Future<AuthSignUpResult> signUpWithEmailAndPassword({
    required String username,
    required String email,
    required String password,
  }) async {
    final cleanUsername = username.trim();
    final cleanEmail = email.trim();

    if (cleanUsername.isEmpty) {
      return const AuthSignUpResult(
        success: false,
        errorMessage: 'Please enter a username.',
      );
    }
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return const AuthSignUpResult(
        success: false,
        errorMessage: 'Please enter a valid email address.',
      );
    }
    if (password.length < 6) {
      return const AuthSignUpResult(
        success: false,
        errorMessage: 'Password must be at least 6 characters.',
      );
    }

    try {
      final cred = await FirebaseAuth.instance
          .createUserWithEmailAndPassword(
            email: cleanEmail,
            password: password,
          )
          .timeout(const Duration(seconds: 15));
      final user = cred.user;
      if (user == null) {
        return const AuthSignUpResult(
          success: false,
          errorMessage: 'Sign up failed. Please try again.',
        );
      }

      try {
        await user.updateDisplayName(cleanUsername);
      } catch (_) {}

      final now = DateTime.now().millisecondsSinceEpoch;
      final bool isMaster = isMasterAdminEmail(cleanEmail);
      final Map<String, dynamic> pendingPayload = {
        'uid': user.uid,
        'username': cleanUsername,
        'email': cleanEmail,
        'role': isMaster ? 'admin' : 'staff',
        'status': isMaster ? 'approved' : 'pending',
        'active': isMaster,
        'approval_notified': isMaster,
        'requested_at': now,
        'created_at': now,
        'updated_at': now,
      };

      final putResp = await rtdbPut(
        '/vijaya_holding/users/${user.uid}.json',
        pendingPayload,
        timeout: const Duration(seconds: 10),
      );

      // Always sign out after signup so pending user waits for Admin approval
      await FirebaseAuth.instance.signOut();
      _currentProfile = null;

      if (putResp.statusCode < 200 || putResp.statusCode >= 300) {
        return AuthSignUpResult(
          success: false,
          errorMessage:
              'Account created, but failed to submit approval request (HTTP ${putResp.statusCode}). Please contact Admin.',
        );
      }

      return const AuthSignUpResult(success: true);
    } on FirebaseAuthException catch (e) {
      String msg = 'Sign up failed. Please try again.';
      switch (e.code) {
        case 'email-already-in-use':
          msg = 'This email is already registered. Try signing in instead.';
          break;
        case 'invalid-email':
          msg = 'Please enter a valid email address.';
          break;
        case 'weak-password':
          msg = 'Password is too weak. Use at least 6 characters.';
          break;
        case 'network-request-failed':
          msg = 'Network error. Please check your internet connection.';
          break;
        default:
          if (e.message != null && e.message!.trim().isNotEmpty) {
            msg = e.message!.trim();
          }
      }
      return AuthSignUpResult(success: false, errorMessage: msg);
    } catch (e) {
      debugPrint('FirebaseAuthHelper.signUpWithEmailAndPassword error: $e');
      return AuthSignUpResult(
        success: false,
        errorMessage: 'Sign up failed: $e',
      );
    }
  }

  /// Signs in with Email + Password using Firebase Auth and loads the user's
  /// profile & role from `vijaya_holding/users/{uid}`.
  static Future<AuthSignInResult> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || password.isEmpty) {
      return const AuthSignInResult(
        success: false,
        errorMessage: 'Please enter both email and password.',
      );
    }

    try {
      final cred = await FirebaseAuth.instance
          .signInWithEmailAndPassword(email: cleanEmail, password: password)
          .timeout(const Duration(seconds: 15));
      final user = cred.user;
      if (user == null) {
        return const AuthSignInResult(
          success: false,
          errorMessage: 'Sign in failed. Please try again.',
        );
      }

      final profile = await _loadOrBootstrapProfile(user);
      if (profile == null) {
        await FirebaseAuth.instance.signOut();
        _currentProfile = null;
        return const AuthSignInResult(
          success: false,
          errorMessage:
              'No active account profile found. Please sign up or contact your Administrator.',
        );
      }

      if (profile.isPending) {
        await FirebaseAuth.instance.signOut();
        _currentProfile = null;
        return const AuthSignInResult(
          success: false,
          isPendingApproval: true,
          errorMessage:
              'Your signup request is still waiting for Admin approval. Please try again once approved.',
        );
      }

      if (profile.isRejected) {
        await FirebaseAuth.instance.signOut();
        _currentProfile = null;
        return const AuthSignInResult(
          success: false,
          errorMessage:
              'Your signup request was declined by the Administrator.',
        );
      }

      if (!profile.active) {
        await FirebaseAuth.instance.signOut();
        _currentProfile = null;
        return const AuthSignInResult(
          success: false,
          errorMessage:
              'Your account has been disabled. Please contact your Administrator.',
        );
      }

      final bool justApproved =
          profile.status == 'approved' && !profile.approvalNotified;
      if (justApproved) {
        try {
          await rtdbPut(
            '/vijaya_holding/users/${user.uid}/approval_notified.json',
            true,
            timeout: const Duration(seconds: 6),
          );
        } catch (e) {
          debugPrint('approval_notified update notice: $e');
        }
      }

      final updatedProfile = AppUserProfile(
        uid: profile.uid,
        username: profile.username,
        email: profile.email,
        role: profile.role,
        active: profile.active,
        status: profile.status,
        approvalNotified: true,
      );
      await _persistProfile(updatedProfile);
      return AuthSignInResult(
        success: true,
        profile: updatedProfile,
        justApproved: justApproved,
      );
    } on FirebaseAuthException catch (e) {
      String msg = 'Invalid email or password.';
      switch (e.code) {
        case 'user-not-found':
        case 'wrong-password':
        case 'invalid-credential':
          msg = 'Invalid email or password. Please check your credentials.';
          break;
        case 'invalid-email':
          msg = 'Please enter a valid email address.';
          break;
        case 'user-disabled':
          msg = 'This account has been disabled. Contact Administrator.';
          break;
        case 'too-many-requests':
          msg = 'Too many failed attempts. Please wait a moment and try again.';
          break;
        case 'network-request-failed':
          msg = 'Network error. Please check your internet connection.';
          break;
        default:
          if (e.message != null && e.message!.trim().isNotEmpty) {
            msg = e.message!.trim();
          }
      }
      return AuthSignInResult(success: false, errorMessage: msg);
    } catch (e) {
      debugPrint('FirebaseAuthHelper.signInWithEmailAndPassword error: $e');
      return AuthSignInResult(
        success: false,
        errorMessage: 'Sign in failed: $e',
      );
    }
  }

  /// Restores an existing authenticated Firebase session on app startup.
  /// Signs out any legacy anonymous session and refreshes the live role/active status.
  static Future<AppUserProfile?> restoreSession() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      _currentProfile = null;
      return null;
    }

    if (user.isAnonymous) {
      try {
        await FirebaseAuth.instance.signOut();
      } catch (_) {}
      _currentProfile = null;
      return null;
    }

    // Load cached profile immediately so offline startup works cleanly
    AppUserProfile? cachedProfile;
    try {
      await _storage.ready;
      final cachedUid =
          (_storage.getItem('user_id') ?? _storage.getItem('userId') ?? '')
              .toString()
              .trim();
      final cachedName =
          (_storage.getItem('user_name') ?? _storage.getItem('name') ?? '')
              .toString()
              .trim();
      final cachedEmail =
          (_storage.getItem('email') ?? user.email ?? '').toString().trim();
      final cachedRole = _storage.getItem('role');
      if (cachedUid == user.uid && cachedName.isNotEmpty) {
        cachedProfile = AppUserProfile(
          uid: user.uid,
          username: cachedName,
          email: cachedEmail,
          role: isMasterAdminEmail(cachedEmail)
              ? UserRole.admin
              : UserRole.fromString(cachedRole),
          active: true,
          status: 'approved',
          approvalNotified: true,
        );
        _currentProfile = cachedProfile;
      }
    } catch (_) {}

    // Refresh live profile from RTDB (role / active status changes take effect)
    try {
      final liveProfile = await _loadOrBootstrapProfile(user);
      if (liveProfile != null) {
        if (!liveProfile.active || liveProfile.isPending || liveProfile.isRejected) {
          await signOut();
          return null;
        }
        await _persistProfile(liveProfile);
        return liveProfile;
      }
    } catch (e) {
      debugPrint('FirebaseAuthHelper.restoreSession offline notice: $e');
    }

    if (cachedProfile != null) {
      return cachedProfile;
    }

    // Fallback minimal profile if offline on first check
    final fallbackEmail = (user.email ?? '').trim();
    final isMaster = isMasterAdminEmail(fallbackEmail);
    final fallbackName = (user.displayName ?? '').trim().isNotEmpty
        ? user.displayName!.trim()
        : (isMaster
            ? 'Admin'
            : (fallbackEmail.contains('@')
                ? fallbackEmail.split('@').first
                : 'User'));
    final fallback = AppUserProfile(
      uid: user.uid,
      username: fallbackName,
      email: fallbackEmail,
      role: isMaster ? UserRole.admin : UserRole.staff,
      active: true,
      status: 'approved',
      approvalNotified: true,
    );
    await _persistProfile(fallback);
    return fallback;
  }

  /// Signs out from Firebase Auth and clears local session storage.
  static Future<void> signOut() async {
    _currentProfile = null;
    try {
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      debugPrint('FirebaseAuthHelper.signOut notice: $e');
    }
    try {
      await _storage.ready;
      await _storage.clear();
    } catch (_) {}
  }

  static Future<AppUserProfile?> _loadOrBootstrapProfile(User user) async {
    final userEmail = (user.email ?? '').trim();
    final bool isMaster = isMasterAdminEmail(userEmail);

    final resp = await rtdbGet(
      '/vijaya_holding/users/${user.uid}.json',
      timeout: const Duration(seconds: 8),
    );
    if (resp.statusCode == 200) {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map) {
        final parsed = AppUserProfile.fromMap(decoded, fallbackUid: user.uid);
        // Ensure Master Admin (wijayaadmin@gmail.com) is always active admin
        if (isMaster && (parsed.role != UserRole.admin || !parsed.active || parsed.status != 'approved')) {
          final now = DateTime.now().millisecondsSinceEpoch;
          final enforced = AppUserProfile(
            uid: user.uid,
            username: parsed.username.isNotEmpty ? parsed.username : 'Admin',
            email: userEmail,
            role: UserRole.admin,
            active: true,
            status: 'approved',
            approvalNotified: true,
          );
          await rtdbPatch(
            '/vijaya_holding/users/${user.uid}.json',
            {
              ...enforced.toMap(),
              'updated_at': now,
            },
            timeout: const Duration(seconds: 8),
          );
          return enforced;
        }
        return parsed;
      }

      // Always auto-create Master Admin profile for wijayaadmin@gmail.com
      if (isMaster) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final username = (user.displayName ?? '').trim().isNotEmpty
            ? user.displayName!.trim()
            : 'Admin';
        final masterProfile = AppUserProfile(
          uid: user.uid,
          username: username,
          email: userEmail,
          role: UserRole.admin,
          active: true,
          status: 'approved',
          approvalNotified: true,
        );
        await rtdbPut(
          '/vijaya_holding/users/${user.uid}.json',
          {
            ...masterProfile.toMap(),
            'created_at': now,
            'updated_at': now,
            'created_by': username,
            'updated_by': username,
          },
          timeout: const Duration(seconds: 8),
        );
        return masterProfile;
      }

      // Profile missing for this uid: check if users node is completely empty (initial admin bootstrap)
      final allResp = await rtdbGet(
        '/vijaya_holding/users.json',
        queryParameters: const {'shallow': 'true'},
        timeout: const Duration(seconds: 8),
      );
      if (allResp.statusCode == 200) {
        final allDecoded = jsonDecode(allResp.body);
        if (allDecoded == null || (allDecoded is Map && allDecoded.isEmpty)) {
          final username = (user.displayName ?? '').trim().isNotEmpty
              ? user.displayName!.trim()
              : (userEmail.contains('@') ? userEmail.split('@').first : 'Admin');
          final now = DateTime.now().millisecondsSinceEpoch;
          final bootstrap = AppUserProfile(
            uid: user.uid,
            username: username,
            email: userEmail,
            role: UserRole.admin,
            active: true,
            status: 'approved',
            approvalNotified: true,
          );
          await rtdbPut(
            '/vijaya_holding/users/${user.uid}.json',
            {
              ...bootstrap.toMap(),
              'created_at': now,
              'updated_at': now,
              'created_by': username,
              'updated_by': username,
            },
            timeout: const Duration(seconds: 8),
          );
          return bootstrap;
        }
      }
      return null;
    }
    throw Exception('Failed to load user profile (HTTP ${resp.statusCode})');
  }

  static Future<void> _persistProfile(AppUserProfile profile) async {
    _currentProfile = profile;
    try {
      await _storage.ready;
      await _storage.setItem('user_id', profile.uid);
      await _storage.setItem('userId', profile.uid);
      await _storage.setItem('user_name', profile.username);
      await _storage.setItem('name', profile.username);
      await _storage.setItem('userName', profile.username);
      await _storage.setItem('email', profile.email);
      await _storage.setItem('role', profile.role.key);
      await _storage.setItem('sId', profile.role.displayLabel);
      await _storage.setItem('token', profile.uid);
      await _storage.setItem('tenant', 'WIJAYA');
    } catch (e) {
      debugPrint('FirebaseAuthHelper._persistProfile notice: $e');
    }
  }

  /// Returns a valid Firebase ID token for the currently signed-in user.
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

  /// Authenticated RTDB REST DELETE with automatic single retry on HTTP 401.
  static Future<http.Response> rtdbDelete(
    String path, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final uri = await buildRtdbUri(path);
    final resp = await http.delete(uri).timeout(timeout);
    if (resp.statusCode == 401) {
      final retryUri = await buildRtdbUri(path, forceRefreshToken: true);
      return await http.delete(retryUri).timeout(timeout);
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
