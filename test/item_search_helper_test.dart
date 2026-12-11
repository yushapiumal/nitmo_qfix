import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfix_nitmo_new/helper/item_search_helper.dart';

void main() {
  group('ItemSearchIndex Full-Text Search', () {
    late ItemSearchIndex index;

    setUp(() {
      index = ItemSearchIndex();
      index.rebuild([
        {
          '_key': 'item_1',
          'item_name': 'LG Start Capacitor 25uF 450V AC Motor',
          'sku': 'CAP-LG-25UF-01',
          'model': 'LG-C25-450',
          'category': 'Capacitors',
          'sub_category': 'Start Capacitors',
          'location': 'Rack A1',
          'options': '450V Round',
          'description':
              'Heavy duty motor start capacitor suitable for LG inverter air conditioner compressors and commercial refrigeration fans.',
          'quantity': '12',
          'price': '1450',
        },
        {
          '_key': 'item_2',
          'item_name': 'Pioneer Car Audio Speaker 6.5 Inch',
          'sku': 'SPK-PIO-650',
          'model': 'AVH-Z5250BT',
          'category': 'Audio',
          'sub_category': 'Speakers',
          'location': 'Shelf B3',
          'extra_options': {'impedance': '4 Ohm', 'wattage': '300W Max'},
          'description': 'High clarity coaxial car door speaker.',
          'quantity': '4',
          'price': '12500',
        },
        {
          '_key': 'item_3',
          'item_name': '12V 7Ah Sealed Lead Acid Battery',
          'sku': 'BAT-12V-7AH',
          'model': 'NP7-12',
          'category': 'Power',
          'sub_category': 'UPS Battery',
          'locations': [
            {'location': 'Warehouse Main', 'quantity': 3},
            {'location': 'Colombo Store', 'quantity': 2},
          ],
          'description':
              'Long life backup battery for UPS systems, alarm panels, and emergency lighting. '
              'Tested at 25C ambient temperature with deep cycle discharge recovery and flame retardant ABS casing. '
              'Compatible with APC, Prolink, and DCP inverter backup units across all standard 12 volt installations '
              'requiring reliable maintenance free sealed lead acid power storage.',
          'quantity': '5',
          'price': '4800',
        },
        {
          '_key': 'item_4',
          'item_name': 'Omron Toggle Switch 16A',
          'sku': 'SWT-OMR-16A',
          'model': 'A8GS-T16',
          'category': 'Switches',
          'description': 'Industrial SPDT rocker/toggle switch.',
          'quantity': '20',
          'price': '650',
        },
        {
          '_key': '-P8Oc3pzupGRU71EDqfk',
          'item_name': 'AC-DC POWER Supply',
          'sku': 'POW-S2401-SOLAR-01',
          'model': 'S-240-12',
          'category': 'power supply',
          'sub_category': 'solar power inverter',
          'quantity': '5',
          'price': '2950',
        },
        {
          '_key': '-P5_9-PaX7FiLHuE4yxA',
          'item_name': '10A 24V AC TO DC POWER ADAPTER',
          'sku': 'POW-S2402-POWER-01',
          'model': 'S-240-24',
          'itemModel': 'S-240-24',
          'category': 'power supply',
          'quantity': '7',
          'price': '3950',
        },
      ]);
    });

    test('finds hyphenated model numbers like S-240-12, s24012, and S-240', () {
      final exact = index.search('S-240-12');
      expect(exact.items, isNotEmpty);
      expect(exact.items.first['_key'], '-P8Oc3pzupGRU71EDqfk');

      final compact = index.search('s24012');
      expect(compact.items, isNotEmpty);
      expect(compact.items.first['_key'], '-P8Oc3pzupGRU71EDqfk');

      final noFirstDash = index.search('S240-12');
      expect(noFirstDash.items, isNotEmpty);
      expect(noFirstDash.items.first['_key'], '-P8Oc3pzupGRU71EDqfk');

      final partialPrefix = index.search('S-240');
      expect(partialPrefix.items.map((e) => e['_key']),
          containsAll(['-P8Oc3pzupGRU71EDqfk', '-P5_9-PaX7FiLHuE4yxA']));

      final suggestions = index.getSuggestions('S-240-12');
      expect(suggestions, isNotEmpty);
      expect(suggestions.first.key, '-P8Oc3pzupGRU71EDqfk');
    });

    test('supports out-of-order multi-word full-text search', () {
      final res = index.search('motor 25uf lg');
      expect(res.items, hasLength(1));
      expect(res.items.first['_key'], 'item_1');
      expect(res.isPartialMatch, isFalse);
    });

    test('supports English plural/singular stemming', () {
      expect(index.search('capacitors').items.first['_key'], 'item_1');
      expect(index.search('batteries').items.first['_key'], 'item_3');
      expect(index.search('switches').items.first['_key'], 'item_4');
      expect(index.search('speakers').items.first['_key'], 'item_2');
    });

    test('supports multi-word per-token fuzzy typo correction', () {
      final res = index.search('lg capasitor 25uf');
      expect(res.items, hasLength(1));
      expect(res.items.first['_key'], 'item_1');
      expect(res.isTypoCorrected, isTrue);
      expect(res.typoSuggestion, contains('capacitor'));
    });

    test('supports adjacent letter transposition typo (Damerau-Levenshtein)', () {
      final res = index.search('capactior');
      expect(res.items, isNotEmpty);
      expect(res.items.first['_key'], 'item_1');
      expect(res.isTypoCorrected, isTrue);
    });

    test('supports separator-stripped SKU and model searches', () {
      final res = index.search('avhz5250bt');
      expect(res.items, hasLength(1));
      expect(res.items.first['_key'], 'item_2');
    });

    test('indexes long descriptions (>300 chars) and nested extra_options/locations', () {
      // Word at the end of a >350 char description
      final descRes = index.search('retardant prolink');
      expect(descRes.items, hasLength(1));
      expect(descRes.items.first['_key'], 'item_3');

      // Nested extra_options map value
      final optRes = index.search('300w speaker');
      expect(optRes.items, hasLength(1));
      expect(optRes.items.first['_key'], 'item_2');

      // Nested locations array value
      final locRes = index.search('colombo battery');
      expect(locRes.items, hasLength(1));
      expect(locRes.items.first['_key'], 'item_3');
    });

    test('falls back to closest partial matches when one word does not match', () {
      final res = index.search('lg capacitor nonexistentword999');
      expect(res.items, isNotEmpty);
      expect(res.items.first['_key'], 'item_1');
      expect(res.isPartialMatch, isTrue);
    });

    test('ranks Category/Sub-Category matches above description-only matches', () {
      final res = index.search('inverter');
      expect(res.items.length, 3);
      // -P8Oc3pzupGRU71EDqfk has 'inverter' in sub_category, so it must outrank description-only matches
      expect(res.items.first['_key'], '-P8Oc3pzupGRU71EDqfk');
      final keys = res.items.map((e) => e['_key']).toSet();
      expect(keys, containsAll(['-P8Oc3pzupGRU71EDqfk', 'item_1', 'item_3']));
    });

    test('highlights all matched multi-word tokens cleanly', () {
      final spans = ItemSearchHighlighter.buildHighlightedSpans(
        'LG Start Capacitor 25uF 450V',
        '25uf lg',
        highlightColor: Colors.blue,
      );
      final highlighted = spans
          .where((s) => s.style?.fontWeight == FontWeight.bold)
          .map((s) => s.text)
          .toList();
      expect(highlighted, ['LG', '25uF']);
    });

    test('extracts concise match snippet from long description', () {
      final snippet = ItemSearchHighlighter.extractMatchSnippet(
        'Long life backup battery for UPS systems. Compatible with APC and Prolink inverter backup units across all standard installations.',
        'prolink',
        maxChars: 60,
      );
      expect(snippet, isNotNull);
      expect(snippet!.toLowerCase(), contains('prolink'));
    });

    test('performs full-text search across 4,000 items rapidly', () {
      final largeList = List<Map<String, dynamic>>.generate(
        4000,
        (i) => {
          '_key': 'k_$i',
          'item_name': i == 3456
              ? 'Samsung Inverter Compressor 1.5HP R410A'
              : 'Generic Electrical Component Part #$i',
          'sku': 'SKU-${i.toString().padLeft(5, '0')}',
          'category': i % 2 == 0 ? 'Compressors' : 'Capacitors',
          'description': 'Standard warehouse stock item number $i for field repairs.',
          'quantity': '${i % 25}',
        },
      );

      final bigIndex = ItemSearchIndex();
      bigIndex.rebuild(largeList);

      final sw = Stopwatch()..start();
      final res = bigIndex.search('r410a samsung compressor');
      sw.stop();

      expect(res.items, hasLength(1));
      expect(res.items.first['_key'], 'k_3456');
      expect(sw.elapsedMilliseconds, lessThan(100));
    });
  });
}
