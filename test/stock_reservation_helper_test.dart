import 'package:flutter_test/flutter_test.dart';
import 'package:qfix_nitmo_new/helper/stock_reservation_helper.dart';

void main() {
  group('StockReservationHelper', () {
    const int now = 1700000000000;
    const int future = now + 120000;
    const int expired = now - 5000;

    test('exact scenario: DB has 5, User A reserves 3 -> User B sees 2 available', () {
      final rawItemNode = {
        'session_A': {
          'qty': 3,
          'user': 'Kamal',
          'user_id': 'u1',
          'updated_at': now - 1000,
          'expires_at': future,
        },
      };

      // User B excludes their own session ('session_B')
      final summaryForB = StockReservationHelper.parseItemReservations(
        rawItemNode,
        excludeSessionId: 'session_B',
        nowMs: now,
      );

      expect(summaryForB.otherReservedQty, 3);
      expect(summaryForB.myReservedQty, 0);
      expect(summaryForB.totalReservedQty, 3);
      expect(summaryForB.reservedByLabel, 'Kamal');

      final availableForB = StockReservationHelper.effectiveAvailableQty(
        dbQty: 5,
        reservedQty: summaryForB.otherReservedQty,
      );
      expect(availableForB, 2);

      // User A excludes their own session ('session_A'), so User A still sees 5 available
      final summaryForA = StockReservationHelper.parseItemReservations(
        rawItemNode,
        excludeSessionId: 'session_A',
        nowMs: now,
      );
      expect(summaryForA.otherReservedQty, 0);
      expect(summaryForA.myReservedQty, 3);

      final availableForA = StockReservationHelper.effectiveAvailableQty(
        dbQty: 5,
        reservedQty: summaryForA.otherReservedQty,
      );
      expect(availableForA, 5);
    });

    test('ignores expired reservations and zero/negative quantities', () {
      final rawItemNode = {
        'session_active': {
          'qty': 2,
          'user': 'Nimal',
          'updated_at': now - 1000,
          'expires_at': future,
        },
        'session_expired': {
          'qty': 4,
          'user': 'Sunil',
          'updated_at': now - 200000,
          'expires_at': expired,
        },
        'session_zero': {
          'qty': 0,
          'user': 'ZeroUser',
          'updated_at': now - 500,
          'expires_at': future,
        },
      };

      final summary = StockReservationHelper.parseItemReservations(
        rawItemNode,
        nowMs: now,
      );

      expect(summary.otherReservedQty, 2);
      expect(summary.otherReservations.length, 1);
      expect(summary.reservedByLabel, 'Nimal');
    });

    test('aggregates multiple active users and formats reservedByLabel cleanly', () {
      final rawItemNode = {
        's1': {
          'qty': 2,
          'user': 'Kamal',
          'updated_at': now - 3000,
          'expires_at': future,
        },
        's2': {
          'qty': 1,
          'user': 'Nimal',
          'updated_at': now - 2000,
          'expires_at': future,
        },
        's3': {
          'qty': 1,
          'user': 'Sunil',
          'updated_at': now - 1000,
          'expires_at': future,
        },
      };

      final summary = StockReservationHelper.parseItemReservations(
        rawItemNode,
        nowMs: now,
      );

      expect(summary.otherReservedQty, 4);
      expect(summary.reservedByLabel, 'Sunil +2 others');
      expect(
        StockReservationHelper.effectiveAvailableQty(
          dbQty: 5,
          reservedQty: summary.otherReservedQty,
        ),
        1,
      );
    });

    test('parseAllReservations filters out items with only expired entries', () {
      final rawAll = {
        'item_1': {
          's1': {
            'qty': 3,
            'user': 'Kamal',
            'updated_at': now - 1000,
            'expires_at': future,
          },
        },
        'item_2': {
          's2': {
            'qty': 5,
            'user': 'Expired',
            'updated_at': now - 300000,
            'expires_at': expired,
          },
        },
      };

      final parsed = StockReservationHelper.parseAllReservations(
        rawAll,
        nowMs: now,
      );

      expect(parsed.keys, ['item_1']);
      expect(parsed['item_1']!.totalReservedQty, 3);
    });

    test('effectiveAvailableQty clamps at 0 and never goes negative', () {
      expect(
        StockReservationHelper.effectiveAvailableQty(dbQty: 5, reservedQty: 8),
        0,
      );
      expect(
        StockReservationHelper.effectiveAvailableQty(dbQty: 0, reservedQty: 2),
        0,
      );
    });

    test('createSessionId returns unique non-empty session identifiers', () {
      final ids = List.generate(20, (_) => StockReservationHelper.createSessionId());
      expect(ids.every((id) => id.startsWith('res_')), isTrue);
      expect(ids.toSet().length, ids.length);
    });
  });
}
