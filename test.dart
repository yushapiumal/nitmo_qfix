// class _ItemsKitsPageState extends State<ItemsKitsPage> {
//   @override
//   Widget build(BuildContext context) {
//     return SingleChildScrollView(
//       padding: const EdgeInsets.all(16.0),
//       child: Column(
//         crossAxisAlignment: CrossAxisAlignment.stretch,
//         children: [
//           Card(
//             elevation: 2,
//             child: Padding(
//               padding: const EdgeInsets.all(16.0),
//               child: Column(
//                 crossAxisAlignment: CrossAxisAlignment.stretch,
//                 children: [
//                   if (widget.selectedGroup == 'kit') ...[
//                     Text(
//                       'Select Kits',
//                       style: Theme.of(context).textTheme.titleLarge?.copyWith(
//                             fontWeight: FontWeight.bold,
//                             color: Theme.of(context).primaryColor,
//                           ),
//                     ),
//                   ] else if (widget.selectedGroup == 'item') ...[
//                     Text(
//                       'Select Items',
//                       style: Theme.of(context).textTheme.titleLarge?.copyWith(
//                             fontWeight: FontWeight.bold,
//                             color: Theme.of(context).primaryColor,
//                           ),
//                     ),
//                   ],
//                   const SizedBox(height: 16),
//                   if (widget.availableItems.isEmpty && widget.availableKits.isEmpty && !widget.isLoading)
//                     const Center(
//                       child: Text(
//                         'No items or kits available',
//                         style: TextStyle(color: Colors.grey),
//                       ),
//                     )
//                   else ...[
//                     if (widget.selectedGroup == 'kit') ...[
//                       ElevatedButton.icon(
//                         icon: const Icon(Icons.add, color: Colors.white),
//                         label: const Text(
//                           'Add Kit',
//                           style: TextStyle(color: Colors.white),
//                         ),
//                         onPressed: widget.availableKits.isNotEmpty ? () => widget.onAddItemRow(context, isKit: true) : null,
//                         style: ElevatedButton.styleFrom(
//                           backgroundColor: Colors.blue,
//                           padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
//                         ),
//                       ),
//                     ] else if (widget.selectedGroup == 'item') ...[
//                       ElevatedButton.icon(
//                         icon: const Icon(Icons.add, color: Colors.white),
//                         label: const Text(
//                           'Add Item',
//                           style: TextStyle(color: Colors.white),
//                         ),
//                         onPressed: widget.availableItems.isNotEmpty ? () => widget.onAddItemRow(context, isKit: false) : null,
//                         style: ElevatedButton.styleFrom(
//                           backgroundColor: Colors.blue,
//                           padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
//                         ),
//                       ),
//                     ],
//                   ],
//                 ],
//               ),
//             ),
//           ),
//           const SizedBox(height: 16),
//           ListView.builder(
//             key: const ValueKey('selectedItemsList'),
//             shrinkWrap: true,
//             physics: const NeverScrollableScrollPhysics(),
//             itemCount: widget.selectedItems.where((item) => item.item != null && item.quantity > 0).length,
//             itemBuilder: (context, index) {
//               final validItems = widget.selectedItems
//                   .asMap()
//                   .entries
//                   .where((entry) => entry.value.item != null && entry.value.quantity > 0)
//                   .toList();
//               final selectedItem = validItems[index].value;
//               final originalIndex = validItems[index].key;
//               final isKit = selectedItem.item is Kit;
//               final kitItems = isKit ? (selectedItem.item as Kit).kitItems : null;
//               return Card(
//                 elevation: 2,
//                 margin: const EdgeInsets.only(bottom: 8.0),
//                 child: Padding(
//                   padding: const EdgeInsets.all(16.0),
//                   child: Column(
//                     crossAxisAlignment: CrossAxisAlignment.start,
//                     children: [
//                       Row(
//                         children: [
//                           Expanded(
//                             child: Column(
//                               crossAxisAlignment: CrossAxisAlignment.start,
//                               children: [
//                                 InkWell(
//                                   onTap: widget.documentType.toLowerCase() == 'invoice' &&
//                                           widget.selectedGroup != 'kit' &&
//                                           selectedItem.item!.itemModel.isNotEmpty &&
//                                           selectedItem.item!.itemModel != 'N/A'
//                                       ? () async {
//                                           if (selectedItem.serialNumbers.isEmpty) {
//                                             await widget.fetchSerialNumbers(originalIndex, selectedItem.item!.itemModel);
//                                           }
//                                           final updatedItem = widget.selectedItems[originalIndex];
//                                           if (updatedItem.serialNumbers.isEmpty) {
//                                             Fluttertoast.showToast(
//                                               msg: 'This item is not in stock',
//                                               toastLength: Toast.LENGTH_SHORT,
//                                               gravity: ToastGravity.BOTTOM,
//                                               backgroundColor: Colors.orange,
//                                               textColor: Colors.white,
//                                               fontSize: 16.0,
//                                             );
//                                           } else {
//                                             widget.onSerialNumberTap(context, updatedItem, originalIndex);
//                                           }
//                                         }
//                                       : null,
//                                   child: Text(
//                                     selectedItem.item!.itemName,
//                                     style: TextStyle(
//                                       fontWeight: FontWeight.bold,
//                                       fontSize: 16,
//                                       decoration: widget.documentType.toLowerCase() == 'invoice' &&
//                                               widget.selectedGroup != 'kit' &&
//                                               selectedItem.item!.itemModel.isNotEmpty &&
//                                               selectedItem.item!.itemModel != 'N/A'
//                                           ? TextDecoration.underline
//                                           : null,
//                                     ),
//                                     overflow: TextOverflow.ellipsis,
//                                   ),
//                                 ),
//                                 const SizedBox(height: 8),
//                                 Text(
//                                   'Description: ${selectedItem.item!.itemName}',
//                                   style: const TextStyle(fontSize: 14),
//                                   overflow: TextOverflow.ellipsis,
//                                 ),
//                                 const SizedBox(height: 4),
//                                 Text(
//                                   'Stock: ${selectedItem.item!.itemQuantity}',
//                                   style: const TextStyle(fontSize: 14),
//                                 ),
//                                 const SizedBox(height: 4),
//                                 Text(
//                                   'Tag: ${selectedItem.item!.itemTag.isEmpty ? 'N/A' : selectedItem.item!.itemTag}',
//                                   style: const TextStyle(fontSize: 14),
//                                 ),
//                                 if (isKit) ...[
//                                   const SizedBox(height: 4),
//                                   Text(
//                                     'Price (${widget.selectedPriceType ?? 'retail'}): Rs${selectedItem.getSelectedPrice(widget.selectedPriceType ?? 'retail').toStringAsFixed(2)}',
//                                     style: const TextStyle(fontSize: 14),
//                                   ),
//                                   if (kitItems != null && kitItems.isNotEmpty) ...[
//                                     const SizedBox(height: 8),
//                                     const Text(
//                                       'Items in Kit:',
//                                       style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
//                                     ),
//                                     ...kitItems.entries.toList().asMap().entries.map((entry) {
//                                       final subIndex = entry.key;
//                                       final kitItem = entry.value.value;
//                                       final kitItemSelected = selectedItem.subItems != null && subIndex < selectedItem.subItems!.length
//                                           ? selectedItem.subItems![subIndex]
//                                           : SelectedItem(
//                                               item: kitItem,
//                                               quantity: kitItem.itemQuantity,
//                                               serialNumbers: [],
//                                               selectedSerialNumbers: [],
//                                             );
//                                       return Padding(
//                                         padding: const EdgeInsets.only(left: 8.0, top: 4.0),
//                                         child: Column(
//                                           crossAxisAlignment: CrossAxisAlignment.start,
//                                           children: [
//                                             GestureDetector(
//                                               onTap: () {
//                                                 setState(() {
//                                                   selectedItem.subItems ??= [];
//                                                   if (subIndex >= selectedItem.subItems!.length) {
//                                                     selectedItem.subItems!.add(SelectedItem(
//                                                       item: kitItem,
//                                                       quantity: kitItem.itemQuantity,
//                                                       serialNumbers: [],
//                                                       selectedSerialNumbers: [],
//                                                     ));
//                                                   }
//                                                 });
//                                                 Navigator.push(
//                                                   context,
//                                                   MaterialPageRoute(
//                                                     builder: (context) => AddItemPage(
//                                                       availableItems: widget.availableItems,
//                                                       selectedGroup: 'item',
//                                                       selectedPriceType: widget.selectedPriceType,
//                                                       documentType: widget.documentType,
//                                                       onItemSelected: (SelectedItem newItem) {
//                                                         setState(() {
//                                                           selectedItem.subItems ??= [];
//                                                           selectedItem.subItems![subIndex] = newItem; // Update existing sub-item
//                                                         });
//                                                         print('After onItemSelected: subItems[$subIndex]=${selectedItem.subItems![subIndex].toJson()}');
//                                                         Navigator.pop(context);
//                                                       },
//                                                       onSerialNumberTap: (SelectedItem item) async {
//                                                         if (item.quantity == 0) {
//                                                           Fluttertoast.showToast(
//                                                             msg: 'Please enter a valid quantity first',
//                                                             toastLength: Toast.LENGTH_SHORT,
//                                                             gravity: ToastGravity.BOTTOM,
//                                                             backgroundColor: Colors.red,
//                                                             textColor: Colors.white,
//                                                             fontSize: 16.0,
//                                                           );
//                                                           return;
//                                                         }
//                                                         if (item.serialNumbers.isEmpty) {
//                                                           Fluttertoast.showToast(
//                                                             msg: 'This item is not in stock',
//                                                             toastLength: Toast.LENGTH_SHORT,
//                                                             gravity: ToastGravity.BOTTOM,
//                                                             backgroundColor: Colors.orange,
//                                                             textColor: Colors.white,
//                                                             fontSize: 16.0,
//                                                           );
//                                                           return;
//                                                         }
//                                                         // Update sub-item with scanned serial numbers
//                                                         setState(() {
//                                                           selectedItem.subItems ??= [];
//                                                           if (subIndex >= selectedItem.subItems!.length) {
//                                                             selectedItem.subItems!.add(item);
//                                                           } else {
//                                                             selectedItem.subItems![subIndex] = item;
//                                                           }
//                                                         });
//                                                         print('onSerialNumberTap: item.serialNumbers=${item.serialNumbers}, selectedSerialNumbers=${item.selectedSerialNumbers}');
//                                                         print('After onSerialNumberTap: subItems[$subIndex]=${selectedItem.subItems![subIndex].toJson()}');
//                                                         await widget.onSerialNumberTap(context, item, originalIndex, subItemIndex: subIndex);
//                                                       },
//                                                       fetchSerialNumbers: (String itemModel) async {
//                                                         await widget.fetchSerialNumbers(originalIndex, itemModel, subItemIndex: subIndex);
//                                                         return selectedItem.subItems != null && subIndex < selectedItem.subItems!.length
//                                                             ? selectedItem.subItems![subIndex].serialNumbers
//                                                             : [];
//                                                       },
//                                                       initialItemName: kitItem.itemDescription,
//                                                       initialItemModel: kitItem.itemModel,
//                                                       selectedItem: kitItemSelected, // Pass existing sub-item
//                                                     ),
//                                                   ),
//                                                 );
//                                               },
//                                               child: Text(
//                                                 '- ${kitItem.itemDescription}',
//                                                 style: const TextStyle(
//                                                   fontWeight: FontWeight.w600,
//                                                   fontSize: 14,
//                                                   decoration: TextDecoration.underline,
//                                                 ),
//                                                 overflow: TextOverflow.ellipsis,
//                                               ),
//                                             ),
//                                           ],
//                                         ),
//                                       );
//                                     }),
//                                   ],
//                                 ] else ...[
//                                   const SizedBox(height: 8),
//                                   Text(
//                                     'Quantity: ${selectedItem.quantity}',
//                                     style: const TextStyle(fontSize: 14),
//                                   ),
//                                   if (widget.documentType.toLowerCase() == 'invoice' &&
//                                       widget.selectedGroup != 'kit' &&
//                                       selectedItem.item!.itemModel.isNotEmpty &&
//                                       selectedItem.item!.itemModel != 'N/A') ...[
//                                     const SizedBox(height: 8),
//                                     InkWell(
//                                       onTap: () async {
//                                         if (selectedItem.serialNumbers.isEmpty) {
//                                           await widget.fetchSerialNumbers(originalIndex, selectedItem.item!.itemModel);
//                                         }
//                                         final updatedItem = widget.selectedItems[originalIndex];
//                                         if (updatedItem.serialNumbers.isEmpty) {
//                                           Fluttertoast.showToast(
//                                             msg: 'This item is not in stock',
//                                             toastLength: Toast.LENGTH_SHORT,
//                                             gravity: ToastGravity.BOTTOM,
//                                             backgroundColor: Colors.orange,
//                                             textColor: Colors.white,
//                                             fontSize: 16.0,
//                                           );
//                                         } else {
//                                           widget.onSerialNumberTap(context, updatedItem, originalIndex);
//                                         }
//                                       },
//                                       child: Container(
//                                         padding: const EdgeInsets.all(8),
//                                         decoration: BoxDecoration(
//                                           color: selectedItem.selectedSerialNumbers.isNotEmpty
//                                               ? Colors.yellow
//                                               : Colors.grey.shade200,
//                                           borderRadius: BorderRadius.circular(4),
//                                         ),
//                                         child: Text(
//                                           selectedItem.serialNumbers.isEmpty
//                                               ? 'No serial numbers available'
//                                               : 'S/N: ${selectedItem.selectedSerialNumbers.isEmpty ? 'Tap to scan' : selectedItem.selectedSerialNumbers.join(', ')}',
//                                           style: const TextStyle(
//                                             fontSize: 14,
//                                             fontWeight: FontWeight.bold,
//                                             color: Colors.black,
//                                           ),
//                                           overflow: TextOverflow.ellipsis,
//                                         ),
//                                       ),
//                                     ),
//                                   ],
//                                   const SizedBox(height: 8),
//                                   Text(
//                                     'Price (${widget.selectedPriceType ?? 'retail'}): Rs${selectedItem.getSelectedPrice(widget.selectedPriceType ?? 'retail').toStringAsFixed(2)}',
//                                     style: const TextStyle(fontSize: 14),
//                                   ),
//                                 ],
//                                 const SizedBox(height: 8),
//                                 Text(
//                                   'Total Price: Rs${(selectedItem.getSelectedPrice(widget.selectedPriceType ?? 'retail') * selectedItem.quantity).toStringAsFixed(2)}',
//                                   style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
//                                 ),
//                               ],
//                             ),
//                           ),
//                           IconButton(
//                             icon: const Icon(Icons.edit, color: Colors.blue),
//                             tooltip: 'Edit ${isKit ? 'Kit' : 'Item'}',
//                             onPressed: () => widget.onEditItemRow(context, selectedItem),
//                           ),
//                           IconButton(
//                             icon: const Icon(Icons.delete, color: Colors.red),
//                             tooltip: 'Remove ${isKit ? 'Kit' : 'Item'}',
//                             onPressed: () {
//                               print('Attempting to delete top-level item at originalIndex: $originalIndex at ${DateTime.now()}');
//                               widget.onRemoveItemRow(originalIndex);
//                             },
//                           ),
//                         ],
//                       ),
//                       if (isKit && widget.selectedGroup == 'kit') ...[
//                         const SizedBox(height: 8),
//                         Padding(
//                           padding: const EdgeInsets.only(left: 16.0),
//                           child: ElevatedButton.icon(
//                             icon: const Icon(Icons.add, color: Colors.white),
//                             label: const Text(
//                               'Add Item to Kit',
//                               style: TextStyle(color: Colors.white),
//                             ),
//                             onPressed: widget.availableItems.isNotEmpty
//                                 ? () => widget.onAddItemRow(context, isKit: false, parentKitIndex: originalIndex)
//                                 : null,
//                             style: ElevatedButton.styleFrom(
//                               backgroundColor: Colors.green,
//                               padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
//                             ),
//                           ),
//                         ),
//                         if (selectedItem.subItems != null && selectedItem.subItems!.isNotEmpty) ...[
//                           const SizedBox(height: 8),
//                           ListView.builder(
//                             shrinkWrap: true,
//                             physics: const NeverScrollableScrollPhysics(),
//                             itemCount: selectedItem.subItems!.length,
//                             itemBuilder: (context, subIndex) {
//                               final subItem = selectedItem.subItems![subIndex];
//                               if (subItem.item == null || subItem.quantity == 0) {
//                                 return const SizedBox();
//                               }
//                               return Padding(
//                                 padding: const EdgeInsets.only(left: 16.0, top: 8.0),
//                                 child: Card(
//                                   elevation: 1,
//                                   child: Padding(
//                                     padding: const EdgeInsets.all(8.0),
//                                     child: Row(
//                                       children: [
//                                         Expanded(
//                                           child: Column(
//                                             crossAxisAlignment: CrossAxisAlignment.start,
//                                             children: [
//                                               GestureDetector(
//                                                 onTap: () {
//                                                   Navigator.push(
//                                                     context,
//                                                     MaterialPageRoute(
//                                                       builder: (context) => AddItemPage(
//                                                         availableItems: widget.availableItems,
//                                                         selectedGroup: 'item',
//                                                         selectedPriceType: widget.selectedPriceType,
//                                                         documentType: widget.documentType,
//                                                         onItemSelected: (SelectedItem editedItem) {
//                                                           setState(() {
//                                                             selectedItem.subItems![subIndex] = editedItem;
//                                                           });
//                                                           print('After onItemSelected: subItems[$subIndex]=${selectedItem.subItems![subIndex].toJson()}');
//                                                           Navigator.pop(context);
//                                                         },
//                                                         onSerialNumberTap: (SelectedItem item) async {
//                                                           if (item.quantity == 0) {
//                                                             Fluttertoast.showToast(
//                                                               msg: 'Please enter a valid quantity first',
//                                                               toastLength: Toast.LENGTH_SHORT,
//                                                               gravity: ToastGravity.BOTTOM,
//                                                               backgroundColor: Colors.red,
//                                                               textColor: Colors.white,
//                                                               fontSize: 16.0,
//                                                             );
//                                                             return;
//                                                           }
//                                                           if (item.serialNumbers.isEmpty) {
//                                                             Fluttertoast.showToast(
//                                                               msg: 'This item is not in stock',
//                                                               toastLength: Toast.LENGTH_SHORT,
//                                                               gravity: ToastGravity.BOTTOM,
//                                                               backgroundColor: Colors.orange,
//                                                               textColor: Colors.white,
//                                                               fontSize: 16.0,
//                                                             );
//                                                             return;
//                                                           }
//                                                           // Update sub-item with scanned serial numbers
//                                                           setState(() {
//                                                             selectedItem.subItems![subIndex] = item;
//                                                           });
//                                                           print('onSerialNumberTap: item.serialNumbers=${item.serialNumbers}, selectedSerialNumbers=${item.selectedSerialNumbers}');
//                                                           print('After onSerialNumberTap: subItems[$subIndex]=${selectedItem.subItems![subIndex].toJson()}');
//                                                           await widget.onSerialNumberTap(context, item, originalIndex, subItemIndex: subIndex);
//                                                         },
//                                                         fetchSerialNumbers: (String itemModel) async {
//                                                           await widget.fetchSerialNumbers(originalIndex, itemModel, subItemIndex: subIndex);
//                                                           return subItem.serialNumbers;
//                                                         },
//                                                         selectedItem: subItem,
//                                                         initialItemName: subItem.item!.itemDescription,
//                                                         initialItemModel: subItem.item!.itemModel,
//                                                       ),
//                                                     ),
//                                                   );
//                                                 },
//                                                 child: Text(
//                                                   subItem.item!.itemDescription,
//                                                   style: const TextStyle(
//                                                     fontWeight: FontWeight.w600,
//                                                     fontSize: 14,
//                                                     decoration: TextDecoration.underline,
//                                                   ),
//                                                   overflow: TextOverflow.ellipsis

