import 'dart:async';
import 'package:firebase_database/firebase_database.dart';
import 'package:localstorage/localstorage.dart';
import 'package:qfix_nitmo_new/helper/category_normalizer.dart';

/// Comprehensive suggestion manager for Add/Edit item screens.
/// Combines pre-seeded commercial refrigeration & HVAC keywords,
/// local persistent cache, and safe lightweight RTDB query (limited to 30 items)
/// to prevent OutOfMemory crashes while providing instant typing suggestions.
class SuggestionsHelper {
  static final SuggestionsHelper instance = SuggestionsHelper._internal();
  SuggestionsHelper._internal();

  final LocalStorage _storage = LocalStorage('qfix_suggestions');
  bool _initialized = false;

  // In-memory sets
  final Set<String> skuSuggestions = {};
  final Set<String> nameSuggestions = {};
  final Set<String> quantitySuggestions = {};
  final Set<String> priceSuggestions = {};
  final Set<String> workInPriceSuggestions = {};
  final Set<String> priorityPriceSuggestions = {};
  final Set<String> technicianPriceSuggestions = {};
  final Set<String> categorySuggestions = {};
  final Set<String> modelSuggestions = {};
  final Set<String> ccCodeSuggestions = {};
  final Set<String> subCategorySuggestions = {};
  final Set<String> optionsSuggestions = {};
  final Set<String> locationSuggestions = {};
  final Set<String> descriptionSuggestions = {};

  // Pre-seeded Industry Keywords
  static const List<String> seedCategories = [
    "Commercial Refrigeration",
    "Reach-In Freezers",
    "Reach-In Coolers",
    "Display Freezers",
    "Display Chillers",
    "Ice Machines",
    "Walk-In Freezers",
    "Under-Counter Chillers",
    "Salad Bars",
    "Beverage Coolers",
    "Bakery Equipment",
    "Kitchen Equipment",
    "Spare Parts",
    "Electrical",
    "Compressor Units",
    "Condensing Units",
    "Cold Room Panels",
    "Supermarket Equipment",
  ];

  static const List<String> seedLocations = [
    "Main Warehouse",
    "Colombo Store",
    "Warehouse A",
    "Warehouse B",
    "Showroom",
    "Section 1",
    "Section 2",
    "Section 3",
    "Shelf A",
    "Shelf B",
    "Shelf C",
    "Cold Room 1",
    "Cold Room 2",
    "Repair Center",
    "Transit Store",
    "Assembly Bay",
  ];

  static const List<String> seedModels = [
    "AF23 1-Door",
    "AF49 2-Door",
    "AF72 3-Door",
    "AR23 Refrigerator",
    "AR49 2-Door Refrigerator",
    "CF10 Chest Freezer",
    "BC300 Bottle Cooler",
    "IM-50 Ice Maker",
    "GN2100 Under-Counter",
    "SD-350 Sliding Door",
    "VR-1200 Display",
    "Heavy Duty",
    "Standard Model",
    "Inverter Pro",
  ];

  static const List<String> seedOptions = [
    "Single Door",
    "Double Door",
    "Triple Door",
    "Glass Door",
    "Solid Door",
    "Top Mounted",
    "Bottom Mounted",
    "Digital Thermostat",
    "Auto Defrost",
    "LED Lighting",
    "Stainless Steel",
    "Castor Wheels",
    "Inverter",
    "R290 Refrigerant",
    "R134a Refrigerant",
    "R404a Refrigerant",
  ];

  static const List<String> seedSubCategories = [
    "1-Door",
    "2-Door",
    "3-Door",
    "Sliding Door",
    "Swing Door",
    "Upright",
    "Chest",
    "Countertop",
    "Under-Counter",
    "Drop-In",
    "Pass-Through",
    "Roll-In",
  ];

  static const List<String> seedDescriptions = [
    "Stainless steel interior and exterior with digital thermostat.",
    "Heavy duty compressor with eco-friendly R290 refrigerant.",
    "Automatic defrost system with heated condensation drain pan.",
    "Adjustable heavy-duty PVC coated wire shelves.",
    "Self-closing doors with stay-open feature and magnetic gaskets.",
    "Bottom mounted condensing unit for easy maintenance.",
    "Top mounted refrigeration system with rapid temperature pull-down.",
  ];

