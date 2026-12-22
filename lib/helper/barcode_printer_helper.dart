import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:barcode/barcode.dart' as bc;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:blue_thermal_printer/blue_thermal_printer.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:qfix_nitmo_new/helper/sku_generator_helper.dart';
import 'package:qfix_nitmo_new/helper/numeric_sku_helper.dart';

enum PrintConnectionMode {
  bluetooth,
  cable,
}

enum BarcodeLabelSize {
  label50x30,
  label40x25,
  label70x40,
  roll58,
  roll80,
  sheetA4,
}

extension BarcodeLabelSizeExtension on BarcodeLabelSize {
  String get label {
    switch (this) {
      case BarcodeLabelSize.label50x30:
        return '50mm x 30mm (Standard Label)';
      case BarcodeLabelSize.label40x25:
        return '40mm x 25mm (Compact Label)';
      case BarcodeLabelSize.label70x40:
        return '70mm x 40mm (Large Label)';
      case BarcodeLabelSize.roll58:
        return '58mm Thermal Roll';
      case BarcodeLabelSize.roll80:
        return '80mm Thermal Roll';
      case BarcodeLabelSize.sheetA4:
        return 'A4 Sheet (Multi-label Grid)';
    }
  }

  double get widthMm {
    switch (this) {
      case BarcodeLabelSize.label50x30:
        return 50;
      case BarcodeLabelSize.label40x25:
        return 40;
      case BarcodeLabelSize.label70x40:
        return 70;
      case BarcodeLabelSize.roll58:
        return 58;
      case BarcodeLabelSize.roll80:
        return 80;
      case BarcodeLabelSize.sheetA4:
        return 210;
    }
  }

  double get heightMm {
    switch (this) {
      case BarcodeLabelSize.label50x30:
        return 30;
      case BarcodeLabelSize.label40x25:
        return 25;
      case BarcodeLabelSize.label70x40:
        return 40;
      case BarcodeLabelSize.roll58:
        return 40;
      case BarcodeLabelSize.roll80:
        return 50;
      case BarcodeLabelSize.sheetA4:
        return 297;
    }
  }

  PdfPageFormat toPdfFormat() {
    if (this == BarcodeLabelSize.sheetA4) {
      return PdfPageFormat.a4;
    }
    return PdfPageFormat(
      widthMm * PdfPageFormat.mm,
      heightMm * PdfPageFormat.mm,
      marginAll: 2 * PdfPageFormat.mm,
    );
  }
}

class BarcodePrinterHelper {
  // Static memory cache for printer settings across app session
  static PrintConnectionMode savedConnectionMode = PrintConnectionMode.bluetooth;
  static BarcodeLabelSize savedLabelSize = BarcodeLabelSize.label50x30;
  static String? savedBluetoothDeviceAddress;
  static Printer? savedCablePrinter;
  static String storeHeader = 'WIJAYA HOLDINGS';
  static String savedPrinterIp = '';
  static int savedPrinterPort = 9100;
  static bool savedIsStickerLabel = true;
  static int savedHorizontalOffsetDots = 0;

  /// Formats price cleanly with 'Rs.' prefix and thousands commas (e.g. 17950 -> "Rs. 17,950")
  static String formatPrice(String rawPrice) {
    if (rawPrice.isEmpty) return '';
    final trimmed = rawPrice.trim();
    final clean = trimmed
        .replaceAll(RegExp(r'^(rs\.?|lkr)\s*', caseSensitive: false), '')
        .replaceAll(',', '')
        .trim();
    final numVal = double.tryParse(clean);
    if (numVal != null) {
      if (numVal == numVal.roundToDouble()) {
        final int intVal = numVal.toInt();
        final formatted = intVal.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
        return 'Rs. $formatted';
      } else {
        final parts = numVal.toStringAsFixed(2).split('.');
        final intPart = parts[0].replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
        return 'Rs. $intPart.${parts[1]}';
      }
    }
    return trimmed.toLowerCase().startsWith('rs') ? trimmed : 'Rs. $trimmed';
  }

  /// Extracts the integer item count from various possible item data fields.
  static int extractItemCount(Map data) {
    final rawQty = data['quantity'] ??
        data['itemQuantity'] ??
        data['qty'] ??
        data['count'] ??
        data['stock'];
    if (rawQty == null) return 0;
    int count = 0;
    if (rawQty is num) {
      count = rawQty.toInt();
    } else {
      final cleaned = rawQty.toString().replaceAll(RegExp(r'[^0-9]'), '');
      final parsed = int.tryParse(cleaned);
      if (parsed != null && parsed >= 0) {
        count = parsed;
      }
    }
    return count.clamp(0, 9999);
  }

  /// Extracts the barcode string, always preferring the item's LATEST
  /// `numeric_sku` (or latest entry in `sku_history`) for thicker, faster-scanning
  /// labels, and falling back to `sku` / `item_code`.
  static String extractBarcodeValue(Map data) {
    final latestSku = NumericSkuHelper.extractLatestSku(data);
    if (latestSku.isNotEmpty &&
        !latestSku.startsWith('-') &&
        RegExp(r'^[\x20-\x7E]+$').hasMatch(latestSku)) {
      return latestSku;
    }

    final sku = (data['sku'] ?? data['item_code'] ?? data['code'] ?? '').toString().trim();
    if (sku.isNotEmpty && !sku.startsWith('-') && RegExp(r'^[\x20-\x7E]+$').hasMatch(sku)) {
      return sku;
    }

    // NEVER fallback to raw Firebase push keys like -P6JfVA...
    // Auto-generate clean standard SKU instead:
    return SkuGeneratorHelper.generateSku(
      category: (data['category'] ?? '').toString(),
      brandOrModel: (data['model'] ?? '').toString(),
      specOrSubCategory: (data['sub_category'] ?? '').toString(),
      variantOrOption: (data['options'] ?? data['option_1'] ?? '').toString(),
      itemName: (data['item_name'] ?? data['name'] ?? '').toString(),
    );
  }