// ,
//                                                 ),
//                                               ),
//                                               const SizedBox(height: 4),
//                                               Text(
//                                                 'Quantity: ${subItem.quantity}',
//                                                 style: const TextStyle(fontSize: 12),
//                                               ),
//                                               const SizedBox(height: 4),
//                                               Text(
//                                                 'Model: ${subItem.item!.itemModel}',
//                                                 style: const TextStyle(fontSize: 12),
//                                               ),
//                                               if (widget.documentType.toLowerCase() == 'invoice' &&
//                                                   subItem.item!.itemModel.isNotEmpty &&
//                                                   subItem.item!.itemModel != 'N/A') ...[
//                                                 const SizedBox(height: 4),
//                                                 Text(
//                                                   'S/N: ${subItem.selectedSerialNumbers.isEmpty ? 'Not selected' : subItem.selectedSerialNumbers.join(', ')}',
//                                                   style: const TextStyle(fontSize: 12),
//                                                 ),
//                                               ],
//                                               const SizedBox(height: 4),
//                                               Text(
//                                                 'Price (${widget.selectedPriceType ?? 'retail'}): Rs${subItem.getSelectedPrice(widget.selectedPriceType ?? 'retail').toStringAsFixed(2)}',
//                                                 style: const TextStyle(fontSize: 12),
//                                               ),
//                                               const SizedBox(height: 4),
//                                               Text(
//                                                 'Total Price: Rs${(subItem.getSelectedPrice(widget.selectedPriceType ?? 'retail') * subItem.quantity).toStringAsFixed(2)}',
//                                                 style: const TextStyle(
//                                                   fontWeight: FontWeight.w600,
//                                                   fontSize: 12,
//                                                 ),
//                                               ),
//                                             ],
//                                           ),
//                                         ),
//                                         IconButton(
//                                           icon: const Icon(Icons.edit, color: Colors.blue, size: 20),
//                                           tooltip: 'Edit Item',
//                                           onPressed: () => widget.onEditItemRow(context, subItem, parentKitIndex: originalIndex),
//                                         ),
//                                         IconButton(
//                                           icon: const Icon(Icons.delete, color: Colors.red, size: 20),
//                                           tooltip: 'Remove Item',
//                                           onPressed: () => widget.onRemoveItemRow(subIndex, parentKitIndex: originalIndex),
//                                         ),
//                                       ],
//                                     ),
//                                   ),
//                                 ),
//                               );
//                             },
//                           ),
//                         ],
//                       ],
//                     ],
//                   ),
//                 ),
//               );
//             },
//           ),
//         ],
//       ),
//     );
//   }
// }












