import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qfix_nitmo_new/helper/centauth_sso_service.dart';

void main() {
  group('CentAuthSsoService.resolveBaseUrl', () {
    test('builds live tenant URL when customBaseUrl is empty', () {
      expect(
        CentAuthSsoService.resolveBaseUrl(tenant: 'Wijaya'),
        'https://qfix.wijaya.go.digitable.io',
      );
    });

    test('uses custom local dev URL and strips trailing slash', () {
      expect(
        CentAuthSsoService.resolveBaseUrl(
          tenant: 'wijaya',
          customBaseUrl: 'http://192.168.1.25:3007/',
        ),
        'http://192.168.1.25:3007',
      );
    });
  });

  group('CentAuthSsoService.validateCallbackUri', () {
    test('extracts code and state when state matches', () {
      final uri = Uri.parse(
        'qfix://callback/qfix-app/callback?code=auth_code_123&state=state_abc',
      );
      final res = CentAuthSsoService.validateCallbackUri(
        callbackUri: uri,
        expectedState: 'state_abc',
      );
      expect(res['code'], 'auth_code_123');
      expect(res['state'], 'state_abc');
    });

    test('throws FormatException when state does not match', () {
      final uri = Uri.parse(
        'qfix://callback/qfix-app/callback?code=auth_code_123&state=wrong_state',
      );
      expect(
        () => CentAuthSsoService.validateCallbackUri(
          callbackUri: uri,
          expectedState: 'state_abc',
        ),
        throwsFormatException,
      );
    });

    test('throws FormatException when OAuth error is returned', () {
      final uri = Uri.parse(
        'qfix://callback/qfix-app/callback?error=access_denied&error_description=User+denied',
      );
      expect(
        () => CentAuthSsoService.validateCallbackUri(
          callbackUri: uri,
          expectedState: 'state_abc',
        ),
        throwsFormatException,
      );
    });

    test('throws FormatException when code is missing', () {
      final uri = Uri.parse(
        'qfix://callback/qfix-app/callback?state=state_abc',
      );
      expect(
        () => CentAuthSsoService.validateCallbackUri(
          callbackUri: uri,
          expectedState: 'state_abc',
        ),
        throwsFormatException,
      );
    });
  });

  group('SsoUser', () {
    test('normalizes roles and displayName cleanly', () {
      final rootUser = SsoUser.fromJson(
        {
          'id': 'u1',
          'username': 'kamal',
          'fullName': 'Kamal Perera',
          'email': 'kamal@wijaya.lk',
          'role': 'staff',
          'status': 'active',
          'permissions': ['stock:inward'],
        },
        isRootUser: true,
      );
      expect(rootUser.displayName, 'Kamal Perera');
      expect(rootUser.normalizedRole, 'admin');
      expect(rootUser.permissions, ['stock:inward']);

      final manager = SsoUser.fromJson({
        'id': 'u2',
        'username': 'nimal',
        'email': 'nimal@wijaya.lk',
        'role': 'Stock Manager',
      });
      expect(manager.displayName, 'nimal');
      expect(manager.normalizedRole, 'stock_manager');
    });
  });

  group('CentAuthSsoService.exchangeCodeForSession', () {
    test('returns pending result on 403 status=pending', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.path, '/sso/mobile-callback');
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        expect(payload['code'], 'c1');
        expect(payload['state'], 's1');
        expect(payload['verifier'], 'v1');
        expect(payload['tenant'], 'wijaya');

        return http.Response(
          jsonEncode({
            'success': false,
            'status': 'pending',
            'message':
                'Your account is pending administrator approval in QFix Settings.',
            'tenant': 'wijaya',
            'user': {
              'id': 'u99',
              'username': 'newuser',
              'fullName': 'New User',
              'email': 'new@wijaya.lk',
              'role': 'staff',
              'status': 'pending',
            },
          }),
          403,
          headers: {'content-type': 'application/json'},
        );
      });

      final result = await CentAuthSsoService.exchangeCodeForSession(
        baseUrl: 'http://192.168.1.10:3007',
        code: 'c1',
        state: 's1',
        verifier: 'v1',
        tenant: 'wijaya',
        client: mockClient,
      );

      expect(result.success, isFalse);
      expect(result.isPending, isTrue);
      expect(result.user?.email, 'new@wijaya.lk');
      expect(result.message, contains('pending administrator approval'));
    });

    test('returns deactivated result on 403 without pending status', () async {
      final mockClient = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'success': false,
            'status': 'inactive',
            'message': 'Account deactivated by administrator.',
          }),
          403,
          headers: {'content-type': 'application/json'},
        );
      });

      final result = await CentAuthSsoService.exchangeCodeForSession(
        baseUrl: 'https://qfix.wijaya.go.digitable.io',
        code: 'c2',
        state: 's2',
        verifier: 'v2',
        tenant: 'wijaya',
        client: mockClient,
      );

      expect(result.success, isFalse);
      expect(result.isPending, isFalse);
      expect(result.isDeactivated, isTrue);
      expect(result.message, 'Account deactivated by administrator.');
    });
  });
}
