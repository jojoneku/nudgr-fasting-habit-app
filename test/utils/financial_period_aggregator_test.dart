import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/ai_financial_analysis.dart';
import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/budget.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/utils/financial_analysis_prompt.dart';
import 'package:intermittent_fasting/utils/financial_period_aggregator.dart';

void main() {
  final food = FinanceCategory(
    id: 'food',
    name: 'Food',
    type: CategoryType.expense,
    icon: 'food',
    colorHex: '#FF9800',
  );
  final salary = FinanceCategory(
    id: 'salary',
    name: 'Salary',
    type: CategoryType.income,
    icon: 'cash',
    colorHex: '#4CAF50',
  );
  final reimbCat = FinanceCategory(
    id: 'reimb',
    name: 'Reimbursement',
    type: CategoryType.income,
    icon: 'undo',
    colorHex: '#607D8B',
    excludeFromTotals: true,
  );
  final cats = [food, salary, reimbCat];

  final checking = FinancialAccount(
    id: 'bank',
    name: 'Main Bank',
    category: AccountCategory.bank,
    balance: 20000,
    colorHex: '#2196F3',
    icon: 'bank',
  );
  final savings = FinancialAccount(
    id: 'sav',
    name: 'Emergency Fund',
    category: AccountCategory.savings,
    balance: 50000,
    colorHex: '#4CAF50',
    icon: 'piggy-bank',
  );
  final card = FinancialAccount(
    id: 'cc',
    name: 'Visa Card',
    category: AccountCategory.creditCard,
    balance: 15000,
    creditLimit: 50000,
    colorHex: '#E91E63',
    icon: 'credit-card',
  );
  final accounts = [checking, savings, card];

  TransactionRecord tx({
    required String id,
    required DateTime date,
    required double amount,
    required TransactionType type,
    required String categoryId,
    String accountId = 'bank',
    String desc = 'Store',
    String? transferGroupId,
    bool reimbursable = false,
    bool isInstallment = false,
  }) =>
      TransactionRecord(
        id: id,
        date: date,
        accountId: accountId,
        categoryId: categoryId,
        amount: amount,
        type: type,
        description: desc,
        month: '${date.year}-${date.month.toString().padLeft(2, '0')}',
        transferGroupId: transferGroupId,
        reimbursable: reimbursable,
        isInstallment: isInstallment,
      );

  group('cadencesDueOn', () {
    test('normal Tuesday → daily only', () {
      final tues = DateTime(2027, 1, 5);
      expect(FinancialPeriodAggregator.cadencesDueOn(tues),
          [SummaryCadence.daily]);
    });

    test('Monday → weekly and daily (highest first)', () {
      final mon = DateTime(2027, 1, 4);
      expect(FinancialPeriodAggregator.cadencesDueOn(mon),
          [SummaryCadence.weekly, SummaryCadence.daily]);
    });

    test('1st of month (not quarter, not Monday) → monthly + daily', () {
      final feb1 = DateTime(2027, 2, 1); // Monday in 2027
      expect(FinancialPeriodAggregator.cadencesDueOn(feb1), [
        SummaryCadence.monthly,
        SummaryCadence.weekly,
        SummaryCadence.daily,
      ]);
    });

    test('April 1 → quarterly + monthly + daily', () {
      final apr1 = DateTime(2027, 4, 1); // Thursday
      expect(FinancialPeriodAggregator.cadencesDueOn(apr1), [
        SummaryCadence.quarterly,
        SummaryCadence.monthly,
        SummaryCadence.daily,
      ]);
    });

    test('Jan 1 → yearly + quarterly + monthly + daily', () {
      final jan1 = DateTime(2027, 1, 1); // Friday
      expect(FinancialPeriodAggregator.cadencesDueOn(jan1), [
        SummaryCadence.yearly,
        SummaryCadence.quarterly,
        SummaryCadence.monthly,
        SummaryCadence.daily,
      ]);
    });
  });

  group('completedPeriodFor', () {
    test('computes yesterday / prior week / prior month / prior quarter / year',
        () {
      final jan4 = DateTime(2027, 1, 4); // Monday
      final daily = FinancialPeriodAggregator.completedPeriodFor(
          SummaryCadence.daily, jan4);
      expect(daily.periodKey, '2027-01-03');

      final weekly = FinancialPeriodAggregator.completedPeriodFor(
          SummaryCadence.weekly, jan4);
      expect(weekly.start, DateTime(2026, 12, 28));
      expect(weekly.end, DateTime(2027, 1, 3));

      final monthly = FinancialPeriodAggregator.completedPeriodFor(
          SummaryCadence.monthly, DateTime(2027, 1, 1));
      expect(monthly.periodKey, '2026-12');

      final quarterly = FinancialPeriodAggregator.completedPeriodFor(
          SummaryCadence.quarterly, DateTime(2027, 1, 1));
      expect(quarterly.periodKey, '2026-Q4');

      final yearly = FinancialPeriodAggregator.completedPeriodFor(
          SummaryCadence.yearly, DateTime(2027, 1, 1));
      expect(yearly.periodKey, '2026');
    });
  });

  group('aggregate accounting rules', () {
    test('excludes transfers, reimbursables, installments, excludeFromTotals',
        () {
      final now = DateTime(2027, 1, 4);
      final w = FinancialPeriodAggregator.completedPeriodFor(
          SummaryCadence.weekly, now);
      final txns = [
        tx(
          id: '1',
          date: DateTime(2026, 12, 29),
          amount: 500,
          type: TransactionType.outflow,
          categoryId: 'food',
          desc: 'Jollibee',
        ),
        tx(
          id: '2',
          date: DateTime(2026, 12, 30),
          amount: 200,
          type: TransactionType.outflow,
          categoryId: 'food',
          desc: 'Coffee',
        ),
        // Excluded: internal transfer legs (savings pocket deposit counts as saved)
        tx(
          id: 't1',
          date: DateTime(2026, 12, 30),
          amount: 5000,
          type: TransactionType.outflow,
          categoryId: FinanceCategory.transferCategoryId,
          accountId: 'bank',
          transferGroupId: 'tg1',
        ),
        tx(
          id: 't2',
          date: DateTime(2026, 12, 30),
          amount: 5000,
          type: TransactionType.inflow,
          categoryId: FinanceCategory.transferCategoryId,
          accountId: 'sav',
          transferGroupId: 'tg1',
        ),
        // Excluded: reimbursable outflow
        tx(
          id: 'r1',
          date: DateTime(2026, 12, 31),
          amount: 1200,
          type: TransactionType.outflow,
          categoryId: 'food',
          reimbursable: true,
        ),
        // Excluded: installment initial purchase
        tx(
          id: 'i1',
          date: DateTime(2026, 12, 31),
          amount: 20000,
          type: TransactionType.outflow,
          categoryId: 'food',
          isInstallment: true,
        ),
        // Excluded: excludeFromTotals income
        tx(
          id: 'ex1',
          date: DateTime(2027, 1, 2),
          amount: 900,
          type: TransactionType.inflow,
          categoryId: 'reimb',
        ),
        // Real income
        tx(
          id: 'inc1',
          date: DateTime(2027, 1, 1),
          amount: 20000,
          type: TransactionType.inflow,
          categoryId: 'salary',
          desc: 'Payroll',
        ),
        // Prior week spending for delta comparison
        tx(
          id: 'p1',
          date: DateTime(2026, 12, 22),
          amount: 1000,
          type: TransactionType.outflow,
          categoryId: 'food',
        ),
      ];

      final facts = FinancialPeriodAggregator.aggregate(
        cadence: SummaryCadence.weekly,
        window: w,
        transactions: txns,
        categories: cats,
        accounts: accounts,
        budgets: [
          Budget(
            id: 'b1',
            categoryId: 'food',
            month: '2026-12',
            allocatedAmount: 500,
            group: 'living',
            budgetType: BudgetType.monthly,
          ),
        ],
        bills: [
          Bill(
            id: 'bill1',
            name: 'Internet',
            billType: BillType.utility,
            amount: 1500,
            dueDay: 6,
            month: '2027-01',
            categoryId: 'food',
          ),
        ],
        now: now,
      );

      expect(facts.totalSpent, 700);
      expect(facts.totalIncome, 20000);
      expect(facts.netCashFlow, 19300);
      expect(facts.savingsContribution, 5000);
      expect(facts.spendingTxCount, 2);
      expect(facts.incomeTxCount, 1);
      expect(facts.hasPriorPeriodData, isTrue);
      expect(facts.priorSpent, 1000);
      expect(facts.spentDeltaPct, closeTo(-30.0, 0.01));
      expect(facts.behaviorSignals.overBudgetCategories, ['Food']);
      expect(facts.behaviorSignals.upcomingBillsCount, 1);
      expect(facts.behaviorSignals.creditUtilizationPct, closeTo(30.0, 0.01));
      expect(facts.chartSeries.length, 7);

      // Verify compact prompt size stays safely inside Gemma 4 FP16 ceiling.
      final promptJson = jsonEncode(facts.toCompactPromptJson());
      final fullPrompt =
          '${FinancialAnalysisPrompt.systemInstruction}\n${FinancialAnalysisPrompt.userMessage(facts)}';
      expect(promptJson.length, lessThan(2200));
      expect(fullPrompt.length, lessThan(3200));
    });

    test('empty period marks isQuietPeriod = true', () {
      final now = DateTime(2027, 1, 4);
      final w = FinancialPeriodAggregator.completedPeriodFor(
          SummaryCadence.daily, now);
      final facts = FinancialPeriodAggregator.aggregate(
        cadence: SummaryCadence.daily,
        window: w,
        transactions: const [],
        categories: cats,
        accounts: accounts,
        budgets: const [],
        bills: const [],
        now: now,
      );
      expect(facts.isQuietPeriod, isTrue);
      expect(facts.totalSpent, 0);
      expect(facts.hasPriorPeriodData, isFalse);
    });
  });
}