// class _AddItemPageState extends State<AddItemPage> {
//   final _formKey = GlobalKey<FormState>();
//   late SelectedItem _newItem;
//   String? _selectedItemId;
//   bool _isLoadingSerialNumbers = false;

//   @override
//   void initState() {
//     super.initState();
//     _newItem = widget.selectedItem != null
//         ? widget.selectedItem!.copy()
//         : SelectedItem();
//     print('AddItemPage initState: initialItemName=${widget.initialItemName}, initialItemModel=${widget.initialItemModel}');
    
//     if (widget.selectedItem != null) {
//       // For editing existing sub-item
//       _selectedItemId = widget.availableItems.any((item) => item.id == widget.selectedItem!.item?.id)
//           ? widget.selectedItem!.item?.id
//           : null;
//       _newItem.quantity = widget.selectedItem!.quantity;
//       _newItem.quantityController.text = widget.selectedItem!.quantity.toString();
//       print('Selected item: ${_newItem.item?.toJson()}, quantity: ${_newItem.quantity}');
//       _fetchSerialNumbersIfNeeded();
//     } else if (widget.initialItemName != null || widget.initialItemModel != null) {
//       // For kit items or new items
//       final initialItem = widget.availableItems.firstWhere(
//         (item) =>
//             item.itemDescription == widget.initialItemName ||
//             item.itemModel == widget.initialItemModel,
//         orElse: () => widget.availableItems.isNotEmpty
//             ? widget.availableItems.first
//             : Item(
//                 id: '',
//                 itemName: '',
//                 itemDescription: '',
//                 itemQuantity: 0,
//                 itemModel: '',
//                 itemTag: '',
//                 itemRetailPrice: 0,
//                 itemsPeriodPrice: {},
//               ),
//       );
//       if (initialItem.id.isNotEmpty) {
//         _selectedItemId = initialItem.id;
//         _newItem.item = initialItem;
//         // Use kit item's quantity if available, else default to 1
//         final kitItemQuantity = widget.selectedItem?.quantity ?? initialItem.itemQuantity;
//         _newItem.quantity = kitItemQuantity > 0 ? kitItemQuantity : 1;
//         _newItem.quantityController.text = _newItem.quantity.toString();
//         print('Initial item selected: ${initialItem.toJson()}, quantity: ${_newItem.quantity}');
//         _fetchSerialNumbersIfNeeded();
//       } else {
//         print('No matching item found in availableItems for initialItemName: ${widget.initialItemName}, initialItemModel: ${widget.initialItemModel}');
//         print('Available items: ${widget.availableItems.map((item) => {'id': item.id, 'description': item.itemDescription, 'model': item.itemModel}).toList()}');
//         _selectedItemId = null;
//       }
//     } else {
//       _newItem.quantity = 1;
//       _newItem.quantityController.text = '1';
//     }
//   }