  static const List<String> seedQuantities = [
    "1", "2", "3", "4", "5", "10", "12", "15", "20", "24", "50", "100"
  ];

  static const List<String> seedPrices = [
    "500", "1000", "1500", "2500", "5000", "7500", "10000", "15000",
    "25000", "50000", "75000", "100000", "150000", "250000", "350000",
  ];

  static const List<String> seedNames = [
    "Display Chiller 2-Door",
    "Display Chiller 3-Door",
    "Display Freezer 2-Door",
    "Upright Chiller 1-Door",
    "Upright Freezer 1-Door",
    "Under Counter Chiller",
    "Under Counter Freezer",
    "Chest Freezer 300L",
    "Chest Freezer 500L",
    "Ice Maker Machine 50kg",
    "Ice Maker Machine 100kg",
    "Salad Bar Chiller",
    "Cake Showcase 3ft",
    "Cake Showcase 4ft",
    "Beverage Cooler 1-Door",
    "Beverage Cooler 2-Door",
    "Cold Room Evaporator",
    "Compressor 1/2 HP",
    "Compressor 3/4 HP",
    "Compressor 1 HP",
    "Digital Temperature Controller",
    "Door Gasket Magnetic",
    "Copper Filter Drier",
    "Expansion Valve",
    "Condenser Fan Motor",
    "Evaporator Fan Motor",
    "R134a Gas Can",
    "R404a Gas Can",
    "R290 Gas Can",
  ];

  static const List<String> seedSkus = [
    "SKU-CHL-001",
    "SKU-FRZ-001",
    "SKU-CMP-001",
    "SKU-FAN-001",
    "SKU-VAL-001",
    "SKU-GAS-001",
    "SKU-ICE-001",
  ];

  /// Initialize suggestions from seeds, local storage, and safe RTDB fetch
  Future<void> init() async {
    if (_initialized) return;
    _loadSeedKeywords();

    // Load from local storage
    await _loadFromLocalStorage();

    // Safely load recent items from RTDB (limit to 50 to avoid OOM)
    await _fetchSafeRtdbSuggestions();

    _initialized = true;
  }

  void _loadSeedKeywords() {
    nameSuggestions.addAll(seedNames);
    skuSuggestions.addAll(seedSkus);
    _mergeCategoryList(seedCategories);
    locationSuggestions.addAll(seedLocations);
    modelSuggestions.addAll(seedModels);
    optionsSuggestions.addAll(seedOptions);
    subCategorySuggestions.addAll(seedSubCategories);
    descriptionSuggestions.addAll(seedDescriptions);
    quantitySuggestions.addAll(seedQuantities);
    priceSuggestions.addAll(seedPrices);
  }

  Future<void> _loadFromLocalStorage() async {
    try {
      await _storage.ready;
      final raw = _storage.getItem('words');
      if (raw is Map) {
        _mergeList(skuSuggestions, raw['sku']);
        _mergeList(nameSuggestions, raw['name']);
        _mergeList(quantitySuggestions, raw['quantity']);
        _mergeList(priceSuggestions, raw['price']);
        _mergeList(workInPriceSuggestions, raw['work_in']);
        _mergeList(priorityPriceSuggestions, raw['priority']);
        _mergeList(technicianPriceSuggestions, raw['tech']);
        _mergeCategoryList(raw['category']);
        _mergeList(modelSuggestions, raw['model']);
        _mergeList(ccCodeSuggestions, raw['cc_code']);
        _mergeList(subCategorySuggestions, raw['sub_category']);
        _mergeList(optionsSuggestions, raw['options']);
        _mergeList(locationSuggestions, raw['location']);
        _mergeList(descriptionSuggestions, raw['description']);
      }
    } catch (e) {
      print("SuggestionsHelper _loadFromLocalStorage error: $e");
    }
  }

  void _mergeCategoryList(dynamic list) {
    if (list is List) {
      for (var it in list) {
        final s = CategoryNormalizer.normalize(it?.toString() ?? '');
        if (s.isNotEmpty) categorySuggestions.add(s);
      }
    }
  }

  void _mergeList(Set<String> target, dynamic list) {
    if (list is List) {
      for (var it in list) {
        final s = it?.toString().trim() ?? '';
        if (s.isNotEmpty) target.add(s);
      }
    }
  }