  /// Opens the Barcode Print Dialog / Sheet for the given item details.
  static Future<void> showBarcodePrintDialog({
    required BuildContext context,
    required Map data,
    String? itemKey,
  }) async {
    final String category = (data['category'] ?? '').toString().trim();
    final String resolvedKey =
        (itemKey ?? data['_key'] ?? '').toString().trim();

    // If this item doesn't have a numeric_sku yet, try allocating one safely now
    if ((data['numeric_sku'] ?? '').toString().trim().isEmpty &&
        resolvedKey.isNotEmpty) {
      final allocated = await NumericSkuHelper.ensureNumericSkuForItem(
        itemKey: resolvedKey,
        category: category,
        itemData: data,
      );
      if (allocated != null && allocated.isNotEmpty) {
        try {
          data['numeric_sku'] = allocated;
          data['sku_history'] = NumericSkuHelper.buildUpdatedSkuHistory(
            existingHistory: NumericSkuHelper.extractSkuHistory(data),
            previousSku: (data['sku'] ?? data['item_code'] ?? '').toString(),
            newNumericSku: allocated,
          );
        } catch (_) {}
      }
    }

    if (!context.mounted) return;

    final int initialCount = extractItemCount(data);
    final String barcodeValue = extractBarcodeValue(data);
    final String itemName = (data['item_name'] ?? data['name'] ?? 'Item').toString().trim();
    final String price = (data['price'] ??
            data['itemRetailPrice'] ??
            data['item_price'] ??
            data['retail_price'] ??
            '')
        .toString()
        .trim();
    final String model = (data['model'] ?? '').toString().trim();
    final String location = (data['location'] ?? '').toString().trim();

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _BarcodePrintBottomSheet(
        data: data,
        itemKey: itemKey,
        initialCount: initialCount,
        barcodeValue: barcodeValue,
        itemName: itemName,
        price: price,
        model: model,
        category: category,
        location: location,
      ),
    );
  }

  /// Accurate module count for Code 128 Auto (TSPL "128")
  static int getCode128Modules(String value) {
    if (value.isEmpty) return 37;
    if (RegExp(r'^\d+$').hasMatch(value)) {
      if (value.length >= 4) {
        final int pairs = value.length ~/ 2;
        final bool hasOddDigit = value.length.isOdd;
        // Start C (11) + pairs*11 + (Code B switch 11 + odd digit 11 if odd) + checksum (11) + stop (13)
        return 35 + (pairs * 11) + (hasOddDigit ? 22 : 0);
      }
    }
    int symbols = 0;
    int i = 0;
    while (i < value.length) {
      if (i + 1 < value.length &&
          value.codeUnitAt(i) >= 48 &&
          value.codeUnitAt(i) <= 57 &&
          value.codeUnitAt(i + 1) >= 48 &&
          value.codeUnitAt(i + 1) <= 57) {
        symbols++;
        i += 2;
      } else {
        symbols++;
        i++;
      }
    }
    return (symbols * 11) + 37;
  }

  /// Splits text cleanly into at most two balanced lines for compact barcode labels.
  static List<String> splitIntoTwoLines(String text, int maxPerLine) {
    final clean = text.trim();
    if (clean.isEmpty) return [];
    if (clean.length <= maxPerLine) return [clean];

    final words = clean.split(RegExp(r'\s+'));
    if (words.length == 1) {
      final mid = (clean.length / 2).ceil().clamp(1, maxPerLine);
      final line1 = clean.substring(0, mid);
      String line2 = clean.substring(mid);
      if (line2.length > maxPerLine) {
        line2 = '${line2.substring(0, (maxPerLine - 2).clamp(1, maxPerLine))}..';
      }
      return [line1, line2];
    }

    int bestSplit = 1;
    int bestDiff = 999999;

    for (int i = 1; i < words.length; i++) {
      final line1 = words.sublist(0, i).join(' ');
      final line2 = words.sublist(i).join(' ');

      if (line1.length > maxPerLine) break;

      int penalty = (line1.length - line2.length).abs();
      if (line2.length > maxPerLine) {
        penalty += (line2.length - maxPerLine) * 100;
      }

      if (penalty < bestDiff) {
        bestDiff = penalty;
        bestSplit = i;
      }
    }

    String line1 = words.sublist(0, bestSplit).join(' ');
    String line2 = words.sublist(bestSplit).join(' ');

    if (line1.length > maxPerLine) {
      line1 = line1.substring(0, maxPerLine);
    }
    if (line2.length > maxPerLine) {
      line2 = '${line2.substring(0, (maxPerLine - 2).clamp(1, maxPerLine))}..';
    }

    return [line1, line2];
  }

  /// Generates clean, properly scaled and centered TSPL sticker commands for thermal label printers.
  static String generateTsplCommand({
    required String barcodeValue,
    required String itemName,
    required String price,
    required int copies,
    required BarcodeLabelSize labelSize,
    bool includeStoreName = true,
    bool includePrice = true,
    bool includeItemName = true,
    int? horizontalOffsetDots,
    String? customStoreName,
  }) {
    final formattedPrice = formatPrice(price);
    final buffer = StringBuffer();
    final widthMm = labelSize.widthMm.toInt();
    final heightMm = labelSize.heightMm.toInt();
    // 203 DPI = 8 dots per mm
    final totalWidthDots = widthMm * 8;
    final totalHeightDots = heightMm * 8;
    final int offset = horizontalOffsetDots ?? savedHorizontalOffsetDots;
    final int centerX = (totalWidthDots ~/ 2) + offset;

    buffer.writeln('SIZE $widthMm mm, $heightMm mm');
    buffer.writeln('GAP 2 mm, 0 mm');
    buffer.writeln('REFERENCE 0, 0');
    buffer.writeln('DIRECTION 1');
    buffer.writeln('DENSITY 11'); // Ensures high contrast, solid black thermal print
    buffer.writeln('SPEED 3');
    buffer.writeln('CLS');

    final storeName = (customStoreName ?? storeHeader).trim();

    // Font 2 is 12x20 dots, pitch is ~13.5 dots/char. Font 1 is 8x12 dots, pitch is ~9.2 dots/char.
    // If item name is long (> 20 chars or doesn't fit on 1 line), reduce font size to Font 1 and wrap across 2 lines.
    final List<String> itemLines = [];
    final cleanItemName = itemName.replaceAll('"', "'").trim();
    final int maxCharsFont2 = ((totalWidthDots - 24) / 13.5).floor();
    final bool isLongName = cleanItemName.length > 20 || cleanItemName.length > maxCharsFont2;

    if (includeItemName && cleanItemName.isNotEmpty) {
      if (!isLongName && cleanItemName.length <= maxCharsFont2) {
        itemLines.add(cleanItemName);
      } else {
        final int maxCharsFont1 = ((totalWidthDots - 24) / 9.2).floor();
        itemLines.addAll(splitIntoTwoLines(cleanItemName, maxCharsFont1));
      }
    }

    // Barcode dimensions
    final int code128Modules = getCode128Modules(barcodeValue);
    final int maxBarcodePrintableWidth = totalWidthDots - 24;
    final int narrow = (code128Modules * 3 <= maxBarcodePrintableWidth)
        ? 3
        : (code128Modules * 2 <= maxBarcodePrintableWidth ? 2 : 1);
    final int wide = narrow;
    final int actualBarcodeWidth = code128Modules * narrow;
    final int barcodeX = (centerX - (actualBarcodeWidth ~/ 2)).clamp(6, totalWidthDots - actualBarcodeWidth - 6);

    int barcodeHeight;
    if (heightMm <= 25) {
      barcodeHeight = itemLines.length > 1 ? 30 : 36;
    } else if (heightMm <= 35) {
      barcodeHeight = itemLines.length > 1 ? 40 : 48;
    } else {
      barcodeHeight = 62;
    }

    final bool useReducedFont = isLongName || itemLines.length > 1;
    final String itemFont = useReducedFont ? "1" : "2";
    final double itemPitch = useReducedFont ? 9.2 : 13.5;
    final int itemLineH = useReducedFont ? 14 : 20;

    // Balanced vertical layout calculation to prevent empty space at bottom
    final int storeH = includeStoreName && storeName.isNotEmpty ? 20 : 0;
    final int itemH = itemLines.isNotEmpty ? (itemLines.length * (useReducedFont ? 16 : 22)) : 0;
    final int barcodeH = barcodeHeight;
    final int skuTextH = useReducedFont ? 18 : 20; // Explicit SKU printed below barcode
    final int priceH = (includePrice && formattedPrice.isNotEmpty) ? 26 : 0;

    final int contentHeight = storeH + itemH + barcodeH + skuTextH + priceH;
    final int availablePadding = (totalHeightDots - contentHeight).clamp(10, 200);

    int topMargin = (availablePadding * 0.15).round().clamp(6, 22);
    int interGap = ((availablePadding - topMargin - 16) / 4).round().clamp(4, 15);

    int currentY = topMargin;

    // 1. Store Header (Crisp Font 2, centered)
    if (includeStoreName && storeName.isNotEmpty) {
      final int storeWidth = (storeName.length * 14.0).round();
      final int storeX = (centerX - (storeWidth ~/ 2)).clamp(6, totalWidthDots - storeWidth - 6);
      buffer.writeln('TEXT $storeX,$currentY,"2",0,1,1,"$storeName"');
      currentY += storeH + interGap;
    }

    // 2. Item Name (Font 1 with reduced font size across 2 lines for long names, Font 2 for short names)
    for (int i = 0; i < itemLines.length; i++) {
      final line = itemLines[i];
      final int textWidth = (line.length * itemPitch).round();
      final int itemX = (centerX - (textWidth ~/ 2)).clamp(6, totalWidthDots - textWidth - 6);
      buffer.writeln('TEXT $itemX,$currentY,"$itemFont",0,1,1,"$line"');
      currentY += (i == itemLines.length - 1) ? (itemLineH + interGap) : (itemLineH + 2);
    }

    // 3. Barcode graphic (Readable = 0 so printer firmware doesn't suppress or misalign)
    final int barcodeY = currentY;
    buffer.writeln('BARCODE $barcodeX,$barcodeY,"128",$barcodeHeight,0,0,$narrow,$wide,"$barcodeValue"');
    currentY += barcodeHeight + 4;

    // 4. Barcode SKU / Code Text explicitly printed centered under barcode
    final String skuFont = barcodeValue.length > 24 ? "1" : "2";
    final double skuPitch = skuFont == "2" ? 13.5 : 10.0;
    final int skuWidth = (barcodeValue.length * skuPitch).round();
    final int skuX = (centerX - (skuWidth ~/ 2)).clamp(6, totalWidthDots - skuWidth - 6);
    buffer.writeln('TEXT $skuX,$currentY,"$skuFont",0,1,1,"$barcodeValue"');
    currentY += (skuFont == "2" ? 20 : 14) + interGap;

    // 5. Price (Bold Font 3, centered)
    if (includePrice && formattedPrice.isNotEmpty) {
      final int priceWidth = (formattedPrice.length * 18.0).round();
      final int priceX = (centerX - (priceWidth ~/ 2)).clamp(6, totalWidthDots - priceWidth - 6);
      buffer.writeln('TEXT $priceX,$currentY,"3",0,1,1,"$formattedPrice"');
    }

    buffer.writeln('PRINT $copies, 1');
    return buffer.toString();
  }

  /// Prints barcode labels directly over Bluetooth SPP connection.
  static Future<bool> printViaBluetooth({
    required BluetoothDevice device,
    required String barcodeValue,
    required String itemName,
    required String price,
    required int copies,
    required BarcodeLabelSize labelSize,
    bool isLabelPrinter = true, // TSPL for label stickers, ESC/POS for receipts
    bool includeStoreName = true,
    bool includePrice = true,
    bool includeItemName = true,
  }) async {
    final bluetooth = BlueThermalPrinter.instance;
    try {
      final isConnected = await bluetooth.isConnected ?? false;
      if (!isConnected) {
        await bluetooth.connect(device);
      }

      final formattedPrice = formatPrice(price);

      if (isLabelPrinter) {
        final tspl = generateTsplCommand(
          barcodeValue: barcodeValue,
          itemName: itemName,
          price: price,
          copies: copies,
          labelSize: labelSize,
          includeStoreName: includeStoreName,
          includePrice: includePrice,
          includeItemName: includeItemName,
        );
        await bluetooth.write(tspl);
      } else {
        // Standard ESC/POS commands (for receipt paper rolls)
        for (int i = 0; i < copies; i++) {
          if (includeStoreName) {
            await bluetooth.printCustom(storeHeader, 1, 1);
          }
          if (includeItemName && itemName.isNotEmpty) {
            final cleanName = itemName.trim();
            if (cleanName.length > 20) {
              final lines = splitIntoTwoLines(cleanName, 26);
              for (final line in lines) {
                await bluetooth.printCustom(line, 0, 1);
              }
            } else {
              await bluetooth.printCustom(cleanName, 1, 1);
            }
          }
          final codeData = '{B$barcodeValue';
          final codeBytes = utf8.encode(codeData);
          final List<int> barcodeCmd = [
            29, 104, 70,
            29, 119, 2,
            29, 72, 2,
            29, 107, 73,
            codeBytes.length,
            ...codeBytes,
          ];
          await bluetooth.writeBytes(Uint8List.fromList(barcodeCmd));
          if (includePrice && formattedPrice.isNotEmpty) {
            await bluetooth.printCustom(formattedPrice, 2, 1);
          }
          await bluetooth.printNewLine();
          await bluetooth.printNewLine();
        }
        await bluetooth.paperCut();
      }
      return true;
    } catch (e) {
      debugPrint("Bluetooth print error: $e");
      return false;
    }
  }

  static const MethodChannel _directUsbChannel = MethodChannel('io.digitable.qfix/usb_printer');

  /// Enumerates connected USB OTG devices using Android UsbManager directly.
  static Future<List<Map<String, dynamic>>> getDirectUsbDevices() async {
    if (!Platform.isAndroid) return [];
    try {
      final List<dynamic>? list = await _directUsbChannel.invokeMethod('getUsbDevices');
      if (list == null) return [];
      return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (e) {
      debugPrint("getDirectUsbDevices error: $e");
      return [];
    }
  }

  /// Sends TSPL sticker commands DIRECTLY to the USB OTG thermal printer.
  /// 100% inside the app — NO RawBT app, NO 3rd-party app, NO preview screen!
  static Future<bool> printViaDirectUsbTspl({
    required String barcodeValue,
    required String itemName,
    required String price,
    required int copies,
    required BarcodeLabelSize labelSize,
    int? vendorId,
    int? productId,
    bool includeStoreName = true,
    bool includePrice = true,
    bool includeItemName = true,
  }) async {
    final tspl = generateTsplCommand(
      barcodeValue: barcodeValue,
      itemName: itemName,
      price: price,
      copies: copies,
      labelSize: labelSize,
      includeStoreName: includeStoreName,
      includePrice: includePrice,
      includeItemName: includeItemName,
    );

    final bytes = Uint8List.fromList(utf8.encode(tspl));
    final dynamic result = await _directUsbChannel.invokeMethod('printTspl', {
      'bytes': bytes,
      'vendorId': vendorId,
      'productId': productId,
    });
    return result == true;
  }

  /// Sends TSPL sticker commands directly to RawBT (if user explicitly chooses RawBT).
  static Future<bool> printViaRawBtTspl({
    required String barcodeValue,
    required String itemName,
    required String price,
    required int copies,
    required BarcodeLabelSize labelSize,
    bool includeStoreName = true,
    bool includePrice = true,
    bool includeItemName = true,
  }) async {
    try {
      final tspl = generateTsplCommand(
        barcodeValue: barcodeValue,
        itemName: itemName,
        price: price,
        copies: copies,
        labelSize: labelSize,
        includeStoreName: includeStoreName,
        includePrice: includePrice,
        includeItemName: includeItemName,
      );

      final bytes = utf8.encode(tspl);
      final base64Data = base64Encode(bytes);
      final rawBtUri = Uri.parse('rawbt:base64,$base64Data');

      bool launched = false;
      try {
        if (await canLaunchUrl(rawBtUri)) {
          launched = await launchUrl(
            rawBtUri,
            mode: LaunchMode.externalNonBrowserApplication,
          );
        }
      } catch (e) {
        debugPrint("canLaunchUrl RawBT check error: $e");
      }

      if (!launched) {
        try {
          launched = await launchUrl(
            rawBtUri,
            mode: LaunchMode.externalApplication,
          );
        } catch (e) {
          debugPrint("launchUrl RawBT error: $e");
        }
      }

      if (!launched) {
        final playStoreUri = Uri.parse(
          'https://play.google.com/store/apps/details?id=ru.a402d.rawbtprinter',
        );
        await launchUrl(playStoreUri, mode: LaunchMode.externalApplication);
      }
      return launched;
    } catch (e) {
      debugPrint("RawBT TSPL print error: $e");
      return false;
    }
  }

  /// Prints barcode labels via Cable / USB (OTG) or Android System Print Spooler.
  static Future<bool> printViaCable({
    required String barcodeValue,
    required String itemName,
    required String price,
    required String model,
    required String location,
    required int copies,
    required BarcodeLabelSize labelSize,
    bool includeStoreName = true,
    bool includePrice = true,
    bool includeItemName = true,
    bool includeModel = false,
    Printer? targetPrinter,
    bool forceSystemSpooler = false,
  }) async {
    try {
      final pdfBytes = await generateBarcodePdf(
        barcodeValue: barcodeValue,
        itemName: itemName,
        price: price,
        model: model,
        location: location,
        copies: copies,
        labelSize: labelSize,
        includeStoreName: includeStoreName,
        includePrice: includePrice,
        includeItemName: includeItemName,
        includeModel: includeModel,
      );

      if (targetPrinter != null && !forceSystemSpooler) {
        try {
          final directOk = await Printing.directPrintPdf(
            printer: targetPrinter,
            onLayout: (PdfPageFormat format) async => pdfBytes,
            name: 'Barcode_$barcodeValue',
            format: labelSize.toPdfFormat(),
          );
          if (directOk) return true;
        } catch (directErr) {
          debugPrint("Direct USB print error, falling back to layoutPdf: $directErr");
        }
      }

      // Android System Print Spooler: Opens native Android print dialog,
      // allowing printing to any connected USB OTG printer, print service, or network printer.
      return await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdfBytes,
        name: 'Barcode_$barcodeValue',
        format: labelSize.toPdfFormat(),
      );
    } catch (e) {
      debugPrint("Cable direct print error: $e");
      return false;
    }
  }

  /// Generates a PDF Document containing [copies] barcode labels.
  static Future<Uint8List> generateBarcodePdf({
    required String barcodeValue,
    required String itemName,
    required String price,
    required String model,
    required String location,
    required int copies,
    required BarcodeLabelSize labelSize,
    bool includeStoreName = true,
    bool includePrice = true,
    bool includeItemName = true,
    bool includeModel = false,
  }) async {
    final doc = pw.Document();
    final pw.Barcode barcode = pw.Barcode.code128();

    final formattedPrice = formatPrice(price);

    if (labelSize == BarcodeLabelSize.sheetA4) {
      // Multi-label grid on A4 sheet
      const int perPage = 24;
      final int totalPages = (copies / perPage).ceil().clamp(1, 4);

      int remainingCopies = copies;
      for (int p = 0; p < totalPages; p++) {
        final int thisPageCount = remainingCopies > perPage ? perPage : remainingCopies;
        remainingCopies -= thisPageCount;

        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(10 * PdfPageFormat.mm),
            build: (pw.Context context) {
              return pw.GridView(
                crossAxisCount: 3,
                childAspectRatio: 1.8,
                children: List.generate(thisPageCount, (index) {
                  return pw.Container(
                    margin: const pw.EdgeInsets.all(4),
                    padding: const pw.EdgeInsets.all(4),
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Column(
                      mainAxisAlignment: pw.MainAxisAlignment.center,
                      crossAxisAlignment: pw.CrossAxisAlignment.center,
                      children: [
                        if (includeStoreName)
                          pw.Text(
                            storeHeader,
                            style: pw.TextStyle(
                              fontSize: 6,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.blue900,
                            ),
                          ),
                        if (includeItemName && itemName.isNotEmpty)
                          pw.Text(
                            itemName,
                            maxLines: itemName.trim().length > 20 ? 2 : 1,
                            textAlign: pw.TextAlign.center,
                            overflow: pw.TextOverflow.clip,
                            style: pw.TextStyle(
                              fontSize: itemName.trim().length > 20 ? 5.5 : 7,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        pw.SizedBox(height: 2),
                        pw.Expanded(
                          child: pw.BarcodeWidget(
                            barcode: barcode,
                            data: barcodeValue,
                            drawText: true,
                            textStyle: const pw.TextStyle(fontSize: 6),
                          ),
                        ),
                        if (formattedPrice.isNotEmpty)
                          pw.Text(
                            formattedPrice,
                            style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold),
                          ),
                      ],
                    ),
                  );
                }),
              );
            },
          ),
        );
      }
    } else {
      // Thermal label rolls: generate copies pages for continuous roll printing
      final pageFormat = labelSize.toPdfFormat();
      final bool isLongName = itemName.trim().length > 20;
      final double baseTitleSize = labelSize == BarcodeLabelSize.label40x25
          ? 6.5
          : (labelSize == BarcodeLabelSize.label70x40 ? 9.0 : 8.0);
      final double fontSizeTitle = isLongName ? (baseTitleSize * 0.75) : baseTitleSize;
      final double fontSizePrice = labelSize == BarcodeLabelSize.label40x25 ? 6 : 8;
      final double fontSizeBarcodeText = labelSize == BarcodeLabelSize.label40x25 ? 5 : 7;

      final int labelCount = copies.clamp(1, 200);
      for (int i = 0; i < labelCount; i++) {
        doc.addPage(
          pw.Page(
            pageFormat: pageFormat,
            margin: const pw.EdgeInsets.symmetric(
              horizontal: 1.5 * PdfPageFormat.mm,
              vertical: 1.0 * PdfPageFormat.mm,
            ),
            build: (pw.Context context) {
              return pw.Container(
                alignment: pw.Alignment.center,
                padding: const pw.EdgeInsets.all(2),
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    if (includeStoreName)
                      pw.Text(
                        storeHeader,
                        style: pw.TextStyle(
                          fontSize: fontSizeTitle - 1,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.grey800,
                        ),
                      ),
                    if (includeItemName && itemName.isNotEmpty)
                      pw.Text(
                        itemName,
                        maxLines: isLongName ? 2 : 1,
                        textAlign: pw.TextAlign.center,
                        overflow: pw.TextOverflow.clip,
                        style: pw.TextStyle(
                          fontSize: fontSizeTitle,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    pw.SizedBox(height: 2),
                    pw.Expanded(
                      child: pw.BarcodeWidget(
                        barcode: barcode,
                        data: barcodeValue,
                        drawText: true,
                        textStyle: pw.TextStyle(fontSize: fontSizeBarcodeText),
                      ),
                    ),
                    if (includeModel && model.isNotEmpty)
                      pw.Text(
                        "Model: $model",
                        style: const pw.TextStyle(fontSize: 6),
                      ),
                    if (formattedPrice.isNotEmpty) ...[
                      pw.SizedBox(height: 1),
                      pw.Text(
                        formattedPrice,
                        style: pw.TextStyle(
                          fontSize: fontSizePrice,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        );
      }
    }

    return doc.save();
  }

  /// Shares or previews the generated Barcode PDF.
  static Future<void> shareOrPreviewPdf({
    required String barcodeValue,
    required String itemName,
    required String price,
    required String model,
    required String location,
    required int copies,
    required BarcodeLabelSize labelSize,
    bool includeStoreName = true,
    bool includePrice = true,
    bool includeItemName = true,
    bool includeModel = false,
  }) async {
    try {
      final pdfBytes = await generateBarcodePdf(
        barcodeValue: barcodeValue,
        itemName: itemName,
        price: price,
        model: model,
        location: location,
        copies: copies,
        labelSize: labelSize,
        includeStoreName: includeStoreName,
        includePrice: includePrice,
        includeItemName: includeItemName,
        includeModel: includeModel,
      );
      final cleanBarcode = barcodeValue.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
      await Printing.sharePdf(
        bytes: pdfBytes,
        filename: 'Barcode_$cleanBarcode.pdf',
      );
    } catch (e) {
      debugPrint("Share/Preview PDF error: $e");
    }
  }

  /// Sends raw TSPL barcode print command over TCP/IP socket to a network label printer (port 9100).
  static Future<bool> printViaNetworkTspl({
    required String printerIp,
    int printerPort = 9100,
    required String barcodeValue,
    required String itemName,
    required String price,
    required int copies,
    required BarcodeLabelSize labelSize,
  }) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        printerIp.trim(),
        printerPort,
        timeout: const Duration(seconds: 5),
      );

      final tspl = generateTsplCommand(
        barcodeValue: barcodeValue,
        itemName: itemName,
        price: price,
        copies: copies,
        labelSize: labelSize,
      );

      socket.write(tspl);
      await socket.flush();
      await socket.close();
      return true;
    } catch (e) {
      debugPrint("Network TSPL print failed: $e");
      socket?.destroy();
      return false;
    }
  }
}

/// Humanized, clean Barcode Print Sheet.
/// Supports both Bluetooth (Thermal label / receipt) and Cable (USB / OTG / System print spooler).
class _BarcodePrintBottomSheet extends StatefulWidget {
  final Map data;
  final String? itemKey;
  final int initialCount;
  final String barcodeValue;
  final String itemName;
  final String price;
  final String model;
  final String category;
  final String location;

  const _BarcodePrintBottomSheet({
    required this.data,
    this.itemKey,
    required this.initialCount,
    required this.barcodeValue,
    required this.itemName,
    required this.price,
    required this.model,
    required this.category,
    required this.location,
  });

  @override
  State<_BarcodePrintBottomSheet> createState() => _BarcodePrintBottomSheetState();
}

class _BarcodePrintBottomSheetState extends State<_BarcodePrintBottomSheet> {
  late int _copies;
  late final TextEditingController _copiesController;
  late final FocusNode _copiesFocusNode;
  PrintConnectionMode _connectionMode = BarcodePrinterHelper.savedConnectionMode;
  BarcodeLabelSize _selectedLabelSize = BarcodePrinterHelper.savedLabelSize;

  // Bluetooth state
  final BlueThermalPrinter _bluetooth = BlueThermalPrinter.instance;
  List<BluetoothDevice> _bluetoothDevices = [];
  BluetoothDevice? _selectedBluetoothDevice;
  bool _isLoadingBluetooth = false;
  bool _isStickerLabel = BarcodePrinterHelper.savedIsStickerLabel;

  // Cable / USB system printer state
  Printer? _selectedCablePrinter;
  bool _isLoadingCablePrinters = false;
  bool _isCheckingUsb = false;

  // Native Direct USB OTG state (No RawBT needed!)
  List<Map<String, dynamic>> _directUsbDevices = [];
  Map<String, dynamic>? _selectedDirectUsbDevice;

  bool _isPrinting = false;
  String? _inlineErrorMessage;

  int get _enteredCopies => int.tryParse(_copiesController.text.trim()) ?? 0;

  bool get _canPrint => _copies > 0 && _enteredCopies > 0;

  @override
  void initState() {
    super.initState();
    _copies = widget.initialCount > 0 ? widget.initialCount : 0;
    _copiesController = TextEditingController(text: '$_copies');
    _copiesFocusNode = FocusNode()
      ..addListener(() {
        if (!_copiesFocusNode.hasFocus) {
          final parsed = int.tryParse(_copiesController.text.trim()) ?? 0;
          final normalized = parsed >= 0 ? parsed : 0;
          if (_copies != normalized || _copiesController.text != '$normalized') {
            setState(() {
              _copies = normalized;
              _copiesController.text = '$normalized';
              _copiesController.selection = TextSelection.collapsed(
                offset: _copiesController.text.length,
              );
            });
          }
        }
      });
    _initBluetooth();
    _initCablePrinters();
    _initDirectUsbDevices();
  }

  @override
  void dispose() {
    _copiesFocusNode.dispose();
    _copiesController.dispose();
    super.dispose();
  }

  void _updateCopiesFromStepper(int nextVal) {
    final normalized = nextVal < 0 ? 0 : nextVal;
    setState(() {
      _copies = normalized;
      _copiesController.text = '$normalized';
      _copiesController.selection = TextSelection.collapsed(
        offset: _copiesController.text.length,
      );
    });
  }

  Future<void> _initBluetooth() async {
    if (!Platform.isAndroid) return;
    setState(() {
      _isLoadingBluetooth = true;
      _inlineErrorMessage = null;
    });
    try {
      final isOn = await _bluetooth.isOn ?? false;
      if (!isOn) {
        if (mounted) {
          setState(() {
            _bluetoothDevices = [];
            _selectedBluetoothDevice = null;
            _isLoadingBluetooth = false;
            _inlineErrorMessage = "⚠️ Bluetooth is turned OFF on your mobile.\nPlease turn on Bluetooth in Android Settings, pair your printer, and tap Scan.";
          });
          Fluttertoast.showToast(
            msg: "⚠️ Bluetooth is turned OFF. Please turn on Bluetooth.",
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.red.shade900,
            textColor: Colors.white,
          );
        }
        return;
      }

      final devices = await _bluetooth.getBondedDevices();
      BluetoothDevice? matchedDevice;

      bool isAudioDevice(String? name) {
        if (name == null) return false;
        final lower = name.toLowerCase();
        const nonPrinter = [
          'airpod', 'buds', 'earbud', 'headset', 'headphone',
          'earphone', 'watch', 'band', 'speaker', 'sound', 'tv', 'car'
        ];
        return nonPrinter.any((kw) => lower.contains(kw));
      }

      // 1. Check if user already had a saved printer address
      if (BarcodePrinterHelper.savedBluetoothDeviceAddress != null) {
        matchedDevice = devices.firstWhere(
          (d) => d.address == BarcodePrinterHelper.savedBluetoothDeviceAddress,
          orElse: () => BluetoothDevice('None', ''),
        );
        if (matchedDevice.address == null || matchedDevice.address!.isEmpty) {
          matchedDevice = null;
        }
      }

      // 2. If no saved printer, sort & pick the best printer candidate (avoiding AirPods, headphones, etc.)
      if (matchedDevice == null && devices.isNotEmpty) {
        const printerKeywords = [
          'print', 'pos', 'receipt', 'thermal', 'label', 'barcode',
          'mpt', 'rpp', 'tsc', 'xprinter', 'goojprt', 'zywell', 'netum', 'xp-'
        ];

        final printerCandidates = devices.where((d) {
          final n = (d.name ?? '').toLowerCase();
          final isPrinter = printerKeywords.any((kw) => n.contains(kw));
          return isPrinter && !isAudioDevice(d.name);
        }).toList();

        if (printerCandidates.isNotEmpty) {
          matchedDevice = printerCandidates.first;
        } else {
          // If no specific printer keyword matched, pick the first non-audio device
          final nonAudio = devices.where((d) => !isAudioDevice(d.name)).toList();
          matchedDevice = nonAudio.isNotEmpty ? nonAudio.first : devices.first;
        }
      }

      if (mounted) {
        setState(() {
          _bluetoothDevices = devices;
          _selectedBluetoothDevice = (matchedDevice?.address?.isNotEmpty ?? false) ? matchedDevice : null;
          _isLoadingBluetooth = false;
          if (_bluetoothDevices.isEmpty) {
            _inlineErrorMessage = "⚠️ No Paired Bluetooth Printer Found!\n• Turn on your barcode printer.\n• Open phone Settings > Bluetooth & pair with the printer.\n• Then return and tap Scan.";
          }
        });
      }
    } catch (e) {
      debugPrint("Bluetooth printer init error: $e");
      if (mounted) {
        setState(() {
          _isLoadingBluetooth = false;
          _inlineErrorMessage = "⚠️ Could not scan Bluetooth devices. Please verify Bluetooth is enabled in Android Settings.";
        });
      }
    }
  }

  Future<void> _initCablePrinters() async {
    setState(() => _isLoadingCablePrinters = true);
    try {
      final printers = await Printing.listPrinters();
      Printer? matched;
      if (BarcodePrinterHelper.savedCablePrinter != null) {
        matched = printers.firstWhere(
          (p) => p.url == BarcodePrinterHelper.savedCablePrinter!.url,
          orElse: () => printers.isNotEmpty ? printers.first : null as dynamic,
        );
      } else if (printers.isNotEmpty) {
        matched = printers.first;
      }

      if (mounted) {
        setState(() {
          _selectedCablePrinter = matched;
          _isLoadingCablePrinters = false;
        });
      }
    } catch (e) {
      debugPrint("Cable printers init: $e");
      if (mounted) {
        setState(() {
          _selectedCablePrinter = null;
          _isLoadingCablePrinters = false;
        });
      }
    }
  }

  Future<void> _initDirectUsbDevices() async {
    try {
      final list = await BarcodePrinterHelper.getDirectUsbDevices();
      if (mounted) {
        setState(() {
          _directUsbDevices = list;
          if (list.isNotEmpty) {
            _selectedDirectUsbDevice = list.first;
          } else {
            _selectedDirectUsbDevice = null;
          }
        });
      }
    } catch (e) {
      debugPrint("Direct USB device query error: $e");
    }
  }

  Future<void> _checkUsbConnection() async {
    setState(() {
      _isCheckingUsb = true;
      _inlineErrorMessage = null;
    });

    await Future.delayed(const Duration(milliseconds: 500));
    await _initCablePrinters();
    await _initDirectUsbDevices();

    if (mounted) {
      setState(() {
        _isCheckingUsb = false;
        if (_directUsbDevices.isEmpty && _selectedCablePrinter == null) {
          _inlineErrorMessage =
              "ℹ️ No USB Printer detected on OTG cable.\n\n"
              "• Ensure your phone has 'OTG Connection' enabled in Android Settings.\n"
              "• Make sure the printer power is ON.\n"
              "• Verify your USB OTG adapter is firmly plugged into the phone.";
        } else {
          _inlineErrorMessage = null;
        }
      });

      if (_directUsbDevices.isNotEmpty) {
        Fluttertoast.showToast(
          msg: "USB Printer detected: ${_selectedDirectUsbDevice?['name'] ?? 'Ready'}",
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.green.shade800,
          textColor: Colors.white,
        );
      } else if (_selectedCablePrinter != null) {
        Fluttertoast.showToast(
          msg: "Printer ready: ${_selectedCablePrinter!.name}",
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.green.shade800,
          textColor: Colors.white,
        );
      }
    }
  }

  void _persistPrinter() {
    BarcodePrinterHelper.savedConnectionMode = _connectionMode;
    BarcodePrinterHelper.savedLabelSize = _selectedLabelSize;
    BarcodePrinterHelper.savedIsStickerLabel = _isStickerLabel;
    if (_selectedBluetoothDevice != null) {
      BarcodePrinterHelper.savedBluetoothDeviceAddress = _selectedBluetoothDevice!.address;
    }
    if (_selectedCablePrinter != null) {
      BarcodePrinterHelper.savedCablePrinter = _selectedCablePrinter;
    }
  }

  String _friendlyBluetoothErrorMessage(dynamic error, String? deviceName) {
    debugPrint("Bluetooth print internal error: $error");
    final name = (deviceName != null && deviceName.trim().isNotEmpty) ? deviceName : "selected device";
    final lowerName = name.toLowerCase();
    final isAudioDevice = lowerName.contains('airpod') ||
        lowerName.contains('buds') ||
        lowerName.contains('headset') ||
        lowerName.contains('headphone') ||
        lowerName.contains('earphone') ||
        lowerName.contains('watch') ||
        lowerName.contains('speaker');

    if (isAudioDevice) {
      return "⚠️ \"$name\" is not a barcode printer!\n\n"
          "• This device is Bluetooth headphones / earbuds.\n"
          "• Please tap 'Switch' above to select your thermal barcode printer.\n"
          "• Ensure your barcode printer power is turned ON.";
    }

    final errStr = error.toString().toLowerCase();
    if (errStr.contains('socket') ||
        errStr.contains('connect') ||
        errStr.contains('timeout') ||
        errStr.contains('read ret: -1') ||
        errStr.contains('broken pipe')) {
      return "⚠️ Could not connect to \"$name\".\n\n"
          "• Make sure the printer power switch is ON.\n"
          "• Verify the printer has barcode stickers or receipt paper loaded.\n"
          "• If \"$name\" is not your printer, tap 'Switch' above to choose the right printer.";
    }

    return "⚠️ Print failed for \"$name\".\n\nPlease ensure your printer is turned ON, within Bluetooth range, and has paper loaded.";
  }

  Future<void> _handleBluetoothPrint() async {
    if (_isPrinting || !_canPrint) return;

    if (_selectedBluetoothDevice == null) {
      setState(() {
        _inlineErrorMessage =
            "⚠️ No Bluetooth Printer Selected!\n\n"
            "• Turn ON your printer.\n"
            "• Pair printer in phone Settings > Bluetooth.\n"
            "• Tap 'Scan for Bluetooth Printer'.";
      });
      Fluttertoast.showToast(
        msg: "⚠️ No Bluetooth printer selected. Please pair in phone settings.",
        toastLength: Toast.LENGTH_LONG,
        gravity: ToastGravity.BOTTOM,
        backgroundColor: Colors.red.shade900,
        textColor: Colors.white,
      );
      return;
    }

    setState(() {
      _isPrinting = true;
      _inlineErrorMessage = null;
    });
    _persistPrinter();

    try {
      final isConnected = await _bluetooth.isConnected ?? false;
      if (!isConnected) {
        await _bluetooth.connect(_selectedBluetoothDevice!);
      }

      final success = await BarcodePrinterHelper.printViaBluetooth(
        device: _selectedBluetoothDevice!,
        barcodeValue: widget.barcodeValue,
        itemName: widget.itemName,
        price: widget.price,
        copies: _copies,
        labelSize: _selectedLabelSize,
        isLabelPrinter: _isStickerLabel,
        includeStoreName: true,
        includePrice: true,
        includeItemName: true,
      );

      if (mounted) {
        setState(() => _isPrinting = false);
        if (success) {
          Navigator.pop(context);
          Fluttertoast.showToast(
            msg: "Printed $_copies labels to ${_selectedBluetoothDevice!.name}!",
            toastLength: Toast.LENGTH_SHORT,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.green.shade800,
            textColor: Colors.white,
          );
        } else {
          setState(() {
            _inlineErrorMessage =
                "⚠️ Could not print to ${_selectedBluetoothDevice!.name}.\n\nPlease ensure the printer is turned ON, has sticker paper loaded, and is within range.";
          });
          Fluttertoast.showToast(
            msg: "Print failed. Check printer power & paper.",
            toastLength: Toast.LENGTH_LONG,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.red.shade800,
            textColor: Colors.white,
          );
        }
      }
    } catch (e) {
      debugPrint("Bluetooth print catch: $e");
      if (mounted) {
        final friendlyMsg = _friendlyBluetoothErrorMessage(e, _selectedBluetoothDevice?.name);
        setState(() {
          _isPrinting = false;
          _inlineErrorMessage = friendlyMsg;
        });
        Fluttertoast.showToast(
          msg: "⚠️ Connection failed for ${_selectedBluetoothDevice?.name ?? 'printer'}. Check device.",
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red.shade900,
          textColor: Colors.white,
        );
      }
    }
  }

  String _friendlyUsbErrorMessage(dynamic error) {
    final errStr = error.toString().toLowerCase();
    if (errStr.contains('missingplugin') || errStr.contains('no implementation found')) {
      return "⚠️ USB Driver Requires App Restart\n\n"
          "• Please close and restart the app completely.\n"
          "• Ensure your printer power is ON and cable is connected.";
    }
    if (errStr.contains('no_device') || errStr.contains('no usb printer')) {
      return "⚠️ USB Printer Not Found\n\n"
          "• Ensure the printer power switch is ON.\n"
          "• Ensure OTG is enabled in Android Settings.\n"
          "• Reconnect the USB cable firmly to your phone.";
    }
    if (errStr.contains('permission_denied') || errStr.contains('denied') || errStr.contains('permission')) {
      return "⚠️ USB Permission Needed\n\n"
          "• Please tap Print again and select 'Allow' when the prompt appears.";
    }
    if (errStr.contains('open_failed') || errStr.contains('claim_failed')) {
      return "⚠️ Could Not Connect to Printer\n\n"
          "• Unplug and re-plug the USB OTG cable.\n"
          "• Turn printer power OFF and back ON, then try again.";
    }
    return "⚠️ Unable to print to USB printer\n\n"
        "• Ensure printer power is ON and has label stickers loaded.\n"
        "• Check that OTG connection is active in phone Settings.\n"
        "• Reconnect the cable firmly and try again.";
  }

  Future<void> _handleDirectUsbTsplPrint() async {
    if (_isPrinting || !_canPrint) return;

    setState(() {
      _isPrinting = true;
      _inlineErrorMessage = null;
    });
    _persistPrinter();

    try {
      final int? vid = _selectedDirectUsbDevice?['vendorId'] as int?;
      final int? pid = _selectedDirectUsbDevice?['productId'] as int?;

      final success = await BarcodePrinterHelper.printViaDirectUsbTspl(
        barcodeValue: widget.barcodeValue,
        itemName: widget.itemName,
        price: widget.price,
        copies: _copies,
        labelSize: _selectedLabelSize,
        vendorId: vid,
        productId: pid,
        includeStoreName: true,
        includePrice: true,
        includeItemName: true,
      );

      if (mounted) {
        setState(() => _isPrinting = false);
        if (success) {
          Navigator.pop(context);
          Fluttertoast.showToast(
            msg: "Printed $_copies TSPL sticker${_copies > 1 ? 's' : ''} directly via Cable!",
            toastLength: Toast.LENGTH_SHORT,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.green.shade800,
            textColor: Colors.white,
          );
        }
      }
    } catch (e) {
      debugPrint("Direct USB print error: $e");
      if (mounted) {
        final friendlyMsg = _friendlyUsbErrorMessage(e);
        setState(() {
          _isPrinting = false;
          _inlineErrorMessage = friendlyMsg;
        });
        Fluttertoast.showToast(
          msg: "Unable to print. Check USB connection.",
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red.shade800,
          textColor: Colors.white,
        );
      }
    }
  }

  Future<void> _handleCablePrint({bool forceSpooler = false}) async {
    if (_isPrinting || !_canPrint) return;

    setState(() {
      _isPrinting = true;
      _inlineErrorMessage = null;
    });
    _persistPrinter();

    try {
      final success = await BarcodePrinterHelper.printViaCable(
        barcodeValue: widget.barcodeValue,
        itemName: widget.itemName,
        price: widget.price,
        model: widget.model,
        location: widget.location,
        copies: _copies,
        labelSize: _selectedLabelSize,
        includeStoreName: true,
        includePrice: true,
        includeItemName: true,
        targetPrinter: forceSpooler ? null : _selectedCablePrinter,
        forceSystemSpooler: forceSpooler || _selectedCablePrinter == null,
      );

      if (mounted) {
        setState(() => _isPrinting = false);
        if (success) {
          Fluttertoast.showToast(
            msg: "Print job sent successfully!",
            toastLength: Toast.LENGTH_SHORT,
            gravity: ToastGravity.BOTTOM,
            backgroundColor: Colors.green.shade800,
            textColor: Colors.white,
          );
        }
      }
    } catch (e) {
      debugPrint("Cable print catch: $e");
      if (mounted) {
        setState(() {
          _isPrinting = false;
          _inlineErrorMessage =
              "⚠️ Could not print via cable.\n\n"
              "• Ensure OTG is turned ON in phone Settings.\n"
              "• Ensure printer is powered ON and cable is connected firmly.";
        });
        Fluttertoast.showToast(
          msg: "Cable print failed. Verify USB connection.",
          toastLength: Toast.LENGTH_LONG,
          gravity: ToastGravity.BOTTOM,
          backgroundColor: Colors.red.shade800,
          textColor: Colors.white,
        );
      }
    }
  }

  Future<void> _handleSharePdf() async {
    if (!_canPrint) return;
    await BarcodePrinterHelper.shareOrPreviewPdf(
      barcodeValue: widget.barcodeValue,
      itemName: widget.itemName,
      price: widget.price,
      model: widget.model,
      location: widget.location,
      copies: _copies,
      labelSize: _selectedLabelSize,
      includeStoreName: true,
      includePrice: true,
      includeItemName: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final formattedPrice = BarcodePrinterHelper.formatPrice(widget.price);

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 12,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.qr_code_scanner_rounded, color: Colors.blue.shade800, size: 22),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    "Print Barcode Label",
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.grey),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Realistic Label Sticker Preview
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade300, width: 1.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.04),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    BarcodePrinterHelper.storeHeader,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                      color: Colors.black54,
                    ),
                  ),
                  if (widget.itemName.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Builder(
                      builder: (context) {
                        final isLong = widget.itemName.trim().length > 20;
                        return Text(
                          widget.itemName,
                          maxLines: isLong ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: isLong ? 11.5 : 14,
                            fontWeight: FontWeight.bold,
                            color: Colors.black87,
                            height: 1.15,
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(height: 8),
                  // Crisp Barcode Graphic
                  SizedBox(
                    height: 48,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _BarcodePainter(
                        data: widget.barcodeValue,
                        barcode: bc.Barcode.code128(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    widget.barcodeValue,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.2,
                      color: Colors.black87,
                    ),
                  ),
                  if (formattedPrice.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      formattedPrice,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: Colors.green.shade800,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Connection Mode Switcher (Bluetooth vs Cable USB)
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        setState(() {
                          _connectionMode = PrintConnectionMode.bluetooth;
                          _inlineErrorMessage = null;
                        });
                        _persistPrinter();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        decoration: BoxDecoration(
                          color: _connectionMode == PrintConnectionMode.bluetooth
                              ? Colors.blue.shade700
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: _connectionMode == PrintConnectionMode.bluetooth
                              ? [
                                  BoxShadow(
                                    color: Colors.blue.shade300.withOpacity(0.4),
                                    blurRadius: 4,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.bluetooth,
                              size: 18,
                              color: _connectionMode == PrintConnectionMode.bluetooth
                                  ? Colors.white
                                  : Colors.grey.shade700,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              "Bluetooth",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: _connectionMode == PrintConnectionMode.bluetooth
                                    ? Colors.white
                                    : Colors.grey.shade700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        setState(() {
                          _connectionMode = PrintConnectionMode.cable;
                          _inlineErrorMessage = null;
                        });
                        _persistPrinter();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        decoration: BoxDecoration(
                          color: _connectionMode == PrintConnectionMode.cable
                              ? Colors.indigo.shade700
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: _connectionMode == PrintConnectionMode.cable
                              ? [
                                  BoxShadow(
                                    color: Colors.indigo.shade300.withOpacity(0.4),
                                    blurRadius: 4,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.cable,
                              size: 18,
                              color: _connectionMode == PrintConnectionMode.cable
                                  ? Colors.white
                                  : Colors.grey.shade700,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              "Cable (USB / OTG)",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: _connectionMode == PrintConnectionMode.cable
                                    ? Colors.white
                                    : Colors.grey.shade700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Label Count Stepper
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "Labels to Print",
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.black87),
                    ),
                    Text(
                      "Stock quantity: ${widget.initialCount}",
                      style: TextStyle(
                        fontSize: 12,
                        color: widget.initialCount <= 0
                            ? Colors.red.shade700
                            : Colors.grey.shade600,
                        fontWeight: widget.initialCount <= 0
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
                Container(
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: !_canPrint
                          ? Colors.red.shade300
                          : Colors.grey.shade300,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.remove, size: 18),
                        onPressed: _copies > 0
                            ? () => _updateCopiesFromStepper(_copies - 1)
                            : null,
                      ),
                      SizedBox(
                        width: 58,
                        child: TextField(
                          controller: _copiesController,
                          focusNode: _copiesFocusNode,
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(4),
                          ],
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: !_canPrint
                                ? Colors.red.shade700
                                : Colors.black87,
                          ),
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 8,
                            ),
                            border: InputBorder.none,
                          ),
                          onTap: () {
                            _copiesController.selection = TextSelection(
                              baseOffset: 0,
                              extentOffset: _copiesController.text.length,
                            );
                          },
                          onChanged: (val) {
                            final parsed = int.tryParse(val.trim()) ?? 0;
                            setState(() => _copies = parsed);
                          },
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.add, size: 18),
                        onPressed: () => _updateCopiesFromStepper(_copies + 1),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (!_canPrint) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(Icons.info_outline, size: 14, color: Colors.red.shade700),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      "Enter a label quantity greater than 0 to print.",
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.red.shade700,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 14),

            // Label Size Selector Dropdown
            Row(
              children: [
                Text(
                  "Label Size:",
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade700,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<BarcodeLabelSize>(
                        value: _selectedLabelSize,
                        isExpanded: true,
                        icon: const Icon(Icons.arrow_drop_down, color: Colors.black87),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                        ),
                        items: BarcodeLabelSize.values.map((size) {
                          return DropdownMenuItem<BarcodeLabelSize>(
                            value: size,
                            child: Text(
                              size.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (newSize) {
                          if (newSize != null) {
                            setState(() => _selectedLabelSize = newSize);
                            _persistPrinter();
                          }
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Dynamic section based on Bluetooth vs Cable
            if (_connectionMode == PrintConnectionMode.bluetooth) ...[
              // Paper Type: Aligned to Left Side in Column View
              Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Paper Type:",
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey.shade800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: () {
                        setState(() {
                          _isStickerLabel = true;
                          _inlineErrorMessage = null;
                        });
                        _persistPrinter();
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Radio<bool>(
                              value: true,
                              groupValue: _isStickerLabel,
                              activeColor: Colors.blue.shade800,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() {
                                    _isStickerLabel = val;
                                    _inlineErrorMessage = null;
                                  });
                                  _persistPrinter();
                                }
                              },
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              "Sticker (TSPL)",
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              "(For Barcode Stickers with gaps)",
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                            ),
                          ],
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () {
                        setState(() {
                          _isStickerLabel = false;
                          _inlineErrorMessage = null;
                        });
                        _persistPrinter();
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Radio<bool>(
                              value: false,
                              groupValue: _isStickerLabel,
                              activeColor: Colors.blue.shade800,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() {
                                    _isStickerLabel = val;
                                    _inlineErrorMessage = null;
                                  });
                                  _persistPrinter();
                                }
                              },
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              "Receipt (ESC/POS)",
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              "(For Continuous Paper)",
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_isStickerLabel) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.tune_rounded, size: 18, color: Colors.blueGrey),
                      const SizedBox(width: 8),
                      const Text(
                        "Center Nudge:",
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.arrow_left, size: 24),
                        visualDensity: VisualDensity.compact,
                        tooltip: "Shift Left (1mm)",
                        onPressed: () {
                          setState(() {
                            BarcodePrinterHelper.savedHorizontalOffsetDots -= 8;
                          });
                        },
                      ),
                      Text(
                        BarcodePrinterHelper.savedHorizontalOffsetDots == 0
                            ? "Auto Center (0)"
                            : "${BarcodePrinterHelper.savedHorizontalOffsetDots > 0 ? '+' : ''}${(BarcodePrinterHelper.savedHorizontalOffsetDots / 8).toStringAsFixed(1)} mm",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: BarcodePrinterHelper.savedHorizontalOffsetDots == 0
                              ? Colors.green.shade700
                              : Colors.blue.shade800,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.arrow_right, size: 24),
                        visualDensity: VisualDensity.compact,
                        tooltip: "Shift Right (1mm)",
                        onPressed: () {
                          setState(() {
                            BarcodePrinterHelper.savedHorizontalOffsetDots += 8;
                          });
                        },
                      ),
                      if (BarcodePrinterHelper.savedHorizontalOffsetDots != 0)
                        GestureDetector(
                          onTap: () {
                            setState(() {
                              BarcodePrinterHelper.savedHorizontalOffsetDots = 0;
                            });
                          },
                          child: Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Icon(Icons.refresh, size: 16, color: Colors.grey.shade600),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),

              // Bluetooth Printer Card
              if (_bluetoothDevices.isEmpty)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.bluetooth_searching, color: Colors.amber.shade900, size: 24),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "No Bluetooth Printer Connected",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.amber.shade900,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              "Turn on Bluetooth & pair printer in phone settings.",
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: _isLoadingBluetooth
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(Icons.refresh, color: Colors.amber.shade900, size: 22),
                        tooltip: "Scan Bluetooth",
                        onPressed: _initBluetooth,
                      ),
                    ],
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50.withOpacity(0.6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.blue.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.bluetooth_connected,
                        color: Colors.blue.shade800,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _selectedBluetoothDevice?.name ?? "Bluetooth Thermal Printer",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.black87,
                              ),
                            ),
                            Text(
                              _isStickerLabel ? "Sticker Label Mode (TSPL)" : "Receipt Paper Mode (ESC/POS)",
                              style: TextStyle(fontSize: 11, color: Colors.blue.shade800),
                            ),
                          ],
                        ),
                      ),
                      if (_bluetoothDevices.length > 1)
                        PopupMenuButton<BluetoothDevice>(
                          tooltip: "Switch Printer",
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.blue.shade200),
                            ),
                            child: Text(
                              "Switch",
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.blue.shade800,
                              ),
                            ),
                          ),
                          onSelected: (dev) {
                            setState(() {
                              _selectedBluetoothDevice = dev;
                              _inlineErrorMessage = null;
                            });
                            _persistPrinter();
                          },
                          itemBuilder: (ctx) => _bluetoothDevices.map((d) {
                            final name = d.name ?? 'Thermal Printer';
                            final lower = name.toLowerCase();
                            final isAudio = lower.contains('airpod') ||
                                lower.contains('buds') ||
                                lower.contains('headset') ||
                                lower.contains('headphone') ||
                                lower.contains('earphone') ||
                                lower.contains('watch') ||
                                lower.contains('speaker');
                            return PopupMenuItem<BluetoothDevice>(
                              value: d,
                              child: Row(
                                children: [
                                  Icon(
                                    isAudio ? Icons.headphones : Icons.print_rounded,
                                    size: 18,
                                    color: isAudio ? Colors.grey : Colors.blue.shade700,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          name,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: isAudio ? FontWeight.normal : FontWeight.bold,
                                            color: isAudio ? Colors.black54 : Colors.black87,
                                          ),
                                        ),
                                        if (isAudio)
                                          const Text(
                                            "Audio device (not a printer)",
                                            style: TextStyle(fontSize: 10, color: Colors.orange),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        )
                      else
                        IconButton(
                          icon: _isLoadingBluetooth
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.refresh, size: 18),
                          tooltip: "Refresh Bluetooth",
                          onPressed: _initBluetooth,
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 14),

              // Inline Error / Status Box (Always visible directly on screen inside bottom sheet)
              if (_inlineErrorMessage != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.red.shade400, width: 1.2),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.red.shade100.withOpacity(0.5),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline_rounded, color: Colors.red.shade800, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _inlineErrorMessage!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.red.shade900,
                            height: 1.35,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => setState(() => _inlineErrorMessage = null),
                        child: Icon(Icons.close, size: 18, color: Colors.red.shade700),
                      ),
                    ],
                  ),
                ),
              ],

              // Bluetooth Action Button
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _selectedBluetoothDevice != null
                        ? Colors.blue.shade800
                        : Colors.amber.shade800,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.grey.shade300,
                    disabledForegroundColor: Colors.grey.shade600,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  icon: _isPrinting || _isLoadingBluetooth
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                        )
                      : Icon(
                          _selectedBluetoothDevice != null ? Icons.print_rounded : Icons.search,
                          size: 20,
                        ),
                  label: Text(
                    _isPrinting
                        ? "Printing..."
                        : (_isLoadingBluetooth
                            ? "Scanning..."
                            : (_selectedBluetoothDevice != null
                                ? "Print $_copies via Bluetooth"
                                : "Scan for Bluetooth Printer")),
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  onPressed: (_isPrinting || _isLoadingBluetooth || !_canPrint)
                      ? null
                      : (_selectedBluetoothDevice != null
                          ? _handleBluetoothPrint
                          : _initBluetooth),
                ),
              ),
            ] else ...[
              // Cable (USB / OTG) Section - 100% Direct TSPL Printing (No RawBT needed!)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: _directUsbDevices.isNotEmpty
                      ? Colors.green.shade50.withOpacity(0.8)
                      : Colors.orange.shade50.withOpacity(0.8),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _directUsbDevices.isNotEmpty
                        ? Colors.green.shade300
                        : Colors.orange.shade300,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _directUsbDevices.isNotEmpty ? Icons.usb_rounded : Icons.cable,
                          color: _directUsbDevices.isNotEmpty ? Colors.green.shade900 : Colors.orange.shade900,
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _directUsbDevices.isNotEmpty
                                ? (_selectedDirectUsbDevice?['name'] ?? "USB Thermal Printer")
                                : "Direct USB (OTG Cable)",
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: _directUsbDevices.isNotEmpty ? Colors.green.shade900 : Colors.orange.shade900,
                            ),
                          ),
                        ),
                        if (_isCheckingUsb || _isLoadingCablePrinters)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          IconButton(
                            icon: const Icon(Icons.refresh, size: 20),
                            color: _directUsbDevices.isNotEmpty ? Colors.green.shade900 : Colors.orange.shade900,
                            tooltip: "Scan USB Connection",
                            onPressed: _checkUsbConnection,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _directUsbDevices.isNotEmpty
                          ? "USB Printer connected via OTG. Direct TSPL sticker printing ready."
                          : "Connect your barcode printer via USB OTG cable. Ensure printer power is ON.",
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade800, height: 1.3),
                    ),
                    if (_directUsbDevices.length > 1) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.green.shade300),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<Map<String, dynamic>>(
                            value: _selectedDirectUsbDevice,
                            isExpanded: true,
                            hint: const Text("Select USB Printer"),
                            items: _directUsbDevices.map((d) {
                              return DropdownMenuItem<Map<String, dynamic>>(
                                value: d,
                                child: Text(d['name'] ?? 'USB Device', style: const TextStyle(fontSize: 13)),
                              );
                            }).toList(),
                            onChanged: (val) {
                              setState(() {
                                _selectedDirectUsbDevice = val;
                                _inlineErrorMessage = null;
                              });
                            },
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Inline Error / Status Box (Always visible directly on screen inside bottom sheet)
              if (_inlineErrorMessage != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber.shade400, width: 1.2),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.amber.shade100.withOpacity(0.4),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline_rounded, color: Colors.amber.shade900, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _inlineErrorMessage!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.amber.shade900,
                            height: 1.35,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => setState(() => _inlineErrorMessage = null),
                        child: Icon(Icons.close, size: 18, color: Colors.amber.shade700),
                      ),
                    ],
                  ),
                ),
              ],

              // Cable Action Button (Primary) - ORANGE BUTTON, DIRECT TSPL STICKER PRINT (NO RAWBT, NO PREVIEW)
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.orange.shade800,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.grey.shade300,
                    disabledForegroundColor: Colors.grey.shade600,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 1,
                  ),
                  icon: _isPrinting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                        )
                      : const Icon(Icons.print_rounded, size: 22),
                  label: Text(
                    _isPrinting
                        ? "Printing Stickers..."
                        : "Print $_copies Sticker${_copies == 1 ? '' : 's'} (Direct TSPL)",
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  onPressed: (_isPrinting || !_canPrint) ? null : _handleDirectUsbTsplPrint,
                ),
              ),
              const SizedBox(height: 10),

              // Secondary actions: System Print Spooler & Preview / Share PDF
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.indigo.shade800,
                        side: BorderSide(color: Colors.indigo.shade300),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                      label: const Text("System Spooler (PDF)", style: TextStyle(fontSize: 12)),
                      onPressed: (_isPrinting || !_canPrint)
                          ? null
                          : () => _handleCablePrint(forceSpooler: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.grey.shade800,
                        side: BorderSide(color: Colors.grey.shade300),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      icon: const Icon(Icons.share_outlined, size: 16),
                      label: const Text("Preview / Share PDF", style: TextStyle(fontSize: 12)),
                      onPressed: (_isPrinting || !_canPrint) ? null : _handleSharePdf,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Custom painter for rendering 1D barcodes cleanly on Flutter canvas.
class _BarcodePainter extends CustomPainter {
  final String data;
  final bc.Barcode barcode;

  _BarcodePainter({required this.data, required this.barcode});

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;
    try {
      final elements = barcode.make(
        data,
        width: size.width,
        height: size.height,
        drawText: false,
      );

      final paint = Paint()
        ..color = Colors.black
        ..style = PaintingStyle.fill;

      for (final el in elements) {
        if (el is bc.BarcodeBar) {
          if (el.black) {
            canvas.drawRect(
              Rect.fromLTWH(el.left, el.top, el.width, el.height),
              paint,
            );
          }
        }
      }
    } catch (e) {
      // Fallback text if invalid barcode chars
      final textPainter = TextPainter(
        text: TextSpan(
          text: "Barcode: $data",
          style: const TextStyle(color: Colors.black, fontSize: 11),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      textPainter.paint(canvas, Offset(0, size.height / 2 - 6));
    }
  }

  @override
  bool shouldRepaint(covariant _BarcodePainter oldDelegate) {
    return oldDelegate.data != data;
  }
}