//   void _fetchSerialNumbersIfNeeded() async {
//     if (widget.documentType.toLowerCase() == 'invoice' &&
//         widget.selectedGroup != 'kit' &&
//         _newItem.item != null &&
//         _newItem.item!.itemModel.isNotEmpty &&
//         _newItem.item!.itemModel != 'N/A' &&
//         _newItem.serialNumbers.isEmpty) {
//       setState(() {
//         _isLoadingSerialNumbers = true;
//       });
//       print('Initiating serial number fetch for itemModel: ${_newItem.item!.itemModel}');
//       try {
//         final serialNumbers = await widget.fetchSerialNumbers(_newItem.item!.itemModel);
//         print('Fetched serial numbers for ${_newItem.item!.itemModel}: $serialNumbers');
//         setState(() {
//           _newItem.serialNumbers = serialNumbers;
//           _isLoadingSerialNumbers = false;
//         });
//       } catch (e) {
//         print('Error fetching serial numbers for ${_newItem.item!.itemModel}: $e');
//         setState(() {
//           _isLoadingSerialNumbers = false;
//           _newItem.serialNumbers = [];
//         });
//         Fluttertoast.showToast(
//           msg: 'Failed to fetch serial numbers',
//           toastLength: Toast.LENGTH_SHORT,
//           gravity: ToastGravity.BOTTOM,
//           backgroundColor: Colors.red,
//           textColor: Colors.white,
//           fontSize: 16.0,
//         );
//       }
//     } else {
//       print('Skipping serial number fetch: documentType=${widget.documentType}, selectedGroup=${widget.selectedGroup}, item=${_newItem.item?.itemModel}');
//     }
//   }

