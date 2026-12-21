import 'package:flutter_test/flutter_test.dart';
import 'package:qfix_nitmo_new/helper/barcode_printer_helper.dart';

void main() {
  group('BarcodeLabelContentOptions defaults & per-size overrides', () {
    setUp(() {
      BarcodePrinterHelper.savedOptionsBySize.clear();
    });

    test('standard sizes default to full details', () {
      final opts50 = BarcodePrinterHelper.defaultContentOptionsFor(
        BarcodeLabelSize.label50x30,
      );
      expect(opts50.includeStoreName, isTrue);
      expect(opts50.includeItemName, isTrue);
      expect(opts50.includeSkuText, isTrue);
      expect(opts50.includePrice, isTrue);

      final opts40x25 = BarcodePrinterHelper.defaultContentOptionsFor(
        BarcodeLabelSize.label40x25,
      );
      expect(opts40x25.includeStoreName, isTrue);
      expect(opts40x25.includeItemName, isTrue);
      expect(opts40x25.includeSkuText, isTrue);
      expect(opts40x25.includePrice, isTrue);
    });

    test('small/thin component sizes default to barcode + price without store/item name', () {
      for (final size in [
        BarcodeLabelSize.label40x20,
        BarcodeLabelSize.label35x15,
        BarcodeLabelSize.label30x20,
        BarcodeLabelSize.label30x15,
        BarcodeLabelSize.label25x15,
      ]) {
        final opts = BarcodePrinterHelper.defaultContentOptionsFor(size);
        expect(opts.includeStoreName, isFalse, reason: '${size.name} should hide store name');
        expect(opts.includeItemName, isFalse, reason: '${size.name} should hide item name');
        expect(opts.includePrice, isTrue, reason: '${size.name} should include price');
        expect(opts.includeSkuText, isTrue, reason: '${size.name} (>=15mm) should include SKU text');
      }

      // Ultra-thin custom label (< 15mm tall) defaults SKU text off as well
      final ultraThin = BarcodePrinterHelper.defaultContentOptionsFor(
        BarcodeLabelSize.custom,
        customWidthMm: 30,
        customHeightMm: 12,
      );
      expect(ultraThin.includeStoreName, isFalse);
      expect(ultraThin.includeItemName, isFalse);
      expect(ultraThin.includeSkuText, isFalse);
      expect(ultraThin.includePrice, isTrue);
    });

    test('stores independent detail selections per label size', () {
      BarcodePrinterHelper.setContentOptionsFor(
        BarcodeLabelSize.label35x15,
        const BarcodeLabelContentOptions(
          includeStoreName: false,
          includeItemName: false,
          includeSkuText: false,
          includePrice: true,
        ),
      );

      final small = BarcodePrinterHelper.getContentOptionsFor(BarcodeLabelSize.label35x15);
      final standard = BarcodePrinterHelper.getContentOptionsFor(BarcodeLabelSize.label50x30);

      expect(small.includeSkuText, isFalse);
      expect(small.includeItemName, isFalse);
      expect(standard.includeStoreName, isTrue);
      expect(standard.includeItemName, isTrue);
      expect(standard.includeSkuText, isTrue);
    });
  });

  group('BarcodePrinterHelper adaptive TSPL generation', () {
    test('generates compact barcode + price only label on 35x15mm without overflow', () {
      final tspl = BarcodePrinterHelper.generateTsplCommand(
        barcodeValue: '1740005',
        itemName: 'SMD CAPACITOR 100UF 16V',
        price: '150',
        copies: 3,
        labelSize: BarcodeLabelSize.label35x15,
        includeStoreName: false,
        includeItemName: false,
        includeSkuText: true,
        includePrice: true,
      );

      expect(tspl, contains('SIZE 35 mm, 15 mm'));
      expect(tspl, isNot(contains('WIJAYA HOLDINGS')));
      expect(tspl, isNot(contains('SMD CAPACITOR')));
      expect(tspl, contains('BARCODE '));
      expect(tspl, contains('"1740005"'));
      expect(tspl, contains('"Rs. 150"'));
      expect(tspl, contains('PRINT 3, 1'));

      // Verify vertical positions fit strictly inside 15mm * 8 = 120 dots
      final lines = tspl.split('\n');
      for (final line in lines) {
        if (line.startsWith('BARCODE ')) {
          final parts = line.substring(8).split(',');
          final y = int.parse(parts[1]);
          final h = int.parse(parts[3]);
          expect(y, greaterThanOrEqualTo(4));
          expect(y + h, lessThanOrEqualTo(116));
        } else if (line.startsWith('TEXT ')) {
          final parts = line.substring(5).split(',');
          final y = int.parse(parts[1]);
          final font = parts[2].replaceAll('"', '');
          final fontH = font == '3' ? 24 : (font == '2' ? 20 : 12);
          expect(y, greaterThanOrEqualTo(4));
          expect(y + fontH, lessThanOrEqualTo(120));
        }
      }
    });

    test('supports custom mm dimensions and hides SKU text when disabled', () {
      final tspl = BarcodePrinterHelper.generateTsplCommand(
        barcodeValue: '1740005',
        itemName: 'MICRO FUSE 2A',
        price: '75',
        copies: 2,
        labelSize: BarcodeLabelSize.custom,
        customWidthMm: 28,
        customHeightMm: 12,
        includeStoreName: false,
        includeItemName: false,
        includeSkuText: false,
        includePrice: true,
      );

      expect(tspl, contains('SIZE 28 mm, 12 mm'));
      expect(tspl, contains('BARCODE '));
      expect(tspl, contains('"Rs. 75"'));
      // SKU text should NOT be emitted as a TEXT command when includeSkuText is false
      expect(
        tspl.split('\n').where((l) => l.startsWith('TEXT ') && l.contains('"1740005"')),
        isEmpty,
      );
    });

    test('supports 2-column twin roll for even and odd copy counts', () {
      // Even copies: 4 stickers = 2 full rows
      final tsplEven = BarcodePrinterHelper.generateTsplCommand(
        barcodeValue: '1740005',
        itemName: 'RESISTOR 10K',
        price: '25',
        copies: 4,
        labelSize: BarcodeLabelSize.label30x15,
        includeStoreName: false,
        includeItemName: false,
        includeSkuText: false,
        includePrice: true,
        columns: 2,
        columnGapMm: 2.0,
      );

      expect(tsplEven, contains('SIZE 62 mm, 15 mm'));
      expect(
        tsplEven.split('\n').where((l) => l.startsWith('BARCODE ')).length,
        2,
      );
      expect(tsplEven, contains('PRINT 2, 1'));

      // Odd copies: 5 stickers = 2 full rows + 1 single sticker on left column
      final tsplOdd = BarcodePrinterHelper.generateTsplCommand(
        barcodeValue: '1740005',
        itemName: 'RESISTOR 10K',
        price: '25',
        copies: 5,
        labelSize: BarcodeLabelSize.label30x15,
        includeStoreName: false,
        includeItemName: false,
        includeSkuText: false,
        includePrice: true,
        columns: 2,
        columnGapMm: 2.0,
      );

      expect(tsplOdd, contains('SIZE 62 mm, 15 mm'));
      expect(
        tsplOdd.split('\n').where((l) => l.startsWith('BARCODE ')).length,
        3, // 2 in full row block + 1 in remainder block
      );
      expect(tsplOdd, contains('PRINT 2, 1'));
      expect(tsplOdd, contains('PRINT 1, 1'));
    });

    test('generates PDF bytes cleanly for small 2-column labels and custom sizes', () async {
      final pdfSmall = await BarcodePrinterHelper.generateBarcodePdf(
        barcodeValue: '1740005',
        itemName: 'IC CHIP',
        price: '450',
        model: '',
        location: '',
        copies: 3,
        labelSize: BarcodeLabelSize.label35x15,
        includeStoreName: false,
        includeItemName: false,
        includeSkuText: false,
        includePrice: true,
        columns: 2,
        columnGapMm: 2.0,
      );
      expect(pdfSmall, isNotEmpty);

      final pdfCustom = await BarcodePrinterHelper.generateBarcodePdf(
        barcodeValue: '1740005',
        itemName: 'CAPACITOR',
        price: '120',
        model: '',
        location: '',
        copies: 1,
        labelSize: BarcodeLabelSize.custom,
        customWidthMm: 32,
        customHeightMm: 14,
        includeStoreName: false,
        includeItemName: false,
        includeSkuText: true,
        includePrice: true,
      );
      expect(pdfCustom, isNotEmpty);
    });
  });
}
