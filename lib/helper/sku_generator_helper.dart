class SkuGeneratorHelper {
  /// Category mapping dictionary for common electrical, refrigeration, and spare parts.
  static final Map<String, String> categoryMap = {
    "fuse": "FUS",
    "fuses": "FUS",
    "wire": "WIR",
    "wires": "WIR",
    "cable": "CBL",
    "cables": "CBL",
    "switch": "SWT",
    "switches": "SWT",
    "socket": "SOC",
    "sockets": "SOC",
    "breaker": "MCB",
    "breakers": "MCB",
    "mcb": "MCB",
    "rccb": "RCCB",
    "isolator": "ISO",
    "capacitor": "CAP",
    "capacitors": "CAP",
    "relay": "REL",
    "relays": "REL",
    "transformer": "TRF",
    "transformers": "TRF",
    "motor": "MOT",
    "motors": "MOT",
    "fan": "FAN",
    "fans": "FAN",
    "pump": "PMP",
    "pumps": "PMP",
    "lamp": "LMP",
    "lamps": "LMP",
    "light": "LGT",
    "lights": "LGT",
    "led": "LED",
    "magnetron": "MAG",
    "pcb": "PCB",
    "board": "PCB",
    "sensor": "SEN",
    "sensors": "SEN",
    "thermostat": "THM",
    "compressor": "CMP",
    "commercial refrigeration": "REF",
    "refrigeration": "REF",
    "reach-in freezers": "FRZ",
    "reach-in coolers": "CLR",
    "display freezers": "DFR",
    "display chillers": "DCH",
    "freezer": "FRZ",
    "chiller": "CHL",
    "ice machine": "ICE",
    "ice machines": "ICE",
    "cold room": "CR",
    "electrical": "ELE",
    "spare parts": "SPR",
    "spare": "SPR",
    "tools": "TOL",
  };

  /// Common brand mapping
  static final Map<String, String> brandMap = {
    "orange": "ORG",
    "kelani": "KEL",
    "acl": "ACL",
    "schneider": "SCH",
    "panasonic": "PAN",
    "sierra": "SRA",
    "kevilton": "KVL",
    "generic": "GEN",
    "none": "GEN",
    "oem": "GEN",
    "lg": "LG",
    "samsung": "SAM",
    "singer": "SNG",
    "damro": "DMR",
    "innovex": "INV",
    "wijaya": "WIJ",
    "vijaya": "WIJ",
  };

  /// Common color mapping
  static final Map<String, String> colorMap = {
    "red": "RED",
    "blue": "BLU",
    "black": "BLK",
    "white": "WHT",
    "yellow": "YEL",
    "green": "GRN",
    "brown": "BRN",
    "grey": "GRY",
    "gray": "GRY",
  };

  /// Generates a standardized, clean SKU code following `CAT-BRD-SPEC-VAR`
  /// Example outputs:
  /// - `FUS-GEN-5KV-09`
  /// - `WIR-KEL-25M-RED`
  /// - `SWT-ORG-1G1W-WHT`
  /// - `MCB-SCH-16A-1P`
  static String generateSku({
    String? category,
    String? brandOrModel,
    String? specOrSubCategory,
    String? variantOrOption,
    String? itemName,
  }) {
    final cleanItemName = (itemName ?? '').trim();
    final cleanCat = (category ?? '').trim();
    final cleanBrd = (brandOrModel ?? '').trim();
    final cleanSpec = (specOrSubCategory ?? '').trim();
    final cleanVar = (variantOrOption ?? '').trim();

    // 1. Resolve CATEGORY (3-4 chars)
    String catCode = _resolveCategory(cleanCat, cleanItemName);

    // 2. Resolve BRAND / MODEL (3-5 chars)
    String brdCode = _resolveBrand(cleanBrd, cleanItemName);

    // 3. Resolve SPECIFICATION / RATING (2-5 chars)
    String specCode = _resolveSpec(cleanSpec, cleanItemName);

    // 4. Resolve VARIANT / OPTION (2-4 chars)
    String varCode = _resolveVariant(cleanVar, cleanItemName);

    // Assemble components
    final parts = <String>[];
    if (catCode.isNotEmpty) parts.add(catCode);
    if (brdCode.isNotEmpty) parts.add(brdCode);
    if (specCode.isNotEmpty) parts.add(specCode);
    if (varCode.isNotEmpty) parts.add(varCode);

    // Fallback if everything is empty
    if (parts.isEmpty) {
      return "ITM-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}";
    }

    return parts.join("-").toUpperCase();
  }

  static String _cleanToken(String text) {
    return text.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toUpperCase();
  }

  static String _resolveCategory(String cat, String itemName) {
    final lowerCat = cat.toLowerCase();
    for (final entry in categoryMap.entries) {
      if (lowerCat.contains(entry.key)) return entry.value;
    }
    // Try to find in item name
    final lowerName = itemName.toLowerCase();
    for (final entry in categoryMap.entries) {
      if (lowerName.contains(entry.key)) return entry.value;
    }

    // Default to first 3 letters of category
    final cleaned = _cleanToken(cat);
    if (cleaned.length >= 3) return cleaned.substring(0, 3);
    if (cleaned.isNotEmpty) return cleaned;

    return "GEN";
  }

  static String _resolveBrand(String brd, String itemName) {
    final lowerBrd = brd.toLowerCase();
    for (final entry in brandMap.entries) {
      if (lowerBrd.contains(entry.key)) return entry.value;
    }
    final lowerName = itemName.toLowerCase();
    for (final entry in brandMap.entries) {
      if (lowerName.contains(entry.key)) return entry.value;
    }

    // If model number entered (e.g. 2M214, AF23)
    final cleaned = _cleanToken(brd);
    if (cleaned.isNotEmpty) {
      return cleaned.length > 5 ? cleaned.substring(0, 5) : cleaned;
    }

    return "GEN";
  }

  static String _resolveSpec(String spec, String itemName) {
    final cleaned = _cleanToken(spec);
    if (cleaned.isNotEmpty) {
      return cleaned.length > 5 ? cleaned.substring(0, 5) : cleaned;
    }

    // Try extracting from item name: voltage/amps/mm/watts/HP
    // e.g. 5KV, 240V, 10A, 16A, 1.0mm, 2.5mm, 100W, 1/2HP
    final specMatch = RegExp(r'\b(\d+(?:\.\d+)?\s*(?:KV|V|A|MM|W|HP|UF|MFD|PIN|P))\b', caseSensitive: false)
        .firstMatch(itemName);
    if (specMatch != null) {
      return specMatch.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    }

    return "STD";
  }

  static String _resolveVariant(String variant, String itemName) {
    final lowerVar = variant.toLowerCase();
    for (final entry in colorMap.entries) {
      if (lowerVar.contains(entry.key)) return entry.value;
    }
    final lowerName = itemName.toLowerCase();
    for (final entry in colorMap.entries) {
      if (lowerName.contains(entry.key)) return entry.value;
    }

    // Try extracting decimal rating (e.g. 0.9A -> 09, 0.8A -> 08)
    final decimalMatch = RegExp(r'\b0\.(\d+)\b').firstMatch(variant.isNotEmpty ? variant : itemName);
    if (decimalMatch != null) {
      return "0${decimalMatch.group(1)}";
    }

    // Try 1-Gang / 2-Gang
    final gangMatch = RegExp(r'(\d+)\s*G(?:ANG)?', caseSensitive: false).firstMatch(variant.isNotEmpty ? variant : itemName);
    if (gangMatch != null) {
      return "${gangMatch.group(1)}G";
    }

    // Try 1-Pole / 2-Pole
    final poleMatch = RegExp(r'(\d+)\s*P(?:OLE)?', caseSensitive: false).firstMatch(variant.isNotEmpty ? variant : itemName);
    if (poleMatch != null) {
      return "${poleMatch.group(1)}P";
    }

    final cleaned = _cleanToken(variant);
    if (cleaned.isNotEmpty) {
      return cleaned.length > 4 ? cleaned.substring(0, 4) : cleaned;
    }

    return "01";
  }
}
