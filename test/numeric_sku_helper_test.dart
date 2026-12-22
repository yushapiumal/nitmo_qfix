import 'package:flutter_test/flutter_test.dart';
import 'package:qfix_nitmo_new/helper/barcode_printer_helper.dart';
import 'package:qfix_nitmo_new/helper/numeric_sku_helper.dart';

void main() {
  group('NumericSkuHelper', () {
    test('normalizes categories to Firebase-safe RTDB keys', () {
      expect(NumericSkuHelper.rtdbCategoryKey(''), 'UNCATEGORIZED');
      expect(NumericSkuHelper.rtdbCategoryKey('  led  chip. '), 'LED CHIP');
      expect(NumericSkuHelper.rtdbCategoryKey('A/C REMOTE'), 'AC REMOTE');
      expect(NumericSkuHelper.rtdbCategoryKey('PP/PE BAG SEALER'), 'PP_PE BAG SEALER');
      expect(NumericSkuHelper.rtdbCategoryKey('Car MP4/ MP3'), 'CAR MP4_MP3');
    });

    test('formats 3-digit category code + 4-digit item sequence into 7-digit SKU', () {
      expect(NumericSkuHelper.formatCode('0', 1), '0000001');
      expect(NumericSkuHelper.formatCode('45', 9), '0450009');
      expect(NumericSkuHelper.formatCode('174', 5), '1740005');
      expect(NumericSkuHelper.formatCode('143', 1299), '1431299');
    });

    test('shouldReallocateForCategory detects category additions, changes, and stale 000xxxx SKUs', () {
      // Uncategorized item (0000073) getting a real category later -> MUST reallocate
      expect(
        NumericSkuHelper.shouldReallocateForCategory(
          existingNumericSku: '0000073',
          originalCategory: '',
          newCategory: 'LED PANEL',
        ),
        isTrue,
      );

      // Previously mismatched item (already has real category, but SKU still 0000073) -> self-heal!
      expect(
        NumericSkuHelper.shouldReallocateForCategory(
          existingNumericSku: '0000073',
          originalCategory: 'LED PANEL',
          newCategory: 'LED PANEL',
        ),
        isTrue,
      );

      // Category changed from A -> B -> MUST reallocate
      expect(
        NumericSkuHelper.shouldReallocateForCategory(
          existingNumericSku: '1740005',
          originalCategory: 'LED PANEL',
          newCategory: 'CAPACITOR',
        ),
        isTrue,
      );

      // Same category with only case/spacing differences -> MUST NOT reallocate
      expect(
        NumericSkuHelper.shouldReallocateForCategory(
          existingNumericSku: '1740005',
          originalCategory: 'LED PANEL',
          newCategory: '  led   panel ',
        ),
        isFalse,
      );

      // Uncategorized item staying uncategorized -> MUST NOT reallocate
      expect(
        NumericSkuHelper.shouldReallocateForCategory(
          existingNumericSku: '0000073',
          originalCategory: '',
          newCategory: '',
        ),
        isFalse,
      );

      // Empty existing SKU -> MUST allocate
      expect(
        NumericSkuHelper.shouldReallocateForCategory(
          existingNumericSku: '',
          originalCategory: 'LED PANEL',
          newCategory: 'LED PANEL',
        ),
        isTrue,
      );
    });

    test('shouldSyncPrimarySku keeps sku in sync on category change while preserving unchanged legacy SKUs', () {
      expect(
        NumericSkuHelper.shouldSyncPrimarySku(
          existingSku: '0000073',
          oldNumericSku: '0000073',
          categoryChanged: true,
        ),
        isTrue,
      );
      expect(
        NumericSkuHelper.shouldSyncPrimarySku(
          existingSku: 'LGT-ORG-12W',
          oldNumericSku: '0000073',
          categoryChanged: true,
        ),
        isTrue,
      );
      expect(
        NumericSkuHelper.shouldSyncPrimarySku(
          existingSku: 'LGT-ORG-12W',
          oldNumericSku: '1740005',
          categoryChanged: false,
        ),
        isFalse,
      );
      expect(
        NumericSkuHelper.shouldSyncPrimarySku(
          existingSku: '0000073',
          oldNumericSku: '0000073',
          categoryChanged: false,
        ),
        isTrue,
      );
    });
  });

  group('BarcodePrinterHelper with numeric_sku', () {
    test('prefers numeric_sku over legacy sku while keeping fallback', () {
      expect(
        BarcodePrinterHelper.extractBarcodeValue({
          'sku': 'LGT-ORG-12W-WHT',
          'numeric_sku': '1740005',
        }),
        '1740005',
      );
      expect(
        BarcodePrinterHelper.extractBarcodeValue({
          'sku': 'LGT-ORG-12W-WHT',
        }),
        'LGT-ORG-12W-WHT',
      );
    });

    test('prints 7-digit numeric_sku with thick 3-dot bars on 50x30mm and 40x25mm', () {
      final modules = BarcodePrinterHelper.getCode128Modules('1740005');
      expect(modules, 90);

      final tspl50 = BarcodePrinterHelper.generateTsplCommand(
        barcodeValue: '1740005',
        itemName: 'ORANGE LED PANEL 12W WARMWHITE',
        price: '1780',
        copies: 1,
        labelSize: BarcodeLabelSize.label50x30,
      );
      expect(tspl50, contains(',"128",'));
      expect(tspl50, contains(',3,3,"1740005"'));

      final tspl40 = BarcodePrinterHelper.generateTsplCommand(
        barcodeValue: '1740005',
        itemName: 'ORANGE LED PANEL 12W WARMWHITE',
        price: '1780',
        copies: 1,
        labelSize: BarcodeLabelSize.label40x25,
      );
      expect(tspl40, contains(',3,3,"1740005"'));
    });
  });
}
