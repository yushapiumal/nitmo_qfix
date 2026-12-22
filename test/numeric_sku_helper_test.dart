import 'package:flutter_test/flutter_test.dart';
import 'package:qfix_nitmo_new/helper/barcode_printer_helper.dart';
import 'package:qfix_nitmo_new/helper/item_search_helper.dart';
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

  group('Multi-SKU history, latest print & one-by-one scanning', () {
    test('preserves previous SKUs without removing them when category changes', () {
      // Initial SKU in Cat A
      final step1 = NumericSkuHelper.buildUpdatedSkuHistory(
        newNumericSku: '1010001',
      );
      expect(step1, ['1010001']);

      // Category changed to Cat B -> old SKU kept, new SKU appended as latest
      final step2 = NumericSkuHelper.buildUpdatedSkuHistory(
        existingHistory: step1,
        previousNumericSku: '1010001',
        newNumericSku: '1020001',
      );
      expect(step2, ['1010001', '1020001']);

      // Category changed again to Cat C -> all previous SKUs preserved
      final step3 = NumericSkuHelper.buildUpdatedSkuHistory(
        existingHistory: step2,
        previousNumericSku: '1020001',
        newNumericSku: '1030001',
      );
      expect(step3, ['1010001', '1020001', '1030001']);
    });

    test('always prints the latest SKU while scanning matches every historical SKU one by one', () {
      final item = <String, dynamic>{
        '_key': 'item-A',
        'item_name': 'LED PANEL 12W',
        'numeric_sku': '1030001',
        'sku': '1030001',
        'sku_history': ['1010001', '1020001', '1030001'],
      };

      // Always prints the latest SKU
      expect(BarcodePrinterHelper.extractBarcodeValue(item), '1030001');
      expect(NumericSkuHelper.extractLatestSku(item), '1030001');
      expect(NumericSkuHelper.extractPreviousSkus(item), ['1010001', '1020001']);

      // Scanning any old or latest SKU one-by-one matches this exact item
      expect(NumericSkuHelper.matchesAnySku(item, '1010001'), isTrue);
      expect(NumericSkuHelper.matchesAnySku(item, '1020001'), isTrue);
      expect(NumericSkuHelper.matchesAnySku(item, '1030001'), isTrue);
      expect(NumericSkuHelper.matchesAnySku(item, '9999999'), isFalse);

      // Search index also finds the item via any previous or latest SKU
      final index = ItemSearchIndex();
      index.rebuild([
        item,
        {
          '_key': 'item-B',
          'item_name': 'OTHER CAPACITOR',
          'numeric_sku': '2050001',
          'sku': '2050001',
          'sku_history': ['2050001'],
        },
      ]);

      expect(index.search('1010001').items.first['_key'], 'item-A');
      expect(index.search('1020001').items.first['_key'], 'item-A');
      expect(index.search('1030001').items.first['_key'], 'item-A');
    });
  });
}