  /// Safe RTDB query: Only queries the last 30 items or dedicated suggestions node
  /// NEVER queries the whole root node to prevent OutOfMemory crashes.
  Future<void> _fetchSafeRtdbSuggestions() async {
    try {
      // 1. Fetch lightweight suggestions node if exists
      final sugSnap = await FirebaseDatabase.instance
          .ref('vijaya_holding/suggestions')
          .get()
          .timeout(const Duration(seconds: 4));
      if (sugSnap.value is Map) {
        final Map map = sugSnap.value as Map;
        map.forEach((k, v) {
          if (v is List) {
            final key = k.toString();
            if (key == 'categories') _mergeCategoryList(v);
            if (key == 'locations') _mergeList(locationSuggestions, v);
            if (key == 'models') _mergeList(modelSuggestions, v);
            if (key == 'names') _mergeList(nameSuggestions, v);
            if (key == 'options') _mergeList(optionsSuggestions, v);
          }
        });
      }

      // 2. Query both push-key items (starts with '-') and timestamp items safely
      try {
        final snapFirst = await FirebaseDatabase.instance
            .ref('vijaya_holding/items')
            .limitToFirst(50)
            .get()
            .timeout(const Duration(seconds: 5));
        if (snapFirst.value is Map) {
          (snapFirst.value as Map).forEach((k, v) {
            if (v is Map) collectFromItem(v);
          });
        }
      } catch (_) {}

      try {
        final snapLast = await FirebaseDatabase.instance
            .ref('vijaya_holding/items')
            .limitToLast(50)
            .get()
            .timeout(const Duration(seconds: 5));
        if (snapLast.value is Map) {
          (snapLast.value as Map).forEach((k, v) {
            if (v is Map) collectFromItem(v);
          });
        }
      } catch (_) {}

      _persistToLocalStorage();
    } catch (e) {
      print("SuggestionsHelper safe RTDB fetch notice: $e");
    }
  }

  /// Collect words from an item map
  void collectFromItem(Map item) {
    final sku = (item['sku'] ?? item['item_code'] ?? '').toString().trim();
    final name = (item['item_name'] ?? item['itemName'] ?? '').toString().trim();
    final qty = (item['quantity'] ?? item['itemQuantity'] ?? '').toString().trim();
    final price = (item['price'] ?? item['itemRetailPrice'] ?? '').toString().trim();
    final workIn = (item['work_in_price'] ?? '').toString().trim();
    final priority = (item['priority_price'] ?? '').toString().trim();
    final tech = (item['technician_price'] ?? '').toString().trim();
    final cat = CategoryNormalizer.normalize((item['category'] ?? '').toString());
    final model = (item['model'] ?? item['itemModel'] ?? '').toString().trim();
    final ccCode = (item['cc_code'] ?? item['ccCode'] ?? '').toString().trim();
    final subCat = (item['sub_category'] ?? '').toString().trim();
    final opts = (item['options'] ?? item['item_options'] ?? '').toString().trim();
    final opt1 = (item['option_1'] ?? '').toString().trim();
    final opt2 = (item['option_2'] ?? '').toString().trim();
    final loc = (item['location'] ?? '').toString().trim();
    final desc = (item['description'] ?? item['itemDescription'] ?? '').toString().trim();

    if (sku.isNotEmpty) skuSuggestions.add(sku);
    if (name.isNotEmpty) nameSuggestions.add(name);
    if (qty.isNotEmpty) quantitySuggestions.add(qty);
    if (price.isNotEmpty) priceSuggestions.add(price);
    if (workIn.isNotEmpty) workInPriceSuggestions.add(workIn);
    if (priority.isNotEmpty) priorityPriceSuggestions.add(priority);
    if (tech.isNotEmpty) technicianPriceSuggestions.add(tech);
    if (cat.isNotEmpty) categorySuggestions.add(cat);
    if (model.isNotEmpty) modelSuggestions.add(model);
    if (ccCode.isNotEmpty) ccCodeSuggestions.add(ccCode);
    if (subCat.isNotEmpty) subCategorySuggestions.add(subCat);
    if (opts.isNotEmpty) optionsSuggestions.add(opts);
    if (opt1.isNotEmpty) optionsSuggestions.add(opt1);
    if (opt2.isNotEmpty) optionsSuggestions.add(opt2);
    if (loc.isNotEmpty) locationSuggestions.add(loc);
    if (desc.isNotEmpty) descriptionSuggestions.add(desc);

    final extra = item['extra_options'];
    if (extra is Map) {
      extra.forEach((k, v) {
        final val = v?.toString().trim() ?? '';
        if (val.isNotEmpty) optionsSuggestions.add(val);
      });
    }
  }