//   @override
//   void dispose() {
//     if (widget.selectedItem == null) {
//       _newItem.quantityController.dispose();
//     }
//     super.dispose();
//   }

//   void _onItemChanged(String? newId) async {
//     setState(() {
//       if (newId != null && widget.availableItems.any((item) => item.id == newId)) {
//         final selected = widget.availableItems.firstWhere((item) => item.id == newId);
//         _newItem.item = selected;
//         _selectedItemId = newId;
//         if (widget.selectedItem == null) {
//           _newItem.quantity = 1;
//           _newItem.quantityController.text = '1';
//           _newItem.serialNumbers = [];
//           _newItem.selectedSerialNumbers = [];
//         }
//       } else {
//         _newItem.item = null;
//         _selectedItemId = null;
//         _newItem.quantity = 0;
//         _newItem.quantityController.text = '';
//         _newItem.serialNumbers = [];
//         _newItem.selectedSerialNumbers = [];
//       }
//     });
//     print('Item changed to: ${_newItem.item?.toJson()}');
//     _fetchSerialNumbersIfNeeded();
//   }

//   void _onQuantityChanged(String value) {
//     setState(() {
//       final newQuantity = int.tryParse(value);
//       if (newQuantity != null && newQuantity > 0) {
//         _newItem.quantity = newQuantity;
//         if (_newItem.selectedSerialNumbers.length > newQuantity) {
//           _newItem.selectedSerialNumbers = _newItem.selectedSerialNumbers.sublist(0, newQuantity);
//         }
//       } else {
//         _newItem.quantity = 0;
//         _newItem.quantityController.text = '';
//         _newItem.selectedSerialNumbers = [];
//       }
//     });
//   }

