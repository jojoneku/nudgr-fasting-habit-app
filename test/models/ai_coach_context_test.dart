import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/advisor_profile.dart';
import 'package:intermittent_fasting/models/ai_chat_message.dart';
import 'package:intermittent_fasting/models/ai_coach_context.dart';
import 'package:intermittent_fasting/services/cloud_ai_coach_service.dart';

void main() {
  group('AdvisorProfile', () {
    final t0 = DateTime.utc(2026, 10, 1, 12, 0);
    final t1 = DateTime.utc(2026, 11, 30, 8, 30);

    test('round-trips JSON with backward-compatible keys', () {
      final profile = AdvisorProfile(
        goals: const ['Build 6-month emergency fund'],
        riskTolerance: 'moderate',
        facts: const ['Paid on 15th and 30th'],
        updatedAt: t0,
      );

      final json = profile.toJson();
      expect(json.keys,
          containsAll(['goals', 'riskTolerance', 'facts', 'updatedAt']));

      final restored = AdvisorProfile.fromJson(json);
      expect(restored.goals, ['Build 6-month emergency fund']);
      expect(restored.riskTolerance, 'moderate');
      expect(restored.facts, ['Paid on 15th and 30th']);
      expect(restored.updatedAt, t0);
    });

    test(
        'withAddedGoal trims, deduplicates case-insensitively, and updates timestamp',
        () {
      final base = AdvisorProfile(goals: const ['Save ₱100k'], updatedAt: t0);

      final updated = base.withAddedGoal('  Pay off BPI card  ', now: t1);
      expect(updated.goals, ['Save ₱100k', 'Pay off BPI card']);
      expect(updated.updatedAt, t1);
      expect(base.goals, ['Save ₱100k']); // immutable

      // Duplicate (case-insensitive) and blank are no-ops.
      expect(updated.withAddedGoal('save ₱100k', now: t1), same(updated));
      expect(updated.withAddedGoal('   ', now: t1), same(updated));
    });

    test(
        'withAddedFact trims, deduplicates case-insensitively, and updates timestamp',
        () {
      final base =
          AdvisorProfile(facts: const ['Freelance side income'], updatedAt: t0);

      final updated = base.withAddedFact(' Supports parents ₱5k/mo ', now: t1);
      expect(
          updated.facts, ['Freelance side income', 'Supports parents ₱5k/mo']);
      expect(updated.updatedAt, t1);

      expect(updated.withAddedFact('FREELANCE SIDE INCOME', now: t1),
          same(updated));
      expect(updated.withAddedFact('', now: t1), same(updated));
    });

    test('withRiskTolerance trims and ignores blank input', () {
      final base = AdvisorProfile(updatedAt: t0);

      final updated = base.withRiskTolerance('  conservative  ', now: t1);
      expect(updated.riskTolerance, 'conservative');
      expect(updated.updatedAt, t1);
      expect(updated.withRiskTolerance('   ', now: t1), same(updated));
    });
  });

  group('AiCoachContext.financeSnapshotSummary viewed-month disambiguation',
      () {
    test('omits VIEWING MONTH IN UI when selectedMonth is null', () {
      final ctx = AiCoachContext(
        entryPoint: AiCoachEntryPoint.financeAdvisor,
        today: DateTime(2026, 11, 30),
        totalLiquidCash: 25000,
      );

      final s = ctx.financeSnapshotSummary();
      expect(s, startsWith('TODAY: Monday, 30 Nov 2026 (2026-11-30).'));
      expect(s, isNot(contains('VIEWING MONTH IN UI:')));
    });

    test('omits VIEWING MONTH IN UI when selectedMonth matches today YYYY-MM',
        () {
      final ctx = AiCoachContext(
        entryPoint: AiCoachEntryPoint.financeAdvisor,
        today: DateTime(2026, 8, 5),
        selectedMonth: '2026-08',
        totalLiquidCash: 25000,
      );

      final s = ctx.financeSnapshotSummary();
      expect(s, isNot(contains('VIEWING MONTH IN UI:')));
    });

    test(
        'emits VIEWING MONTH IN UI right after TODAY when selectedMonth differs',
        () {
      final ctx = AiCoachContext(
        entryPoint: AiCoachEntryPoint.financeAdvisor,
        today: DateTime(2026, 11, 30),
        selectedMonth: '2026-08',
        totalLiquidCash: 25000,
      );

      final lines = ctx.financeSnapshotSummary().split('\n');
      expect(lines[0], startsWith('TODAY: Monday, 30 Nov 2026 (2026-11-30).'));
      expect(
        lines[1],
        'VIEWING MONTH IN UI: 2026-08. Note: the user is currently browsing '
        '2026-08 in Treasury, while real today is 2026-11-30. Clarify which '
        'month they mean if "this month" is ambiguous.',
      );
      expect(lines[2], 'Total liquid cash: ₱25,000');
    });
  });

  group('AiCoachContext.toPromptSummary', () {
    test('preserves compact output when optional health fields are null', () {
      const ctx = AiCoachContext(
        entryPoint: AiCoachEntryPoint.general,
        playerLevel: 4,
        playerXp: 120,
        playerHp: 90,
        fastingStreak: 3,
      );

      expect(
        ctx.toPromptSummary(),
        '=== Player Status ===\n'
        'Level 4 | XP 120 | HP 90\n'
        'Fasting streak: 3 days\n'
        'Not currently fasting.',
      );
    });

    test(
        'includes macro goals, TDEE, weight, meals, quests, steps, and insight',
        () {
      const ctx = AiCoachContext(
        entryPoint: AiCoachEntryPoint.nutrition,
        isFasting: true,
        elapsedFastMinutes: 905,
        fastingGoalHours: 16,
        fastingStreak: 12,
        playerLevel: 8,
        playerXp: 450,
        playerHp: 100,
        todayCalories: 1520,
        calorieGoal: 2100,
        todayProtein: 118.4,
        todayCarbs: 140.0,
        todayFat: 48.2,
        proteinGoal: 155,
        carbsGoal: 210,
        fatGoal: 65,
        tdeeCalories: 2400,
        latestWeightKg: 70.6,
        todayMealsSummary: 'Tinolang manok + rice (540 kcal)',
        questsSummary: '3/4 completed',
        todaySteps: 9250,
        latestInsight: 'Consistent 16h fasts improved morning energy.',
        monthBudget: 25000,
        monthSpent: 12400,
        selectedMonth: '2026-11',
      );

      final summary = ctx.toPromptSummary();
      expect(summary, contains('Currently fasting: 15h 5m / 16h goal'));
      expect(summary, contains('Latest weight: 70.6 kg'));
      expect(summary, contains("Today's steps: 9250"));
      expect(summary, contains('Quests: 3/4 completed'));
      expect(
          summary,
          contains(
              'Latest insight: Consistent 16h fasts improved morning energy.'));
      expect(summary, contains('Calories: 1520 / 2100 kcal'));
      expect(summary, contains('Protein: 118.4g / 155g'));
      expect(summary, contains('Carbs: 140.0g / 210g'));
      expect(summary, contains('Fat: 48.2g / 65g'));
      expect(summary, contains('Estimated TDEE: 2400 kcal'));
      expect(
          summary, contains('Meals today: Tinolang manok + rice (540 kcal)'));
      expect(summary, contains('=== Finance (current month) ==='));
      expect(summary, contains('Budget: ₱25,000 | Spent: ₱12,400'));
      expect(summary, contains('Viewing month in UI: 2026-11'));
    });
  });

  group('CloudAiCoachService.respondPayload', () {
    test('includes isThinking and rich context fields when non-null', () {
      const ctx = AiCoachContext(
        entryPoint: AiCoachEntryPoint.fasting,
        isFasting: true,
        elapsedFastMinutes: 600,
        fastingGoalHours: 16,
        proteinGoal: 140,
        carbsGoal: 180,
        fatGoal: 60,
        tdeeCalories: 2200,
        latestWeightKg: 68.5,
        todayMealsSummary: 'Oats + whey (380 kcal)',
        questsSummary: '1/3 done',
        todaySteps: 6100,
        latestInsight: 'Streak at 5 days.',
        selectedMonth: '2026-09',
      );

      final payload = CloudAiCoachService.respondPayload(
        messages: [AiChatMessage.user('Can I break my fast soon?')],
        context: ctx,
        isThinking: true,
      );

      expect(payload['isThinking'], isTrue);
      final jsonCtx = payload['context']! as Map<String, dynamic>;
      expect(jsonCtx['entryPoint'], 'fasting');
      expect(jsonCtx['proteinGoal'], 140);
      expect(jsonCtx['carbsGoal'], 180);
      expect(jsonCtx['fatGoal'], 60);
      expect(jsonCtx['tdeeCalories'], 2200);
      expect(jsonCtx['latestWeightKg'], 68.5);
      expect(jsonCtx['todayMealsSummary'], 'Oats + whey (380 kcal)');
      expect(jsonCtx['questsSummary'], '1/3 done');
      expect(jsonCtx['todaySteps'], 6100);
      expect(jsonCtx['latestInsight'], 'Streak at 5 days.');
      expect(jsonCtx['selectedMonth'], '2026-09');
    });

    test('omits unset nullable fields and defaults isThinking to false', () {
      const ctx = AiCoachContext(entryPoint: AiCoachEntryPoint.general);
      final payload = CloudAiCoachService.respondPayload(
        messages: [AiChatMessage.user('Hi')],
        context: ctx,
      );

      expect(payload['isThinking'], isFalse);
      final jsonCtx = payload['context']! as Map<String, dynamic>;
      expect(jsonCtx.containsKey('selectedMonth'), isFalse);
      expect(jsonCtx.containsKey('proteinGoal'), isFalse);
      expect(jsonCtx.containsKey('tdeeCalories'), isFalse);
      expect(jsonCtx.containsKey('latestWeightKg'), isFalse);
      expect(jsonCtx.containsKey('todayMealsSummary'), isFalse);
      expect(jsonCtx.containsKey('questsSummary'), isFalse);
      expect(jsonCtx.containsKey('todaySteps'), isFalse);
      expect(jsonCtx.containsKey('latestInsight'), isFalse);
    });
  });
}
