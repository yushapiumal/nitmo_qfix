import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:barcode_scan2/barcode_scan2.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:image_picker/image_picker.dart';
import 'package:localstorage/localstorage.dart';
import 'package:qfix_nitmo_new/Constant/Slideanimation.dart';
import 'package:qfix_nitmo_new/api/apiService.dart';
import 'package:qfix_nitmo_new/helper/ColorsRes.dart';
import 'package:qfix_nitmo_new/l10n/app_localizations.dart';
import 'package:qfix_nitmo_new/screens/addNewItemScreen/cropImageScreen.dart';
import 'package:qfix_nitmo_new/screens/dashScreen/dashScreen.dart';
import 'package:qfix_nitmo_new/helper/image_compress_helper.dart';
import 'package:qfix_nitmo_new/helper/firebase_storage_helper.dart';
import 'package:qfix_nitmo_new/helper/items_storage_helper.dart';
import 'package:qfix_nitmo_new/helper/suggestions_helper.dart';
import 'package:qfix_nitmo_new/helper/stock_log_helper.dart';
import 'package:qfix_nitmo_new/helper/admin_approval_helper.dart';
import 'package:qfix_nitmo_new/helper/numeric_sku_helper.dart';
import 'package:qfix_nitmo_new/screens/stockInOutScreen/stockInOutScreen.dart';

class MobileNewItemScreen extends StatefulWidget {
  final Map<String, dynamic>? itemToEdit;
  final String? editKey;
  final bool isClone;

  const MobileNewItemScreen({
    super.key,
    this.itemToEdit,
    this.editKey,
    this.isClone = false,
  });

  @override
  State<MobileNewItemScreen> createState() => _MobileNewItemScreenState();
}