//   Future<void> _onScanTap() async {
//     if (_newItem.quantity == 0) {
//       Fluttertoast.showToast(
//         msg: 'Please enter a valid quantity first',
//         toastLength: Toast.LENGTH_SHORT,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.red,
//         textColor: Colors.white,
//         fontSize: 16.0,
//       );
//       return;
//     }
//     if (_newItem.serialNumbers.isEmpty && !_isLoadingSerialNumbers) {
//       Fluttertoast.showToast(
//         msg: 'This item is not in stock',
//         toastLength: Toast.LENGTH_SHORT,
//         gravity: ToastGravity.BOTTOM,
//         backgroundColor: Colors.orange,
//         textColor: Colors.white,
//         fontSize: 16.0,
//       );
//       return;
//     }
//     print('Serial numbers before scan: ${_newItem.serialNumbers}');
//     await widget.onSerialNumberTap(_newItem);
//     // Update _newItem with scanned serial numbers
//     setState(() {
//       _newItem = _newItem.copy();
//     });
//   }

//   @override
//   Widget build(BuildContext context) {
//     print('Building AddItemPage: isLoadingSerialNumbers=$_isLoadingSerialNumbers, serialNumbers=${_newItem.serialNumbers}');
//     return Scaffold(
//       appBar: AppBar(
//         title: Text(
//             '${widget.selectedItem != null ? 'Edit' : 'Add'} ${widget.selectedGroup == 'kit' ? 'Kit' : 'Item'}'),
//         centerTitle: true,
//       ),
//       body: SingleChildScrollView(
//         padding: const EdgeInsets.all(16.0),
//         child: Card(
//           elevation: 2,
//           child: Padding(
//             padding: const EdgeInsets.all(16.0),
//             child: Form(
//               key: _formKey,
//               child: Column(
//                 crossAxisAlignment: CrossAxisAlignment.stretch,
//                 children: [
//                   Text(
//                     '${widget.selectedItem != null ? 'Edit' : 'Add'} ${widget.selectedGroup == 'kit' ? 'Kit' : 'Item'}',
//                     style: Theme.of(context).textTheme.titleLarge?.copyWith(
//                           fontWeight: FontWeight.bold,
//                           color: Theme.of(context).primaryColor,
//                         ),
//                   ),
//                   const SizedBox(height: 16),
//                   DropdownButtonFormField<String>(
//                     decoration: InputDecoration(
//                       labelText: widget.selectedGroup == 'kit' ? 'Select Kit' : 'Select Item',
//                       border: const OutlineInputBorder(),
//                     ),
//                     value: _selectedItemId,
//                     items: widget.availableItems.map((Item item) {
//                       return DropdownMenuItem<String>(
//                         value: item.id,
//                         child: Text(
//                           widget.selectedGroup == 'kit' ? item.itemName : item.itemDescription,
//                           overflow: TextOverflow.ellipsis,
//                         ),
//                       );
//                     }).toList(),
//                     onChanged: _onItemChanged,
//                     validator: (value) {
//                       if (value == null) {
//                         return 'Please select an ${widget.selectedGroup == 'kit' ? 'kit' : 'item'}';
//                       }
//                       return null;
//                     },
//                   ),
//                   if (widget.selectedGroup != 'kit') ...[
//                     const SizedBox(height: 16),
//                     TextFormField(
//                       controller: _newItem.quantityController,
//                       keyboardType: TextInputType.number,
//                       decoration: const InputDecoration(
//                         labelText: 'Quantity',
//                         border: OutlineInputBorder(),
//                         hintText: 'Qty',
//                       ),
//                       validator: (value) {
//                         if (_newItem.item == null) return null;
//                         if (value == null || value.isEmpty) {
//                           return 'Enter quantity';
//                         }
//                         final qty = int.tryParse(value);
//                         if (qty == null || qty <= 0) {
//                           return 'Invalid quantity';
//                         }
//                         if (qty > _newItem.item!.itemQuantity) {
//                           return 'Max ${_newItem.item!.itemQuantity}';
//                         }
//                         return null;
//                       },
//                       onChanged: _onQuantityChanged,
//                     ),
//                     if (widget.documentType.toLowerCase() == 'invoice' &&
//                         _newItem.item != null &&
//                         _newItem.item!.itemModel.isNotEmpty &&
//                         _newItem.item!.itemModel != 'N/A') ...[
//                       const SizedBox(height: 16),
//                       InkWell(
//                         onTap: _isLoadingSerialNumbers ? null : _onScanTap,
//                         child: Container(
//                           padding: const EdgeInsets.all(8),
//                           decoration: BoxDecoration(
//                             color: _newItem.selectedSerialNumbers.isNotEmpty
//                                 ? Colors.yellow
//                                 : Colors.grey.shade200,
//                             borderRadius: BorderRadius.circular(4),
//                           ),
//                           child: _isLoadingSerialNumbers
//                               ? const Center(child: CircularProgressIndicator())
//                               : Text(
//                                   _newItem.serialNumbers.isEmpty
//                                       ? 'No serial numbers available'
//                                       : _newItem.selectedSerialNumbers.isEmpty
//                                           ? 'Tap to scan'
//                                           : 'S/N: ${_newItem.selectedSerialNumbers.join(', ')}',
//                                   style: const TextStyle(
//                                     fontSize: 12,
//                                     fontWeight: FontWeight.bold,
//                                     color: Colors.black,
//                                   ),
//                                   overflow: TextOverflow.ellipsis,
//                                 ),
//                         ),
//                       ),
//                     ],
//                     const SizedBox(height: 16),
//                     Text(
//                       'Unit Price: Rs${_newItem.getSelectedPrice(widget.selectedPriceType ?? '').toStringAsFixed(2)}',
//                       style: const TextStyle(fontSize: 14),
//                     ),
//                   ],
//                   const SizedBox(height: 16),
//                   Text(
//                     'Total Price: Rs${(_newItem.getSelectedPrice(widget.selectedPriceType ?? '') * _newItem.quantity).toStringAsFixed(2)}',
//                     style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
//                   ),
//                   const SizedBox(height: 24),
//                   ElevatedButton(
//                     onPressed: () {
//                       if (_formKey.currentState!.validate()) {
//                         if (widget.documentType.toLowerCase() == 'invoice' &&
//                             widget.selectedGroup != 'kit' &&
//                             _newItem.item != null &&
//                             _newItem.item!.itemModel.isNotEmpty &&
//                             _newItem.item!.itemModel != 'N/A' &&
//                             _newItem.selectedSerialNumbers.length != _newItem.quantity) {
//                           ScaffoldMessenger.of(context).showSnackBar(
//                             SnackBar(
//                               content: Text(
//                                   'Please select ${_newItem.quantity} serial number(s) for ${_newItem.item!.itemDescription}'),
//                               behavior: SnackBarBehavior.floating,
//                             ),
//                           );
//                           return;
//                         }
//                         widget.onItemSelected(_newItem);
//                       }
//                     },
//                     style: ElevatedButton.styleFrom(
//                       backgroundColor: Colors.blue,
//                       padding: const EdgeInsets.symmetric(vertical: 12),
//                     ),
//                     child: Text(
//                       widget.selectedItem != null ? 'Update Item' : 'Save Item',
//                       style: const TextStyle(color: Colors.white),
//                     ),
//                   ),
//                 ],
//               ),
//             ),
//           ),
//         ),
//       ),
//     );
//   }
// }