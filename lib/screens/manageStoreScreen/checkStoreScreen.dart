import 'package:flutter/src/widgets/framework.dart';
import 'package:qfix_nitmo_new/ui/responsiveLayout.dart';


import 'devices/mobileStoreScreen.dart';
import 'devices/tabletStoreScreen.dart';

class CheckStoreScreen extends StatelessWidget {
  static String routeName = "/manage-store";
  const CheckStoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ResponsiveLayout(
      mobileBody: MobileStoreScreen(),
      tabletBody: TabletStoreScreen(),
    );
  }
}