class _MobileNewItemScreenState extends State<MobileNewItemScreen>
    with SingleTickerProviderStateMixin {
  AnimationController? _animationController;
  final LocalStorage storage = LocalStorage('qfix');
  final APIService apiService = APIService();
  final formKey = GlobalKey<FormState>();
  final ImagePicker _picker = ImagePicker();

  // Photo
  File? _selectedImageFile;
  String? _base64Image;

  // Text controllers
  final TextEditingController itemCodeController = TextEditingController(); // SKU
  final TextEditingController itemNameController = TextEditingController();
  final TextEditingController quantityController = TextEditingController();
  final TextEditingController priceController = TextEditingController();
  final TextEditingController workInPriceController = TextEditingController();
  final TextEditingController priorityPriceController = TextEditingController();
  final TextEditingController technicianPriceController = TextEditingController();
  final TextEditingController categoryController = TextEditingController();
  final TextEditingController modelController = TextEditingController();
  final TextEditingController ccCodeController = TextEditingController();
  final TextEditingController subCategoryController = TextEditingController();
  final TextEditingController optionsController = TextEditingController(); // Item Options
  final TextEditingController itemDetailController = TextEditingController();
  final TextEditingController itemLocationController = TextEditingController();

  // FocusNodes
  final FocusNode itemCodeFocusNode = FocusNode();
  final FocusNode itemNameFocusNode = FocusNode();
  final FocusNode quantityFocusNode = FocusNode();
  final FocusNode priceFocusNode = FocusNode();
  final FocusNode workInPriceFocusNode = FocusNode();
  final FocusNode priorityPriceFocusNode = FocusNode();
  final FocusNode technicianPriceFocusNode = FocusNode();
  final FocusNode categoryFocusNode = FocusNode();
  final FocusNode modelFocusNode = FocusNode();
  final FocusNode ccCodeFocusNode = FocusNode();
  final FocusNode subCategoryFocusNode = FocusNode();
  final FocusNode optionsFocusNode = FocusNode();
  final FocusNode itemLocationFocusNode = FocusNode();

  // Suggestions sets loaded from DB for ALL fields
  final Set<String> _skuSuggestions = {};
  final Set<String> _nameSuggestions = {};
  final Set<String> _quantitySuggestions = {};
  final Set<String> _priceSuggestions = {};
  final Set<String> _workInPriceSuggestions = {};
  final Set<String> _priorityPriceSuggestions = {};
  final Set<String> _technicianPriceSuggestions = {};
  final Set<String> _categorySuggestions = {};
  final Set<String> _modelSuggestions = {};
  final Set<String> _ccCodeSuggestions = {};
  final Set<String> _subCategorySuggestions = {};
  final Set<String> _optionsSuggestions = {};
  final Set<String> _locationSuggestions = {};
  final Set<String> _descriptionSuggestions = {};

  String uomDropdownValue = "Please select uom";
  final List<String> uomList = ['None', 'Pcs', 'Ft', 'Kg', 'g', 'Ltr', 'L'];
  bool itemSelected = false;
  bool btnDisable = false;

  // Item Addition Timer & Today's Count
  Timer? _itemTimer;
  int _secondsElapsed = 0;
  int _todayItemCount = 0;

  // Admin Approval state
  bool _needAdminApproval = false;
  final TextEditingController _adminApprovalCommentController =
      TextEditingController();
  bool _isAdminApprovalPending = false;
  String _pendingApprovalComment = '';
  String _pendingApprovalRequestedBy = '';
  StreamSubscription<DatabaseEvent>? _approvalFlagSub;

  bool get isEditMode => widget.itemToEdit != null && !widget.isClone;

  // Short unique numeric SKU (3-digit Category + 4-digit Item, e.g. 1740005)
  String _existingNumericSku = '';
  List<String> _existingSkuHistory = [];
  String _originalCategory = '';
  String? _previewNumericSku;
  Timer? _numericSkuDebounce;

  bool get _willReallocateNumericSku =>
      isEditMode &&
      NumericSkuHelper.shouldReallocateForCategory(
        existingNumericSku: _existingNumericSku,
        originalCategory: _originalCategory,
        newCategory: categoryController.text,
      );

  void _scheduleNumericSkuPreview() {
    _numericSkuDebounce?.cancel();
    if (isEditMode && !_willReallocateNumericSku) {
      if (_previewNumericSku != null && mounted) {
        setState(() => _previewNumericSku = null);
      }
      return;
    }
    _numericSkuDebounce = Timer(const Duration(milliseconds: 350), () async {
      final preview = await NumericSkuHelper.previewNextNumericSku(
        categoryController.text,
      );
      if (mounted) {
        setState(() => _previewNumericSku = preview);
      }
    });
  }

  Widget _buildNumericSkuCard() {
    final bool isUpdatingForCategory =
        isEditMode && _willReallocateNumericSku && _existingNumericSku.isNotEmpty;
    final bool isLocked =
        isEditMode && !_willReallocateNumericSku && _existingNumericSku.isNotEmpty;
    final String displayCode = isUpdatingForCategory
        ? '$_existingNumericSku → ${_previewNumericSku ?? 'New SKU on Save'}'
        : (isLocked
            ? _existingNumericSku
            : (_previewNumericSku ?? 'Auto on Save'));
    final String copyableCode = isUpdatingForCategory
        ? (_previewNumericSku ?? _existingNumericSku)
        : (isLocked ? _existingNumericSku : (_previewNumericSku ?? ''));
    final List<String> previousSkus = isEditMode
        ? _existingSkuHistory
            .where((code) =>
                code.trim().isNotEmpty &&
                code.trim().toLowerCase() !=
                    _existingNumericSku.trim().toLowerCase())
            .toList()
        : const [];

    final Color bgColor = isUpdatingForCategory
        ? Colors.amber.shade50
        : (isLocked ? Colors.teal.shade50 : Colors.blue.shade50);
    final Color borderColor = isUpdatingForCategory
        ? Colors.amber.shade400
        : (isLocked ? Colors.teal.shade300 : Colors.blue.shade200);
    final Color accentColor = isUpdatingForCategory
        ? Colors.amber.shade800
        : (isLocked ? Colors.teal.shade700 : Colors.blue.shade700);
    final Color textColor = isUpdatingForCategory
        ? Colors.amber.shade900
        : (isLocked ? Colors.teal.shade900 : Colors.blue.shade900);

    return Container(
      margin: EdgeInsets.symmetric(
        horizontal: MediaQuery.of(context).size.width / 12,
        vertical: 8,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isUpdatingForCategory
                    ? Icons.sync_alt_rounded
                    : Icons.tag_rounded,
                color: accentColor,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isUpdatingForCategory
                          ? 'Numeric SKU (Adds New for Category)'
                          : (isLocked
                              ? 'Latest Numeric SKU (Auto)'
                              : 'Numeric SKU (Auto)'),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: accentColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      displayCode,
                      style: TextStyle(
                        fontSize: isUpdatingForCategory ? 15 : 17,
                        fontWeight: FontWeight.bold,
                        letterSpacing: isUpdatingForCategory ? 0.8 : 1.4,
                        color: textColor,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accentColor,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  isUpdatingForCategory
                      ? 'ADDS NEW'
                      : (isLocked ? 'LATEST' : 'AUTO'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (copyableCode.isNotEmpty)
                IconButton(
                  tooltip: 'Copy SKU',
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 18,
                    color: accentColor,
                  ),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: copyableCode));
                    Fluttertoast.showToast(msg: 'Copied $copyableCode');
                  },
                ),
            ],
          ),
          if (isUpdatingForCategory) ...[
            const SizedBox(height: 6),
            Text(
              'Previous SKU ($_existingNumericSku) stays reserved for scanning. Latest SKU will be printed.',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Colors.amber.shade900,
              ),
            ),
          ],
          if (previousSkus.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Previous SKUs (kept & scannable):',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: accentColor,
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: previousSkus
                  .map(
                    (oldSku) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.85),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: borderColor),
                      ),
                      child: Text(
                        oldSku,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: textColor,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }

  void _startTimer() {
    _itemTimer?.cancel();
    _secondsElapsed = 0;
    _itemTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          _secondsElapsed++;
        });
      }
    });
  }

  void _resetTimer() {
    if (mounted) {
      setState(() {
        _secondsElapsed = 0;
      });
    }
  }

  String _formatTime(int totalSeconds) {
    final int minutes = totalSeconds ~/ 60;
    final int seconds = totalSeconds % 60;
    final String minStr = minutes.toString().padLeft(2, '0');
    final String secStr = seconds.toString().padLeft(2, '0');
    return "$minStr:$secStr";
  }

  void _calculateTodayItemCount(Iterable items) {
    final now = DateTime.now();
    int count = 0;
    for (var item in items) {
      if (item is Map) {
        final dynamic rawTs = item['timestamp'] ?? item['created_at'] ?? item['updated_at'];
        if (rawTs != null) {
          int? millis;
          if (rawTs is int) {
            millis = rawTs;
          } else if (rawTs is num) {
            millis = rawTs.toInt();
          } else {
            millis = int.tryParse(rawTs.toString());
          }
          if (millis != null && millis > 0) {
            try {
              final dt = DateTime.fromMillisecondsSinceEpoch(millis);
              if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
                count++;
              }
            } catch (_) {}
          }
        }
      }
    }
    if (mounted) {
      setState(() {
        _todayItemCount = count;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _startTimer();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );

    itemCodeFocusNode.addListener(() => setState(() {}));
    itemNameFocusNode.addListener(() => setState(() {}));
    quantityFocusNode.addListener(() => setState(() {}));
    priceFocusNode.addListener(() => setState(() {}));
    categoryFocusNode.addListener(() => setState(() {}));
    modelFocusNode.addListener(() => setState(() {}));
    ccCodeFocusNode.addListener(() => setState(() {}));
    subCategoryFocusNode.addListener(() => setState(() {}));
    optionsFocusNode.addListener(() => setState(() {}));
    itemLocationFocusNode.addListener(() => setState(() {}));

    // If editing existing item, populate fields
    if (widget.itemToEdit != null) {
      final item = widget.itemToEdit!;
      itemCodeController.text =
          (item['sku'] ?? item['item_code'] ?? '').toString();
      itemNameController.text = (item['item_name'] ?? '').toString();
      quantityController.text =
          (item['quantity'] ?? item['itemQuantity'] ?? '').toString();
      priceController.text =
          (item['price'] ?? item['itemRetailPrice'] ?? item['item_price'] ?? '').toString();
      workInPriceController.text =
          (item['work_in_price'] ?? '').toString();
      priorityPriceController.text =
          (item['priority_price'] ?? '').toString();
      technicianPriceController.text =
          (item['technician_price'] ?? '').toString();
      categoryController.text = (item['category'] ?? '').toString();
      modelController.text = (item['model'] ?? '').toString();
      ccCodeController.text =
          (item['cc_code'] ?? item['ccCode'] ?? '').toString();
      subCategoryController.text = (item['sub_category'] ?? '').toString();
      itemLocationController.text = (item['location'] ?? '').toString();
      itemDetailController.text = (item['description'] ?? '').toString();

      // Load item options (support both new 'options' and legacy 'option_1', 'option_2', 'extra_options')
      if (item['options'] != null && item['options'].toString().isNotEmpty) {
        optionsController.text = item['options'].toString();
      } else if (item['item_options'] != null &&
          item['item_options'].toString().isNotEmpty) {
        optionsController.text = item['item_options'].toString();
      } else {
        final List<String> legacyOpts = [];
        if ((item['option_1'] ?? '').toString().isNotEmpty) {
          legacyOpts.add(item['option_1'].toString());
        }
        if ((item['option_2'] ?? '').toString().isNotEmpty) {
          legacyOpts.add(item['option_2'].toString());
        }
        if (item['extra_options'] is Map) {
          (item['extra_options'] as Map).forEach((_, val) {
            if (val != null && val.toString().isNotEmpty) {
              legacyOpts.add(val.toString());
            }
          });
        }
        optionsController.text = legacyOpts.join(', ');
      }

      final uom = (item['uom'] ?? '').toString();
      if (uomList.contains(uom)) {
        uomDropdownValue = uom;
        itemSelected = true;
      }

      // Do not load photo if cloning ("clone data without photo")
      if (!widget.isClone) {
        final photo = (item['photo_url'] ?? '').toString();
        if (photo.isNotEmpty) {
          if (photo.length < 500 &&
              (photo.startsWith('/') ||
                  photo.contains('app_flutter') ||
                  photo.contains('crop_') ||
                  photo.endsWith('.png') ||
                  photo.endsWith('.jpg'))) {
            final f = File(photo);
            if (f.existsSync()) {
              _selectedImageFile = f;
            }
          } else {
            _base64Image = photo;
          }
        }

        // Load admin approval pending status
        _isAdminApprovalPending = AdminApprovalHelper.isPending(item);
        _pendingApprovalComment = AdminApprovalHelper.getComment(item);
        _pendingApprovalRequestedBy = AdminApprovalHelper.getRequestedBy(item);
        _existingNumericSku = NumericSkuHelper.extractFromMap(item);
        _existingSkuHistory = NumericSkuHelper.extractAllSkus(item);
        _originalCategory = (item['category'] ?? '').toString().trim();

        final editKey = (widget.editKey ??
                (item['_key'] ?? item['timestamp'])?.toString() ??
                '')
            .trim();
        if (editKey.isNotEmpty) {
          _approvalFlagSub = FirebaseDatabase.instance
              .ref('vijaya_holding/items')
              .child(editKey)
              .onValue
              .listen((event) {
            if (!mounted) return;
            if (event.snapshot.value is Map) {
              final liveItem =
                  Map<String, dynamic>.from(event.snapshot.value as Map);
              final livePending = AdminApprovalHelper.isPending(liveItem);
              final liveComment = AdminApprovalHelper.getComment(liveItem);
              final liveReqBy = AdminApprovalHelper.getRequestedBy(liveItem);
              if (livePending != _isAdminApprovalPending ||
                  liveComment != _pendingApprovalComment ||
                  liveReqBy != _pendingApprovalRequestedBy) {
                setState(() {
                  _isAdminApprovalPending = livePending;
                  _pendingApprovalComment = liveComment;
                  _pendingApprovalRequestedBy = liveReqBy;
                });
              }
            }
          });
        }
      }
    }

    _loadSuggestions();
    categoryController.addListener(_scheduleNumericSkuPreview);
    if (!isEditMode || _existingNumericSku.isEmpty || _willReallocateNumericSku) {
      _scheduleNumericSkuPreview();
    }
  }

  Future<void> _loadSuggestions() async {
    try {
      // 1. Load comprehensive seeds, local cache, and safe lightweight RTDB suggestions
      await SuggestionsHelper.instance.init();

      _skuSuggestions.addAll(SuggestionsHelper.instance.skuSuggestions);
      _nameSuggestions.addAll(SuggestionsHelper.instance.nameSuggestions);
      _quantitySuggestions.addAll(SuggestionsHelper.instance.quantitySuggestions);
      _priceSuggestions.addAll(SuggestionsHelper.instance.priceSuggestions);
      _workInPriceSuggestions.addAll(SuggestionsHelper.instance.workInPriceSuggestions);
      _priorityPriceSuggestions.addAll(SuggestionsHelper.instance.priorityPriceSuggestions);
      _technicianPriceSuggestions.addAll(SuggestionsHelper.instance.technicianPriceSuggestions);
      _categorySuggestions.addAll(SuggestionsHelper.instance.categorySuggestions);
      _modelSuggestions.addAll(SuggestionsHelper.instance.modelSuggestions);
      _ccCodeSuggestions.addAll(SuggestionsHelper.instance.ccCodeSuggestions);
      _subCategorySuggestions.addAll(SuggestionsHelper.instance.subCategorySuggestions);
      _optionsSuggestions.addAll(SuggestionsHelper.instance.optionsSuggestions);
      _locationSuggestions.addAll(SuggestionsHelper.instance.locationSuggestions);
      _descriptionSuggestions.addAll(SuggestionsHelper.instance.descriptionSuggestions);

      // 2. Also calculate today's count and collect any additional local item attributes
      final List list = await ItemsStorageHelper.instance.getItems();
      _calculateTodayItemCount(list);
      for (var item in list) {
        if (item is Map) {
          _collectSuggestion(item);
        }
      }

      // 3. Directly load recent items from Firebase RTDB (both push keys and timestamp keys)
      try {
        final snapFirst = await FirebaseDatabase.instance
            .ref('vijaya_holding/items')
            .limitToFirst(50)
            .get()
            .timeout(const Duration(seconds: 4));
        if (snapFirst.value is Map) {
          (snapFirst.value as Map).forEach((k, v) {
            if (v is Map) {
              _collectSuggestion(v);
              SuggestionsHelper.instance.collectFromItem(v);
            }
          });
        }
        final snapLast = await FirebaseDatabase.instance
            .ref('vijaya_holding/items')
            .limitToLast(50)
            .get()
            .timeout(const Duration(seconds: 4));
        if (snapLast.value is Map) {
          (snapLast.value as Map).forEach((k, v) {
            if (v is Map) {
              _collectSuggestion(v);
              SuggestionsHelper.instance.collectFromItem(v);
            }
          });
        }
      } catch (e) {
        print("Firebase suggestions fetch notice: $e");
      }

      if (mounted) setState(() {});
    } catch (e) {
      print("Suggestions load error: $e");
    }
  }

  void _collectSuggestion(Map data) {
    final sku = (data['sku'] ?? data['item_code'] ?? '').toString().trim();
    final name = (data['item_name'] ?? '').toString().trim();
    final qty = (data['quantity'] ?? data['itemQuantity'] ?? '').toString().trim();
    final price = (data['price'] ?? data['itemRetailPrice'] ?? data['item_price'] ?? '').toString().trim();
    final workIn = (data['work_in_price'] ?? '').toString().trim();
    final priority = (data['priority_price'] ?? '').toString().trim();
    final tech = (data['technician_price'] ?? '').toString().trim();
    final cat = (data['category'] ?? '').toString().trim();
    final model = (data['model'] ?? '').toString().trim();
    final ccCode = (data['cc_code'] ?? data['ccCode'] ?? '').toString().trim();
    final subCat = (data['sub_category'] ?? '').toString().trim();
    final opts = (data['options'] ?? data['item_options'] ?? '').toString().trim();
    final opt1 = (data['option_1'] ?? '').toString().trim();
    final opt2 = (data['option_2'] ?? '').toString().trim();
    final loc = (data['location'] ?? '').toString().trim();
    final desc = (data['description'] ?? '').toString().trim();

    if (sku.isNotEmpty) _skuSuggestions.add(sku);
    if (name.isNotEmpty) _nameSuggestions.add(name);
    if (qty.isNotEmpty) _quantitySuggestions.add(qty);
    if (price.isNotEmpty) _priceSuggestions.add(price);
    if (workIn.isNotEmpty) _workInPriceSuggestions.add(workIn);
    if (priority.isNotEmpty) _priorityPriceSuggestions.add(priority);
    if (tech.isNotEmpty) _technicianPriceSuggestions.add(tech);
    if (cat.isNotEmpty) _categorySuggestions.add(cat);
    if (model.isNotEmpty) _modelSuggestions.add(model);
    if (ccCode.isNotEmpty) _ccCodeSuggestions.add(ccCode);
    if (subCat.isNotEmpty) _subCategorySuggestions.add(subCat);
    if (opts.isNotEmpty) _optionsSuggestions.add(opts);
    if (opt1.isNotEmpty) _optionsSuggestions.add(opt1);
    if (opt2.isNotEmpty) _optionsSuggestions.add(opt2);
    if (loc.isNotEmpty) _locationSuggestions.add(loc);
    if (desc.isNotEmpty) _descriptionSuggestions.add(desc);

    final extra = data['extra_options'];
    if (extra is Map) {
      extra.forEach((k, v) {
        final val = v?.toString().trim() ?? '';
        if (val.isNotEmpty) {
          _optionsSuggestions.add(val);
        }
      });
    }
  }

  @override
  void dispose() {
    _itemTimer?.cancel();
    _numericSkuDebounce?.cancel();
    _approvalFlagSub?.cancel();
    categoryController.removeListener(_scheduleNumericSkuPreview);
    _adminApprovalCommentController.dispose();
    _animationController?.dispose();
    itemCodeController.dispose();
    itemNameController.dispose();
    quantityController.dispose();
    priceController.dispose();
    workInPriceController.dispose();
    priorityPriceController.dispose();
    technicianPriceController.dispose();
    categoryController.dispose();
    modelController.dispose();
    ccCodeController.dispose();
    subCategoryController.dispose();
    optionsController.dispose();
    itemDetailController.dispose();
    itemLocationController.dispose();
    itemCodeFocusNode.dispose();
    itemNameFocusNode.dispose();
    quantityFocusNode.dispose();
    priceFocusNode.dispose();
    workInPriceFocusNode.dispose();
    priorityPriceFocusNode.dispose();
    technicianPriceFocusNode.dispose();
    categoryFocusNode.dispose();
    modelFocusNode.dispose();
    ccCodeFocusNode.dispose();
    subCategoryFocusNode.dispose();
    optionsFocusNode.dispose();
    itemLocationFocusNode.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? pickedFile = await _picker.pickImage(
        source: source,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 75,
      );
      if (pickedFile != null) {
        final originalFile = File(pickedFile.path);

        // Open Crop screen
        final File? croppedFile = await Navigator.push<File?>(
          context,
          MaterialPageRoute(
            builder: (_) => CropImageScreen(imageFile: originalFile),
          ),
        );

        final File finalFile = croppedFile ?? originalFile;
        final compressed = await ImageCompressHelper.compressFile(finalFile);

        setState(() {
          _selectedImageFile = compressed.file;
          _base64Image = compressed.base64String;
        });
        Fluttertoast.showToast(
          msg: "Photo optimized (${compressed.base64SizeInKb.toStringAsFixed(0)} KB, max 200 KB)!",
        );
      }
    } catch (e) {
      final cleanErr = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      _showFeedbackSnackBar(
        "Unable to load photo from camera/gallery. $cleanErr",
        isError: true,
      );
    }
  }

  void _showImageSourcePicker() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Text(
                "Item Photo",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Colors.blueAccent,
                  child: Icon(Icons.camera_alt, color: Colors.white),
                ),
                title: const Text("Take Photo with Camera"),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Colors.purpleAccent,
                  child: Icon(Icons.photo_library, color: Colors.white),
                ),
                title: const Text("Choose from Gallery"),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImage(ImageSource.gallery);
                },
              ),
              if (_selectedImageFile != null)
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Colors.teal,
                    child: Icon(Icons.crop, color: Colors.white),
                  ),
                  title: const Text("Crop / Adjust Photo"),
                  onTap: () async {
                    Navigator.pop(ctx);
                    if (_selectedImageFile != null) {
                      final File? cropped = await Navigator.push<File?>(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              CropImageScreen(imageFile: _selectedImageFile!),
                        ),
                      );
                      if (cropped != null) {
                        final compressed = await ImageCompressHelper.compressFile(cropped);
                        setState(() {
                          _selectedImageFile = compressed.file;
                          _base64Image = compressed.base64String;
                        });
                        Fluttertoast.showToast(
                          msg: "Photo updated (${compressed.base64SizeInKb.toStringAsFixed(0)} KB)!",
                        );
                      }
                    }
                  },
                ),
              if (_selectedImageFile != null || _base64Image != null)
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Colors.redAccent,
                    child: Icon(Icons.delete, color: Colors.white),
                  ),
                  title: const Text("Remove Photo",
                      style: TextStyle(color: Colors.red)),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _selectedImageFile = null;
                      _base64Image = null;
                    });
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _scanInto(TextEditingController ctrl, String fieldName) async {
    try {
      final ScanResult result = await BarcodeScanner.scan();
      if (result.type == ResultType.Barcode &&
          result.rawContent.trim().isNotEmpty) {
        final scanned = result.rawContent.trim();
        setState(() {
          ctrl.text = scanned;
        });
        Fluttertoast.showToast(
          msg: "Scanned $fieldName: $scanned",
          backgroundColor: Colors.black87,
          textColor: Colors.white,
        );
      }
    } catch (e) {
      final cleanErr = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      _showFeedbackSnackBar(
        "Barcode/QR scanner failed. $cleanErr",
        isError: true,
      );
    }
  }

  Widget _buildPhotoUploadField() {
    final bool hasImage = _selectedImageFile != null ||
        (_base64Image != null && _base64Image!.isNotEmpty);
    return Container(
      margin: EdgeInsets.symmetric(
        horizontal: MediaQuery.of(context).size.width / 12,
        vertical: 8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "Item Photo",
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: ColorsRes.warmGreyColor,
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: _showImageSourcePicker,
            child: Container(
              width: double.infinity,
              height: hasImage ? 170 : 110,
              decoration: BoxDecoration(
                color: Colors.grey[100],
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: ColorsRes.warmGreyColor.withOpacity(0.5),
                  width: 1.2,
                ),
              ),
              child: hasImage
                  ? Stack(
                      alignment: Alignment.center,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(13),
                          child: Builder(
                            builder: (_) {
                              if (_selectedImageFile != null) {
                                return Image.file(
                                  _selectedImageFile!,
                                  width: double.infinity,
                                  height: 170,
                                  fit: BoxFit.cover,
                                );
                              }
                              if (_base64Image != null && _base64Image!.isNotEmpty) {
                                if (_base64Image!.startsWith('rtdb://') ||
                                    _base64Image!.startsWith('firestore://')) {
                                  return FutureBuilder<Uint8List?>(
                                    future: FirebaseImageHelper.getFirestoreImageBytes(_base64Image!),
                                    builder: (context, snap) {
                                      if (snap.connectionState == ConnectionState.done && snap.data != null) {
                                        return Image.memory(
                                          snap.data!,
                                          width: double.infinity,
                                          height: 170,
                                          fit: BoxFit.cover,
                                        );
                                      }
                                      return const Center(child: CupertinoActivityIndicator());
                                    },
                                  );
                                }
                                if (_base64Image!.startsWith('http://') ||
                                    _base64Image!.startsWith('https://')) {
                                  return Image.network(
                                    _base64Image!,
                                    width: double.infinity,
                                    height: 170,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => const Center(
                                      child: Icon(Icons.broken_image,
                                          size: 40, color: Colors.grey),
                                    ),
                                  );
                                }
                                try {
                                  final clean = _base64Image!.replaceFirst(
                                      RegExp(r'data:image/[^;]+;base64,'), '');
                                  return Image.memory(
                                    base64Decode(clean),
                                    width: double.infinity,
                                    height: 170,
                                    cacheWidth: 300,
                                    cacheHeight: 300,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => const Center(
                                      child: Icon(Icons.broken_image,
                                          size: 40, color: Colors.grey),
                                    ),
                                  );
                                } catch (_) {}
                              }
                              return const Center(
                                child: Icon(Icons.image,
                                    size: 40, color: Colors.grey),
                              );
                            },
                          ),
                        ),
                        Positioned(
                          top: 8,
                          right: 8,
                          child: CircleAvatar(
                            radius: 16,
                            backgroundColor: Colors.black54,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              icon: const Icon(Icons.close,
                                  size: 16, color: Colors.white),
                              onPressed: () {
                                setState(() {
                                  _selectedImageFile = null;
                                  _base64Image = null;
                                });
                              },
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Text(
                              "Tap to change / crop photo",
                              style:
                                  TextStyle(color: Colors.white, fontSize: 12),
                            ),
                          ),
                        ),
                      ],
                    )
                  : const Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.camera_alt_outlined,
                              size: 38, color: Colors.black54),
                          SizedBox(height: 6),
                          Text(
                            "Tap to Take Photo or Pick from Gallery",
                            style: TextStyle(
                              fontSize: 14,
                              color: Colors.black87,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openStockInOutForQuantity() async {
    FocusScope.of(context).unfocus();
    final String editKey = (widget.editKey ??
            (widget.itemToEdit?['_key'] ?? widget.itemToEdit?['timestamp'])
                ?.toString() ??
            '')
        .trim();

    if (editKey.isEmpty) {
      _showFeedbackSnackBar(
        "Unable to open Stock In / Out: item record key is missing. Please reopen this item from Dash.",
        isError: true,
      );
      return;
    }

    final Map<String, dynamic> currentItem = {
      if (widget.itemToEdit != null) ...widget.itemToEdit!,
      '_key': editKey,
      'item_name': itemNameController.text.trim().isNotEmpty
          ? itemNameController.text.trim()
          : (widget.itemToEdit?['item_name'] ?? ''),
      'sku': itemCodeController.text.trim().isNotEmpty
          ? itemCodeController.text.trim()
          : (widget.itemToEdit?['sku'] ??
              widget.itemToEdit?['item_code'] ??
              ''),
      'item_code': itemCodeController.text.trim().isNotEmpty
          ? itemCodeController.text.trim()
          : (widget.itemToEdit?['item_code'] ??
              widget.itemToEdit?['sku'] ??
              ''),
      'category': categoryController.text.trim().isNotEmpty
          ? categoryController.text.trim()
          : (widget.itemToEdit?['category'] ?? ''),
      'model': modelController.text.trim().isNotEmpty
          ? modelController.text.trim()
          : (widget.itemToEdit?['model'] ?? ''),
      'location': itemLocationController.text.trim().isNotEmpty
          ? itemLocationController.text.trim()
          : (widget.itemToEdit?['location'] ?? ''),
      'quantity': quantityController.text.trim(),
      'itemQuantity': int.tryParse(quantityController.text.trim()) ?? 0,
    };

    await Navigator.pushNamed(
      context,
      StockInOutScreen.routeName,
      arguments: {
        'item': currentItem,
        'itemKey': editKey,
        'autoOpenSheet': true,
        'redirectNotice':
            'Item quantity is read-only in Edit Item. Please use Stock In / Out here to update the stock quantity.',
      },
    );

    if (!mounted) return;
    await _refreshReadOnlyQuantity(editKey);
  }

  Future<void> _refreshReadOnlyQuantity(String editKey) async {
    try {
      final cached = await ItemsStorageHelper.instance.getItems();
      for (final raw in cached) {
        final key = (raw['_key'] ?? raw['timestamp'] ?? '').toString().trim();
        if (key == editKey) {
          final updatedQty =
              (raw['quantity'] ?? raw['itemQuantity'] ?? '').toString().trim();
          if (updatedQty.isNotEmpty && mounted) {
            setState(() {
              quantityController.text = updatedQty;
            });
          }
          break;
        }
      }
    } catch (_) {}

    try {
      final fresh = await AdminApprovalHelper.fetchItemFromRtdb(editKey);
      if (fresh != null && mounted) {
        final freshQty =
            (fresh['quantity'] ?? fresh['itemQuantity'] ?? '').toString().trim();
        if (freshQty.isNotEmpty) {
          setState(() {
            quantityController.text = freshQty;
          });
        }
      }
    } catch (_) {}
  }

  Widget _buildField({
    required TextEditingController controller,
    required String labelText,
    String? hintText,
    bool scanable = false,
    VoidCallback? onAutoGenerate,
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
    int maxLines = 1,
    Widget? customSuffix,
    Iterable<String>? suggestions,
    FocusNode? focusNode,
    bool readOnly = false,
    VoidCallback? onFieldTap,
    String? helperText,
  }) {
    final String currentText = controller.text.trim().toLowerCase();
    final List<String> snapshot = (!readOnly && suggestions != null)
        ? List<String>.from(suggestions)
        : const <String>[];

    // Filter matching suggestions from DB items and keywords
    final List<String> tokens = currentText
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    final List<String> matchingSuggestions = readOnly
        ? const <String>[]
        : ((tokens.isNotEmpty && snapshot.isNotEmpty)
            ? snapshot
                .where((s) {
                    final sLower = s.toLowerCase();
                    if (sLower == currentText) return false;
                    return tokens.every((token) => sLower.contains(token));
                })
                .take(8)
                .toList()
            : ((focusNode?.hasFocus ?? false) && snapshot.isNotEmpty
                ? snapshot.take(6).toList()
                : const <String>[]));

    return Container(
      margin: EdgeInsets.symmetric(
        horizontal: MediaQuery.of(context).size.width / 12,
        vertical: 6,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            controller: controller,
            focusNode: focusNode,
            readOnly: readOnly,
            enableInteractiveSelection: !readOnly,
            cursorColor: Colors.black,
            maxLines: maxLines,
            keyboardType: keyboardType,
            inputFormatters: inputFormatters,
            validator: (_) => null,
            onTap: () {
              if (onFieldTap != null) {
                onFieldTap();
                return;
              }
              setState(() {});
            },
            onChanged: readOnly
                ? null
                : (val) {
                    setState(() {});
                  },
            decoration: InputDecoration(
              labelText: labelText,
              labelStyle: const TextStyle(
                color: ColorsRes.warmGreyColor,
                fontSize: 15,
                fontWeight: FontWeight.normal,
              ),
              hintText: hintText,
              hintStyle: TextStyle(
                color: ColorsRes.purpalColor,
                fontSize: 14,
              ),
              helperText: helperText,
              helperStyle: TextStyle(
                color: Colors.green.shade700,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
              filled: readOnly,
              fillColor: readOnly ? Colors.grey.shade100 : null,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide:
                    const BorderSide(color: ColorsRes.warmGreyColor, width: 1),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: readOnly ? Colors.green.shade600 : Colors.black87,
                  width: 1.5,
                ),
              ),
              suffixIcon: (scanable || onAutoGenerate != null)
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (onAutoGenerate != null)
                          IconButton(
                            icon: const Icon(Icons.auto_awesome, color: Colors.deepPurple, size: 22),
                            tooltip: "Auto-Generate Standard SKU (CAT-BRD-SPEC-VAR)",
                            onPressed: onAutoGenerate,
                          ),
                        if (scanable)
                          IconButton(
                            icon: const Icon(Icons.qr_code_scanner_rounded,
                                color: Colors.black87),
                            tooltip: "Scan QR / Barcode for $labelText",
                            onPressed: () => _scanInto(controller, labelText),
                          ),
                      ],
                    )
                  : customSuffix,
            ),
          ),

          // Suggestion chips directly under text field (from DB items & keywords)
          if (matchingSuggestions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: matchingSuggestions.map((s) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        backgroundColor: Colors.purple.shade50,
                        side: BorderSide(color: Colors.purple.shade200),
                        avatar: Icon(Icons.touch_app_outlined,
                            size: 14, color: ColorsRes.purpalColor),
                        label: Text(
                          s,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87,
                          ),
                        ),
                        onPressed: () {
                          controller.text = s;
                          controller.selection = TextSelection.fromPosition(
                            TextPosition(offset: s.length),
                          );
                          setState(() {});
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildUomDropdown() {
    return Container(
      margin: EdgeInsets.symmetric(
        horizontal: MediaQuery.of(context).size.width / 12,
        vertical: 6,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: ColorsRes.warmGreyColor,
          style: BorderStyle.solid,
          width: 1,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          hint: const Text(
            "Select UOM",
            style: TextStyle(color: ColorsRes.warmGreyColor, fontSize: 15),
          ),
          isExpanded: true,
          value: itemSelected ? uomDropdownValue : null,
          items: uomList.map((con) {
            return DropdownMenuItem<String>(
              value: con,
              child: Text(con),
            );
          }).toList(),
          onChanged: (value) {
            setState(() {
              uomDropdownValue = value.toString();
              itemSelected = true;
            });
          },
        ),
      ),
    );
  }

  void _showFeedbackSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.check_circle_outline,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        showCloseIcon: true,
        closeIconColor: Colors.white,
        duration: Duration(seconds: isError ? 3 : 4),
      ),
    );
    if (!isError) {
      try {
        Fluttertoast.showToast(msg: message);
      } catch (_) {}
    }
  }

  Future<void> submitForm() async {
    FocusScope.of(context).unfocus();
    final name = itemNameController.text.trim();
    if (name.isEmpty) {
      _showFeedbackSnackBar(
        "Please enter an Item Name before saving.",
        isError: true,
      );
      return;
    }

    if (!isEditMode) {
      final rawQty = quantityController.text.trim();
      if (rawQty.isNotEmpty) {
        final parsedQty = int.tryParse(rawQty);
        if (parsedQty == null || parsedQty < 0) {
          _showFeedbackSnackBar(
            "Invalid Quantity. Please enter a valid whole number (0 or greater).",
            isError: true,
          );
          return;
        }
      }
    }

    final rawPrice = priceController.text.trim();
    if (rawPrice.isNotEmpty) {
      final parsedPrice = double.tryParse(rawPrice);
      if (parsedPrice == null || parsedPrice < 0) {
        _showFeedbackSnackBar(
          "Invalid Price. Please enter a valid numeric amount.",
          isError: true,
        );
        return;
      }
    }

    setState(() {
      btnDisable = true;
    });

    try {
      final bool isEditing = widget.itemToEdit != null && !widget.isClone;
      final String editKey = isEditing
          ? (widget.editKey ??
              (widget.itemToEdit?['_key'] ?? widget.itemToEdit?['timestamp'])
                  ?.toString() ??
              '')
          : '';

      final String newKey = isEditing && editKey.isNotEmpty
          ? editKey
          : (FirebaseDatabase.instance.ref('vijaya_holding/items').push().key ??
              "${DateTime.now().millisecondsSinceEpoch}_${DateTime.now().microsecondsSinceEpoch % 1000}");

      String photoData = '';
      if (_selectedImageFile != null && _selectedImageFile!.existsSync()) {
        final compressed = await ImageCompressHelper.compressFile(_selectedImageFile!);
        // Save image to Cloud Firestore and link URL in RTDB
        try {
          final firestoreLink = await FirebaseImageHelper.saveImageToFirestore(
            itemKey: newKey,
            bytes: compressed.bytes,
            base64String: compressed.base64String,
          );
          if (firestoreLink != null && firestoreLink.isNotEmpty) {
            photoData = firestoreLink;
          } else {
            final storageUrl = await FirebaseImageHelper.uploadImageBytesToStorage(
              bytes: compressed.bytes,
              itemKey: newKey,
            );
            photoData = (storageUrl != null && storageUrl.isNotEmpty)
                ? storageUrl
                : compressed.base64String;
          }
        } catch (_) {
          photoData = compressed.base64String;
        }
        _base64Image = photoData;
      } else if (_base64Image != null && _base64Image!.isNotEmpty) {
        photoData = _base64Image!;
      }

      final String newCategory = categoryController.text.trim();
      final bool categoryChanged = isEditing &&
          NumericSkuHelper.rtdbCategoryKey(_originalCategory) !=
              NumericSkuHelper.rtdbCategoryKey(newCategory);
      final bool needsNewNumericSku = !isEditing ||
          NumericSkuHelper.shouldReallocateForCategory(
            existingNumericSku: _existingNumericSku,
            originalCategory: _originalCategory,
            newCategory: newCategory,
          );

      final String previousNumericSku = isEditing ? _existingNumericSku : '';
      final String previousSkuInput =
          isEditing ? itemCodeController.text.trim() : '';
      String finalNumericSku = isEditing ? _existingNumericSku : '';
      bool skuReallocated = false;
      if (needsNewNumericSku) {
        final allocated = await NumericSkuHelper.allocateNextNumericSku(
          newCategory,
          reserveForItemKey: newKey,
        );
        if (allocated != null && allocated.isNotEmpty) {
          finalNumericSku = allocated;
          skuReallocated = isEditing &&
              previousNumericSku.isNotEmpty &&
              allocated != previousNumericSku;
        } else if (isEditing &&
            (categoryChanged ||
                (previousNumericSku.startsWith('000') &&
                    NumericSkuHelper.rtdbCategoryKey(newCategory) !=
                        'UNCATEGORIZED'))) {
          // Never write mismatched category + stale SKU into DB when offline
          if (mounted) {
            setState(() => btnDisable = false);
            _showFeedbackSnackBar(
              "Could not generate new SKU for this category. Please check internet and try again.",
              isError: true,
            );
          }
          return;
        }
      }

      // Sync primary SKU fields whenever creating new, category changed, or SKU was numeric/empty.
      final bool syncPrimarySku = !isEditing ||
          skuReallocated ||
          NumericSkuHelper.shouldSyncPrimarySku(
            existingSku: itemCodeController.text,
            oldNumericSku: previousNumericSku,
            categoryChanged: categoryChanged,
          );
      final String finalSku = syncPrimarySku && finalNumericSku.isNotEmpty
          ? finalNumericSku
          : (itemCodeController.text.trim().isNotEmpty
              ? itemCodeController.text.trim()
              : finalNumericSku);
      if (syncPrimarySku && finalNumericSku.isNotEmpty) {
        itemCodeController.text = finalNumericSku;
      }

      // Keep ALL previous SKUs without removing them; latest SKU is always last.
      final List<String> finalSkuHistory =
          NumericSkuHelper.buildUpdatedSkuHistory(
        existingHistory: isEditing ? _existingSkuHistory : const [],
        previousNumericSku: previousNumericSku,
        previousSku: previousSkuInput,
        newNumericSku: finalNumericSku.isNotEmpty ? finalNumericSku : finalSku,
      );

      if (finalSkuHistory.isNotEmpty) {
        await NumericSkuHelper.reserveSkusForItem(
          itemKey: newKey,
          skus: finalSkuHistory,
          category: newCategory,
        );
      }

      final String currentUserName = (storage.getItem('user_name') ??
              storage.getItem('name') ??
              storage.getItem('userId') ??
              'User')
          .toString()
          .trim();

      final Map<String, dynamic> itemData = {
        '_key': newKey,
        'sku': finalSku,
        'item_code': finalSku,
        'itemTag': finalSku,
        if (finalNumericSku.isNotEmpty) 'numeric_sku': finalNumericSku,
        if (finalSkuHistory.isNotEmpty) 'sku_history': finalSkuHistory,
        'item_name': itemNameController.text.trim(),
        if (!isEditing) 'quantity': quantityController.text.trim(),
        if (!isEditing)
          'itemQuantity': int.tryParse(quantityController.text.trim()) ?? 0,
        'price': priceController.text.trim(),
        'itemRetailPrice': double.tryParse(priceController.text.trim()) ?? 0.0,
        'work_in_price': workInPriceController.text.trim(),
        'priority_price': priorityPriceController.text.trim(),
        'technician_price': technicianPriceController.text.trim(),
        'category': categoryController.text.trim(),
        'model': modelController.text.trim(),
        'cc_code': ccCodeController.text.trim(),
        'sub_category': subCategoryController.text.trim(),
        'options': optionsController.text.trim(),
        'item_options': optionsController.text.trim(),
        'option_1': optionsController.text.trim(), // backward compatibility
        'photo_url': photoData,
        'location': itemLocationController.text.trim(),
        'uom': (uomDropdownValue == "Please select uom" ||
                uomDropdownValue == "None")
            ? ""
            : uomDropdownValue,
        'description': itemDetailController.text.trim(),
        'timestamp': isEditing
            ? (widget.itemToEdit?['timestamp'] ??
                DateTime.now().millisecondsSinceEpoch)
            : DateTime.now().millisecondsSinceEpoch,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'created_by': currentUserName,
        'createdBy': currentUserName,
        if (_needAdminApproval)
          ...AdminApprovalHelper.buildFlagPayload(
            comment: _adminApprovalCommentController.text,
            requestedBy: currentUserName,
          ),
      };

      // 1. Update or Insert in Local Storage
      final List currentList =
          List.from(await ItemsStorageHelper.instance.getItems());

      bool isFieldDifferentVariant = false;
      if (!isEditing && !widget.isClone) {
        final currentSku = itemCodeController.text.trim().toLowerCase();
        final currentName = itemNameController.text.trim().toLowerCase();
        final currentQty = quantityController.text.trim().toLowerCase();
        final currentPrice = priceController.text.trim().toLowerCase();
        final currentWorkInPrice = workInPriceController.text.trim().toLowerCase();
        final currentPriorityPrice = priorityPriceController.text.trim().toLowerCase();
        final currentTechPrice = technicianPriceController.text.trim().toLowerCase();
        final currentOptions = optionsController.text.trim().toLowerCase();
        final currentCat = categoryController.text.trim().toLowerCase();
        final currentModel = modelController.text.trim().toLowerCase();
        final currentCcCode = ccCodeController.text.trim().toLowerCase();
        final currentSubCat = subCategoryController.text.trim().toLowerCase();
        final currentLoc = itemLocationController.text.trim().toLowerCase();
        final currentUom = ((uomDropdownValue == "Please select uom" ||
                    uomDropdownValue == "None")
                ? ""
                : uomDropdownValue)
            .toLowerCase();
        final currentDesc = itemDetailController.text.trim().toLowerCase();

        Map<String, dynamic>? exactDuplicate;

        for (var existing in currentList) {
          if (existing is Map) {
            final eSku = (existing['sku'] ?? existing['item_code'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eName = (existing['item_name'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eQty = (existing['quantity'] ?? existing['itemQuantity'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final ePrice = (existing['price'] ??
                    existing['itemRetailPrice'] ??
                    existing['item_price'] ??
                    '')
                .toString()
                .trim()
                .toLowerCase();
            final eWorkInPrice = (existing['work_in_price'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final ePriorityPrice = (existing['priority_price'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eTechPrice = (existing['technician_price'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eOptions = (existing['options'] ??
                    existing['item_options'] ??
                    existing['option_1'] ??
                    '')
                .toString()
                .trim()
                .toLowerCase();
            final eCat = (existing['category'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eModel = (existing['model'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eCcCode = (existing['cc_code'] ?? existing['ccCode'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eSubCat = (existing['sub_category'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eLoc = (existing['location'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eUom = (existing['uom'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            final eDesc = (existing['description'] ?? '')
                .toString()
                .trim()
                .toLowerCase();

            final bool sameIdentifier =
                (currentSku.isNotEmpty && eSku == currentSku) ||
                (currentName.isNotEmpty && eName == currentName);

            if (sameIdentifier) {
              final bool anyDifference = (eSku != currentSku) ||
                  (eName != currentName) ||
                  (eQty != currentQty) ||
                  (ePrice != currentPrice) ||
                  (eWorkInPrice != currentWorkInPrice) ||
                  (ePriorityPrice != currentPriorityPrice) ||
                  (eTechPrice != currentTechPrice) ||
                  (eOptions != currentOptions) ||
                  (eCat != currentCat) ||
                  (eModel != currentModel) ||
                  (eCcCode != currentCcCode) ||
                  (eSubCat != currentSubCat) ||
                  (eLoc != currentLoc) ||
                  (eUom != currentUom) ||
                  (eDesc != currentDesc);

              if (anyDifference) {
                // If even one field is different, it is a different item!
                isFieldDifferentVariant = true;
              } else {
                // All fields are exactly identical
                exactDuplicate = Map<String, dynamic>.from(existing);
                break;
              }
            }
          }
        }

        if (exactDuplicate != null) {
          final bool? proceed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.orange, size: 28),
                  SizedBox(width: 10),
                  Text("Item Already Exists",
                      style: TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              content: const Text(
                "An item with the exact same details (all fields identical) already exists in Dash.\n\nIf at least one field (Quantity, Price, Work-in Price, Priority Price, Technician Price, Options, Model, etc.) is different, it will be saved as a separate item.\n\nDo you still want to save another copy?",
                style: TextStyle(fontSize: 14),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text("Cancel"),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ColorsRes.secondaryButton,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text("Save Copy"),
                ),
              ],
            ),
          );

          if (proceed != true) {
            setState(() {
              btnDisable = false;
            });
            return;
          }
        }
      }

      if (isEditing && editKey.isNotEmpty) {
        final idx = currentList.indexWhere((e) =>
            (e is Map) &&
            ((e['_key'] ?? e['timestamp'] ?? '').toString() == editKey));
        if (idx != -1) {
          currentList[idx] = {
            ...currentList[idx] as Map,
            ...itemData,
          };
        } else {
          currentList.insert(0, {
            ...itemData,
            'quantity': quantityController.text.trim(),
            'itemQuantity': int.tryParse(quantityController.text.trim()) ?? 0,
          });
        }
      } else {
        currentList.insert(0, itemData);
      }
      await ItemsStorageHelper.instance.setItems(currentList);

      // 2. Sync to Firebase Realtime Database reliably (REST-first with SDK fallback)
      if (isEditing && editKey.isNotEmpty) {
        final bool saved = await AdminApprovalHelper.saveItemToRtdb(
          itemKey: editKey,
          data: itemData,
          isEdit: true,
        );
        if (!saved) {
          if (mounted) {
            setState(() => btnDisable = false);
            _showFeedbackSnackBar(
              "Failed to save changes to database. Please check internet and try again.",
              isError: true,
            );
          }
          return;
        }
      } else {
        final Map<String, dynamic> createPayload = {
          ...itemData,
          'created_at': DateTime.now().millisecondsSinceEpoch,
        };
        final bool saved = await AdminApprovalHelper.saveItemToRtdb(
          itemKey: newKey,
          data: createPayload,
          isEdit: false,
        );
        if (!saved) {
          if (mounted) {
            setState(() => btnDisable = false);
            _showFeedbackSnackBar(
              "Failed to save item to database. Please check internet and try again.",
              isError: true,
            );
          }
          return;
        }

        // Log initial stock for new item
        final int currentNewQty = int.tryParse(quantityController.text.trim()) ?? 0;
        if (currentNewQty > 0) {
          StockLogHelper.logNewItemStock(
            itemKey: newKey,
            itemName: itemNameController.text.trim(),
            sku: finalSku,
            initialQty: currentNewQty,
            category: categoryController.text.trim(),
            model: modelController.text.trim(),
          );
        }
      }

      // 3. Optional sync to backend API if item_code is present (non-blocking)
      if (itemCodeController.text.trim().isNotEmpty) {
        apiService
            .addNewItem(itemCodeController.text.trim(), itemData)
            .catchError((_) {});
      }

      _collectSuggestion(itemData);
      SuggestionsHelper.instance.saveNewItemWords(
        sku: itemCodeController.text,
        name: itemNameController.text,
        quantity: quantityController.text,
        price: priceController.text,
        workInPrice: workInPriceController.text,
        priorityPrice: priorityPriceController.text,
        technicianPrice: technicianPriceController.text,
        category: categoryController.text,
        model: modelController.text,
        ccCode: ccCodeController.text,
        subCategory: subCategoryController.text,
        options: optionsController.text,
        location: itemLocationController.text,
        description: itemDetailController.text,
      );

      final String numericSuffix = skuReallocated
          ? ' • SKU: $previousNumericSku → $finalNumericSku'
          : (finalNumericSku.isNotEmpty ? ' • SKU: $finalNumericSku' : '');

      if (isEditing) {
        _showFeedbackSnackBar("Item updated successfully!$numericSuffix");
        if (mounted) {
          Navigator.pop(context, "Item updated successfully!$numericSuffix");
        }
        return;
      }

      if (widget.isClone) {
        _showFeedbackSnackBar("Cloned item saved successfully!$numericSuffix");
        if (mounted) {
          Navigator.pop(context, "Cloned item saved successfully!$numericSuffix");
        }
        return;
      }

      // Success SnackBar & Form reset if adding new item
      _showFeedbackSnackBar(
        isFieldDifferentVariant
            ? "Saved as a new different item!$numericSuffix"
            : "Item saved successfully!$numericSuffix",
      );

      setState(() {
        _todayItemCount++;
        _secondsElapsed = 0;
        itemCodeController.clear();
        itemNameController.clear();
        quantityController.clear();
        priceController.clear();
        workInPriceController.clear();
        priorityPriceController.clear();
        technicianPriceController.clear();
        categoryController.clear();
        modelController.clear();
        ccCodeController.clear();
        subCategoryController.clear();
        optionsController.clear();
        _selectedImageFile = null;
        _base64Image = null;
        itemLocationController.clear();
        uomDropdownValue = "Please select uom";
        itemSelected = false;
        itemDetailController.clear();
        _needAdminApproval = false;
        _adminApprovalCommentController.clear();
        _previewNumericSku = null;
        btnDisable = false;
      });
      _scheduleNumericSkuPreview();

    } catch (e) {
      if (mounted) {
        setState(() {
          btnDisable = false;
        });
      }
      final cleanErr = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      _showFeedbackSnackBar("Could not save item. $cleanErr", isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(),
          ),
          shadowColor: Colors.transparent,
          title: Text(
            widget.isClone
                ? "CLONE ITEM"
                : (isEditMode
                    ? "EDIT ITEM"
                    : (AppLocalizations.of(context)?.addNewItem ?? "ADD NEW ITEM")),
            style: const TextStyle(letterSpacing: 2, fontSize: 18, fontWeight: FontWeight.bold),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.dashboard_outlined),
              tooltip: "Open Dash",
              onPressed: () {
                Navigator.pushNamed(context, DashScreen.routeName);
              },
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(48),
            child: Container(
              color: ColorsRes.appBarBG,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withOpacity(0.3),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Timer to measure time spent adding one item
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.timer_outlined,
                          color: Colors.white,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          "Timer: ",
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          _formatTime(_secondsElapsed),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: _resetTimer,
                          borderRadius: BorderRadius.circular(12),
                          child: const Tooltip(
                            message: "Reset Timer",
                            child: Padding(
                              padding: EdgeInsets.all(3),
                              child: Icon(
                                Icons.refresh_rounded,
                                size: 16,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    // Today's items count in the same position
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.today_rounded,
                          color: Colors.white,
                          size: 17,
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          "Today: ",
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            "$_todayItemCount",
                            style: const TextStyle(
                              color: ColorsRes.appBarBG,
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          centerTitle: true,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 16, bottom: 40),
          child: Form(
            key: formKey,
            child: Column(
              children: [
                // Admin Approval Pending banner at the very top when flagged
                if (_isAdminApprovalPending)
                  AdminApprovalPendingBanner(
                    comment: _pendingApprovalComment,
                    requestedBy: _pendingApprovalRequestedBy,
                    margin: EdgeInsets.fromLTRB(
                      MediaQuery.of(context).size.width / 12,
                      0,
                      MediaQuery.of(context).size.width / 12,
                      12,
                    ),
                  ),

                // Photo upload field (take photo / choose from gallery)
                _buildPhotoUploadField(),

                // Need Admin Approval checkbox + optional comment (before text fields)
                if (!_isAdminApprovalPending)
                  AdminApprovalCheckboxSection(
                    value: _needAdminApproval,
                    onChanged: (val) {
                      setState(() {
                        _needAdminApproval = val;
                      });
                    },
                    commentController: _adminApprovalCommentController,
                    margin: EdgeInsets.symmetric(
                      horizontal: MediaQuery.of(context).size.width / 12,
                      vertical: 8,
                    ),
                  ),

                // Item Name (manual type + suggestions)
                _buildField(
                  controller: itemNameController,
                  focusNode: itemNameFocusNode,
                  suggestions: _nameSuggestions,
                  labelText:
                      AppLocalizations.of(context)?.itemName ?? "Item Name",
                  hintText: "Enter item name",
                ),

                // Quantity (read-only in Edit mode -> opens Stock In/Out page)
                _buildField(
                  controller: quantityController,
                  focusNode: quantityFocusNode,
                  suggestions: isEditMode ? null : _quantitySuggestions,
                  labelText: isEditMode ? "Quantity (Read-Only)" : "Quantity",
                  hintText: "Enter quantity",
                  keyboardType: TextInputType.number,
                  readOnly: isEditMode,
                  onFieldTap: isEditMode ? _openStockInOutForQuantity : null,
                  helperText: isEditMode
                      ? "Tap to adjust stock on Stock In / Out page"
                      : null,
                  customSuffix: isEditMode
                      ? Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: _openStockInOutForQuantity,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.green.shade50,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: Colors.green.shade300,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.swap_vert_rounded,
                                        size: 16,
                                        color: Colors.green.shade800,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        "Stock In/Out",
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.green.shade800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : null,
                ),

                // Price (manual type + suggestions)
                _buildField(
                  controller: priceController,
                  focusNode: priceFocusNode,
                  suggestions: _priceSuggestions,
                  labelText: "Price",
                  hintText: "Enter price",
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                ),

                // Work-in Price (manual type + suggestions - optional)
                _buildField(
                  controller: workInPriceController,
                  focusNode: workInPriceFocusNode,
                  suggestions: _workInPriceSuggestions,
                  labelText: "Work-in Price",
                  hintText: "Enter work-in price (optional)",
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                ),

                // Priority Price (manual type + suggestions - optional)
                _buildField(
                  controller: priorityPriceController,
                  focusNode: priorityPriceFocusNode,
                  suggestions: _priorityPriceSuggestions,
                  labelText: "Priority Price",
                  hintText: "Enter priority price (optional)",
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                ),

                // Technician Price (manual type + suggestions - optional)
                _buildField(
                  controller: technicianPriceController,
                  focusNode: technicianPriceFocusNode,
                  suggestions: _technicianPriceSuggestions,
                  labelText: "Technician Price",
                  hintText: "Enter technician price (optional)",
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                ),

                // Category (manual type + scan + suggestions)
                _buildField(
                  controller: categoryController,
                  focusNode: categoryFocusNode,
                  suggestions: _categorySuggestions,
                  labelText:
                      AppLocalizations.of(context)?.itemCategory ?? "Category",
                  hintText: "Type category or tap scan icon",
                  scanable: true,
                ),

                // Model (manual type + scan + suggestions)
                _buildField(
                  controller: modelController,
                  focusNode: modelFocusNode,
                  suggestions: _modelSuggestions,
                  labelText: "Model",
                  hintText: "Type model or tap scan icon",
                  scanable: true,
                ),

                // CC Code (accepts both text and numbers + suggestions)
                _buildField(
                  controller: ccCodeController,
                  focusNode: ccCodeFocusNode,
                  suggestions: _ccCodeSuggestions,
                  labelText: "CC Code",
                  hintText: "Enter CC code (text & numbers)",
                  keyboardType: TextInputType.text,
                ),

                // Sub Category (manual type + suggestions)
                _buildField(
                  controller: subCategoryController,
                  focusNode: subCategoryFocusNode,
                  suggestions: _subCategorySuggestions,
                  labelText: AppLocalizations.of(context)?.itemSubCategory ??
                      "Sub Category",
                  hintText: "Enter sub category",
                ),

                // Item Options (manual type + suggestions)
                _buildField(
                  controller: optionsController,
                  focusNode: optionsFocusNode,
                  suggestions: _optionsSuggestions,
                  labelText: "Item Options",
                  hintText: "Enter item options",
                ),

                // Location (manual type + suggestions)
                _buildField(
                  controller: itemLocationController,
                  focusNode: itemLocationFocusNode,
                  suggestions: _locationSuggestions,
                  labelText:
                      AppLocalizations.of(context)?.itemLocation ?? "Location",
                  hintText: "Enter location",
                ),

                // UOM
                _buildUomDropdown(),

                // Description (manual type + suggestions)
                _buildField(
                  controller: itemDetailController,
                  suggestions: _descriptionSuggestions,
                  labelText: AppLocalizations.of(context)?.itemDescription ??
                      "Description",
                  hintText: "Enter item description",
                  maxLines: 3,
                ),

                // Short Unique Numeric SKU
                _buildNumericSkuCard(),

                const SizedBox(height: 24),

                // Submit button - Clean "Save Item" / "Update Item"
                SlideAnimation(
                  position: 3,
                  itemCount: 10,
                  slideDirection: SlideDirection.fromRight,
                  animationController: _animationController,
                  child: CupertinoButton(
                    color: ColorsRes.secondaryButton,
                    onPressed: btnDisable ? null : submitForm,
                    child: RichText(
                      text: TextSpan(
                        children: [
                          WidgetSpan(
                            child: Icon(
                              btnDisable
                                  ? Icons.hourglass_top_rounded
                                  : (isEditMode
                                      ? Icons.check_circle_outline
                                      : Icons.save_rounded),
                              size: 20,
                              color: Colors.black,
                            ),
                          ),
                          const WidgetSpan(child: SizedBox(width: 8)),
                          TextSpan(
                            text: btnDisable
                                ? "Saving..."
                                : (isEditMode ? "Update Item" : "Save Item"),
                            style: const TextStyle(
                              fontSize: 17,
                              color: ColorsRes.black,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
