import 'package:flutter/material.dart';
import 'package:qfix_nitmo_new/screens/loginScreen/devices/mobileLogin.dart';
import 'package:qfix_nitmo_new/screens/loginScreen/devices/ssoLoginView.dart';
import 'package:qfix_nitmo_new/screens/loginScreen/devices/tabletLogin.dart';
import 'package:qfix_nitmo_new/ui/responsiveLayout.dart';

class LoginScreen extends StatelessWidget {
  static String routeName = "/login";

  /// Active authentication mode: CentAuth Mobile SSO replaces Firebase login UI
  /// while keeping the existing Firebase login implementation untouched.
  static const bool useCentAuthSso = true;

  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (useCentAuthSso) {
      return const ResponsiveLayout(
        mobileBody: SsoLoginView(isTablet: false),
        tabletBody: SsoLoginView(isTablet: true),
      );
    }
    return const ResponsiveLayout(
      mobileBody: MobileLogin(),
      tabletBody: TabletLogin(),
    );
  }
}
