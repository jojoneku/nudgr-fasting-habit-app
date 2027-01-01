import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/utils/hub_ring_data.dart';

void main() {
  group('HubRings.fast', () {
    test('idle when not fasting', () {
      final d = HubRings.fast(
          isFasting: false,
          elapsedSeconds: 0,
          targetSeconds: 57600,
          isOvertime: false);
      expect(d.state, HubRingState.idle);
      expect(d.value, 0);
      expect(d.caption, 'Fast');
    });

    test('active shows countdown + progress', () {
      // 8h elapsed of a 16h (57600s) goal.
      final d = HubRings.fast(
          isFasting: true,
          elapsedSeconds: 8 * 3600,
          targetSeconds: 16 * 3600,
          isOvertime: false);
      expect(d.state, HubRingState.active);
      expect(d.value, closeTo(0.5, 0.001));
      expect(d.centerValue, '8:00'); // 8h remaining
      expect(d.centerLabel, 'LEFT');
    });

    test('overtime fills fully', () {
      final d = HubRings.fast(
          isFasting: true,
          elapsedSeconds: 17 * 3600,
          targetSeconds: 16 * 3600,
          isOvertime: true);
      expect(d.value, 1);
      expect(d.caption, 'Goal reached');
    });
  });

  group('HubRings.food', () {
    test('idle when nothing logged', () {
      final d = HubRings.food(calories: 0, goal: 2000);
      expect(d.state, HubRingState.idle);
    });

    test('active shows remaining', () {
      final d = HubRings.food(calories: 500, goal: 2000);
      expect(d.state, HubRingState.active);
      expect(d.value, closeTo(0.25, 0.001));
      expect(d.centerValue, '1,500');
      expect(d.centerLabel, 'LEFT');
    });

    test('over-goal flips to danger with amount over', () {
      final d = HubRings.food(calories: 2312, goal: 2000);
      expect(d.state, HubRingState.over);
      expect(d.isOver, isTrue);
      expect(d.value, 1);
      expect(d.centerValue, '+312');
      expect(d.centerLabel, 'OVER');
    });
  });

  group('HubRings.move', () {
    test('idle when no steps', () {
      final d = HubRings.move(steps: 0, goal: 8000);
      expect(d.state, HubRingState.idle);
    });

    test('active shows steps + progress', () {
      final d = HubRings.move(steps: 4000, goal: 8000);
      expect(d.state, HubRingState.active);
      expect(d.value, closeTo(0.5, 0.001));
      expect(d.centerValue, '4,000');
      expect(d.centerLabel, 'STEPS');
    });

    test('clamps over 100%', () {
      final d = HubRings.move(steps: 20000, goal: 8000);
      expect(d.value, 1);
    });
  });

  group('HubRings finance rings', () {
    test('savingsRate idle, positive, and deficit', () {
      expect(HubRings.savingsRate(rate: null).state, HubRingState.idle);

      final pos = HubRings.savingsRate(rate: 0.25);
      expect(pos.state, HubRingState.active);
      expect(pos.value, closeTo(0.25, 0.001));
      expect(pos.centerValue, '25%');
      expect(pos.centerLabel, 'SAVED');

      final neg = HubRings.savingsRate(rate: -0.15);
      expect(neg.state, HubRingState.over);
      expect(neg.value, 1);
      expect(neg.centerLabel, 'DEFICIT');
    });

    test('billsPaid idle, partial, all paid, and overdue', () {
      expect(
        HubRings.billsPaid(paidCount: 0, totalCount: 0, hasOverdue: false)
            .state,
        HubRingState.idle,
      );

      final partial =
          HubRings.billsPaid(paidCount: 2, totalCount: 5, hasOverdue: false);
      expect(partial.state, HubRingState.active);
      expect(partial.value, closeTo(0.4, 0.001));
      expect(partial.centerValue, '2/5');
      expect(partial.caption, 'Bills');

      final done =
          HubRings.billsPaid(paidCount: 5, totalCount: 5, hasOverdue: false);
      expect(done.caption, 'All paid');
      expect(done.value, 1);

      final overdue =
          HubRings.billsPaid(paidCount: 1, totalCount: 3, hasOverdue: true);
      expect(overdue.state, HubRingState.over);
      expect(overdue.caption, 'Overdue');
    });

    test('creditUsage idle, normal, and high limit warning', () {
      expect(
        HubRings.creditUsage(owed: 0, totalLimit: 0).state,
        HubRingState.idle,
      );

      final normal = HubRings.creditUsage(owed: 25000, totalLimit: 100000);
      expect(normal.state, HubRingState.active);
      expect(normal.value, closeTo(0.25, 0.001));
      expect(normal.centerValue, '25%');

      final high = HubRings.creditUsage(owed: 85000, totalLimit: 100000);
      expect(high.state, HubRingState.over);
      expect(high.caption, 'High limit');
    });

    test('goalsProgress idle and active', () {
      expect(
        HubRings.goalsProgress(saved: 0, target: 0, goalCount: 0).state,
        HubRingState.idle,
      );

      final active =
          HubRings.goalsProgress(saved: 5000, target: 10000, goalCount: 2);
      expect(active.state, HubRingState.active);
      expect(active.value, closeTo(0.5, 0.001));
      expect(active.centerValue, '50%');
      expect(active.caption, '2 goals');
    });
  });
}