  /// Bulk collect suggestions from all database items
  void collectFromItems(List items) {
    for (var it in items) {
      if (it is Map) {
        collectFromItem(it);
      }
    }
    _persistToLocalStorage();
  }

  /// Persists current suggestion sets to local storage and RTDB
  Future<void> saveNewItemWords({
    String? sku,
    String? name,
    String? quantity,
    String? price,
    String? workInPrice,
    String? priorityPrice,
    String? technicianPrice,
    String? category,
    String? model,
    String? ccCode,
    String? subCategory,
    String? options,
    String? location,
    String? description,
  }) async {
    if (sku != null && sku.trim().isNotEmpty) skuSuggestions.add(sku.trim());
    if (name != null && name.trim().isNotEmpty) nameSuggestions.add(name.trim());
    if (quantity != null && quantity.trim().isNotEmpty) quantitySuggestions.add(quantity.trim());
    if (price != null && price.trim().isNotEmpty) priceSuggestions.add(price.trim());
    if (workInPrice != null && workInPrice.trim().isNotEmpty) workInPriceSuggestions.add(workInPrice.trim());
    if (priorityPrice != null && priorityPrice.trim().isNotEmpty) priorityPriceSuggestions.add(priorityPrice.trim());
    if (technicianPrice != null && technicianPrice.trim().isNotEmpty) technicianPriceSuggestions.add(technicianPrice.trim());
    if (category != null) {
      final normCat = CategoryNormalizer.normalize(category);
      if (normCat.isNotEmpty) categorySuggestions.add(normCat);
    }
    if (model != null && model.trim().isNotEmpty) modelSuggestions.add(model.trim());
    if (ccCode != null && ccCode.trim().isNotEmpty) ccCodeSuggestions.add(ccCode.trim());
    if (subCategory != null && subCategory.trim().isNotEmpty) subCategorySuggestions.add(subCategory.trim());
    if (options != null && options.trim().isNotEmpty) optionsSuggestions.add(options.trim());
    if (location != null && location.trim().isNotEmpty) locationSuggestions.add(location.trim());
    if (description != null && description.trim().isNotEmpty) descriptionSuggestions.add(description.trim());

    await _persistToLocalStorage();

    // Also mirror to RTDB lightweight suggestions node
    final cleanCategories =
        CategoryNormalizer.deduplicateCategories(categorySuggestions).take(500).toList();
    try {
      FirebaseDatabase.instance.ref('vijaya_holding/suggestions').update({
        'categories': cleanCategories,
        'locations': locationSuggestions.take(100).toList(),
        'models': modelSuggestions.take(100).toList(),
        'cc_codes': ccCodeSuggestions.take(100).toList(),
        'names': nameSuggestions.take(150).toList(),
        'options': optionsSuggestions.take(100).toList(),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {}
  }

  Future<void> _persistToLocalStorage() async {
    try {
      await _storage.ready;
      final cleanCategories =
          CategoryNormalizer.deduplicateCategories(categorySuggestions).take(500).toList();
      await _storage.setItem('words', {
        'sku': skuSuggestions.take(250).toList(),
        'name': nameSuggestions.take(500).toList(),
        'quantity': quantitySuggestions.take(50).toList(),
        'price': priceSuggestions.take(50).toList(),
        'work_in': workInPriceSuggestions.take(50).toList(),
        'priority': priorityPriceSuggestions.take(50).toList(),
        'tech': technicianPriceSuggestions.take(50).toList(),
        'category': cleanCategories,
        'model': modelSuggestions.take(150).toList(),
        'cc_code': ccCodeSuggestions.take(150).toList(),
        'sub_category': subCategorySuggestions.take(80).toList(),
        'options': optionsSuggestions.take(100).toList(),
        'location': locationSuggestions.take(100).toList(),
        'description': descriptionSuggestions.take(80).toList(),
      });
    } catch (e) {
      print("SuggestionsHelper _persistToLocalStorage error: $e");
    }
  }
}
