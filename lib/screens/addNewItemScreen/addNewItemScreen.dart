import 'package:flutter/material.dart';
import 'package:qfix_nitmo_new/screens/addNewItemScreen/devices/mobileNewItemScreen.dart';
import 'package:qfix_nitmo_new/screens/addNewItemScreen/devices/tabletNewItemScreen.dart';
import 'package:qfix_nitmo_new/ui/responsiveLayout.dart';

class AddNewItemScreen extends StatelessWidget {
  static String routeName = "/new-item";
  final Map<String, dynamic>? itemToEdit;
  final String? editKey;
  final bool isClone;

  const AddNewItemScreen({
    Key? key,
    this.itemToEdit,
    this.editKey,
    this.isClone = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final routeArgs =
        ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;

    final Map<String, dynamic>? item =
        itemToEdit ?? (routeArgs?['item'] as Map<String, dynamic>?);
    final bool clone = isClone || (routeArgs?['isClone'] == true);
    if (clone && item != null) {
      item.remove('photo_url');
    }
    final String? key =
        clone ? null : (editKey ?? routeArgs?['key']?.toString());

    return ResponsiveLayout(
      mobileBody: MobileNewItemScreen(
        itemToEdit: item,
        editKey: key,
        isClone: clone,
      ),
      tabletBody: TabletNewItemScreen(
        itemToEdit: item,
        editKey: key,
        isClone: clone,
      ),
    );
  }
}
