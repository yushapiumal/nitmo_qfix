import 'package:flutter/src/widgets/framework.dart';
import 'package:qfix_nitmo_new/screens/manageGRNScreen/devices/mobileGRNScreen.dart';
import 'package:qfix_nitmo_new/screens/manageGRNScreen/devices/tabletGRNScreen.dart';
import 'package:qfix_nitmo_new/ui/responsiveLayout.dart';

class ManageGRNScreen extends StatelessWidget {
  static String routeName = "/manage-grn";
  const ManageGRNScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ResponsiveLayout(
      mobileBody: MobileGRNScreen(),
      tabletBody: TabletGRNScreen(),
    );
  }
}
