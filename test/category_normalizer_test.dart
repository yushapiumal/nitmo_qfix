import 'package:flutter_test/flutter_test.dart';
import 'package:qfix_nitmo_new/helper/category_normalizer.dart';

void main() {
  group('CategoryNormalizer.normalize', () {
    test('strips trailing punctuation, extra spaces, and normalizes case', () {
      expect(CategoryNormalizer.normalize('LED CHIP.'), 'LED CHIP');
      expect(CategoryNormalizer.normalize('  led   chip  '), 'LED CHIP');
      expect(CategoryNormalizer.normalize('computer  accessories'), 'COMPUTER ACCESSORIES');
      expect(CategoryNormalizer.normalize("HOME APPLIANCE'S"), 'HOME APPLIANCES');
      expect(CategoryNormalizer.normalize('A/C REMOTE'), 'AC REMOTE');
      expect(CategoryNormalizer.normalize('Car MP4/ MP3'), 'CAR MP4/MP3');
    });
  });

  group('CategoryNormalizer.findExactMatch', () {
    const existing = [
      'LED CHIP',
      'FLASHLIGHT',
      'SPEAKERS',
      'AC REMOTE',
      'HOME APPLIANCES',
      'COMPUTER ACCESSORIES',
    ];

    test('matches punctuation, case, space, and plural variants automatically', () {
      expect(CategoryNormalizer.findExactMatch('LED CHIP.', existing), 'LED CHIP');
      expect(CategoryNormalizer.findExactMatch('led  chip', existing), 'LED CHIP');
      expect(CategoryNormalizer.findExactMatch('FLASH LIGHT', existing), 'FLASHLIGHT');
      expect(CategoryNormalizer.findExactMatch('Speaker', existing), 'SPEAKERS');
      expect(CategoryNormalizer.findExactMatch('A/C REMOTE', existing), 'AC REMOTE');
      expect(CategoryNormalizer.findExactMatch("home appliance's", existing), 'HOME APPLIANCES');
    });
  });

  group('CategoryNormalizer.findSimilar', () {
    const existing = [
      'SWITCH',
      'LED LIGHT',
      'ARDUINO',
      'BULB',
      'VOLUME CONTROLLER',
      'CAR PANEL',
      'AMPLIFIER',
      'TRAVEL ADAPTER',
      'WALL FAN',
      'MOBILE ACCESSORIES',
    ];

    test('catches real DB typos and suggests canonical category', () {
      expect(CategoryNormalizer.findSimilar('SWTICH', existing), contains('SWITCH'));
      expect(CategoryNormalizer.findSimilar('ELD LIGHT', existing), contains('LED LIGHT'));
      expect(CategoryNormalizer.findSimilar('ARDUNO', existing), contains('ARDUINO'));
      expect(CategoryNormalizer.findSimilar('Blub', existing), contains('BULB'));
      expect(CategoryNormalizer.findSimilar('VOLUME CONTROLER', existing), contains('VOLUME CONTROLLER'));
      expect(CategoryNormalizer.findSimilar('CAR PNAEL', existing), contains('CAR PANEL'));
      expect(CategoryNormalizer.findSimilar('AMPLIFIRE', existing), contains('AMPLIFIER'));
      expect(CategoryNormalizer.findSimilar('TAVEL ADAPTER', existing), contains('TRAVEL ADAPTER'));
      expect(CategoryNormalizer.findSimilar('WALL FN', existing), contains('WALL FAN'));
      expect(CategoryNormalizer.findSimilar('mobail accessories', existing), contains('MOBILE ACCESSORIES'));
    });
  });
}
