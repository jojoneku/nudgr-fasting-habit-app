import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:intermittent_fasting/models/fasting_log.dart';
import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/presenters/treasury_dashboard_presenter.dart';
import 'package:intermittent_fasting/utils/hub_hero_slots.dart';
import 'package:intermittent_fasting/views/app_theme.dart';
import 'package:intermittent_fasting/views/widgets/hub/finance/finance_hub_cards.dart';
import 'package:intermittent_fasting/views/widgets/hub/hub_rings_hero.dart';
import 'package:intermittent_fasting/views/widgets/hub/treasury_hub_card.dart';

import '../mocks.mocks.dart';

/// Renders the redesigned Hub widgets under the app's real dark + light themes
/// and asserts they lay out without exceptions or RenderFlex overflow — the
/// automated equivalent of the both-themes browser-preview check.
void main() {
  Future<void> pumpBothThemes(
    WidgetTester tester,
    Widget child, {
    Size surface = const Size(400, 800),
  }) async {
    await tester.binding.setSurfaceSize(surface);
    for (final theme in [buildDarkTheme(), buildLightTheme()]) {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  }

  group('HubRingsHero renders in both themes', () {
    testWidgets('fast active + food over-goal + move idle', (tester) async {
      final fasting = MockFastingPresenter();
      final nutrition = MockNutritionPresenter();
      final settings = MockSettingsPresenter();
      when(fasting.isFasting).thenReturn(true);
      when(fasting.elapsedSeconds).thenReturn(8 * 3600);
      when(fasting.targetSeconds).thenReturn(16 * 3600);
      when(fasting.isOvertime).thenReturn(false);
      when(fasting.history).thenReturn(<FastingLog>[]);
      when(nutrition.todayCalories).thenReturn(2312);
      when(nutrition.effectiveGoal).thenReturn(2000);
      when(settings.heroSlots).thenReturn(
          const [HubHeroSlot.fast, HubHeroSlot.food, HubHeroSlot.move]);

      await pumpBothThemes(
        tester,
        HubRingsHero(
            fasting: fasting, nutrition: nutrition, settings: settings),
      );
    });

    testWidgets('macro-split slot + food active', (tester) async {
      final fasting = MockFastingPresenter();
      final nutrition = MockNutritionPresenter();
      final settings = MockSettingsPresenter();
      when(fasting.isFasting).thenReturn(false);
      when(fasting.history).thenReturn(<FastingLog>[]);
      when(nutrition.todayCalories).thenReturn(1200);
      when(nutrition.effectiveGoal).thenReturn(2000);
      when(nutrition.todayProtein).thenReturn(128);
      when(nutrition.todayCarbs).thenReturn(210);
      when(nutrition.todayFat).thenReturn(62);
      when(settings.heroSlots).thenReturn(
          const [HubHeroSlot.macros, HubHeroSlot.food, HubHeroSlot.move]);

      await pumpBothThemes(
        tester,
        HubRingsHero(
            fasting: fasting, nutrition: nutrition, settings: settings),
      );
    });
  });

  group('TreasuryHubCard renders in both themes', () {
    testWidgets('hero + cashflow + bill countdown', (tester) async {
      final treasury = MockTreasuryDashboardPresenter();
      final bills = MockBillsReceivablesPresenter();
      final bill = Bill(
        id: 'b1',
        name: 'Meralco',
        billType: BillType.utility,
        amount: 3200,
        dueDay: 20,
        month: '2026-07',
        categoryId: 'c1',
        accountId: 'a1',
      );
      when(treasury.hasBillImminent).thenReturn(true);
      when(treasury.forecastedNetBalance).thenReturn(19855);
      when(treasury.netWorth).thenReturn(50000);
      when(treasury.monthTotalInflow).thenReturn(68000);
      when(treasury.monthTotalOutflow).thenReturn(41000);
      when(treasury.savingsRate).thenReturn(0.39);
      when(treasury.upcomingBills).thenReturn([bill]);
      when(treasury.isBillOverdue(any)).thenReturn(false);
      when(bills.accounts).thenReturn([
        FinancialAccount(
          id: 'a1',
          name: 'BPI',
          category: AccountCategory.bank,
          balance: 10000,
          colorHex: '#2E7DFF',
          icon: 'bank',
        ),
      ]);

      await pumpBothThemes(
        tester,
        TreasuryHubCard(treasury: treasury, bills: bills, onNavigate: () {}),
      );
    });
  });

  group('Finance Hub widget suite renders in both themes', () {
    testWidgets('expanded & compact finance cards layout cleanly at 360dp',
        (tester) async {
      final treasury = MockTreasuryDashboardPresenter();
      final bills = MockBillsReceivablesPresenter();
      final now = DateTime(2026, 7, 15);
      final bank = FinancialAccount(
        id: 'a1',
        name: 'BPI Savings',
        category: AccountCategory.bank,
        balance: 45000,
        colorHex: '#2E7DFF',
        icon: 'bank',
      );
      final card = FinancialAccount(
        id: 'c1',
        name: 'BPI Rewards',
        category: AccountCategory.creditCard,
        balance: -12000,
        creditLimit: 50000,
        colorHex: '#E04848',
        icon: 'card',
      );
      final goal = FinancialAccount(
        id: 'g1',
        name: 'Emergency Fund',
        category: AccountCategory.goal,
        balance: 30000,
        goalTarget: 100000,
        colorHex: '#34C759',
        icon: 'savings',
      );
      final bill = Bill(
        id: 'b1',
        name: 'Internet',
        billType: BillType.utility,
        amount: 1699,
        dueDay: 20,
        month: '2026-07',
        categoryId: 'cat1',
        accountId: 'a1',
      );
      final cat = FinanceCategory(
        id: 'cat1',
        name: 'Food',
        type: CategoryType.expense,
        icon: 'restaurant',
        colorHex: '#26C6DA',
      );
      final txn = TransactionRecord(
        id: 't1',
        date: now,
        accountId: 'a1',
        categoryId: 'cat1',
        amount: 350,
        type: TransactionType.outflow,
        description: 'Lunch',
        month: '2026-07',
      );

      when(treasury.netWorth).thenReturn(63000);
      when(treasury.netWorthMonthDelta).thenReturn(4500);
      when(treasury.netWorthMonthDeltaPct).thenReturn(0.076);
      when(treasury.monthNetCashFlowCompactLabel).thenReturn('↑ ₱12k');
      when(treasury.monthNetCashFlowNegative).thenReturn(false);
      when(treasury.totalAssetsCompactLabel).thenReturn('₱75k');
      when(treasury.netWorthTrend()).thenReturn([
        (month: '2026-06', label: 'Jun', value: 58500.0),
        (month: '2026-07', label: 'Jul', value: 63000.0),
      ]);
      when(treasury.spendingSummary(SpendRange.last7))
          .thenReturn(SpendingRangeSummary(
        days: [
          DailySpend(now.subtract(const Duration(days: 1)), 500),
          DailySpend(now, 1200),
        ],
        peak: 1200,
        peakDay: now,
        avgDaily: 850,
        total: 1700,
      ));
      when(treasury.categorySpendThisMonth).thenReturn([(cat, 4200.0)]);
      when(treasury.categorySpendThisMonthTotal).thenReturn(4200.0);
      when(treasury.hasBudget).thenReturn(true);
      when(treasury.budgetHealthExpenseTotal).thenReturn(
        BudgetHealthRow.of(
          id: 'total',
          name: 'Total',
          allocated: 20000,
          spent: 12000,
          isSavings: false,
        ),
      );
      when(treasury.budgetHealthRows(includeSavings: false)).thenReturn([
        BudgetHealthRow.of(
          id: 'living',
          name: 'Living',
          allocated: 12000,
          spent: 8000,
          isSavings: false,
        ),
      ]);
      when(treasury.upcomingBills).thenReturn([bill]);
      when(treasury.upcomingBillsTotal).thenReturn(1699);
      when(treasury.hasBillImminent).thenReturn(false);
      when(treasury.hasOverdueBills).thenReturn(false);
      when(treasury.isBillOverdue(bill)).thenReturn(false);
      when(treasury.liquidAccounts).thenReturn([bank]);
      when(treasury.totalLiquidCash).thenReturn(45000);
      when(treasury.dashboardAccountSublines).thenReturn({'a1': 'Bank'});
      when(treasury.overdrawnAccountIds).thenReturn({});
      when(treasury.yoursByAccountId).thenReturn({'a1': 45000});
      when(treasury.creditAccounts).thenReturn([card]);
      when(treasury.totalCreditOwed).thenReturn(12000);
      when(treasury.totalCreditAvailable).thenReturn(38000);
      when(treasury.creditSummaryLabel).thenReturn('Owe ₱12k · ₱38k available');
      when(treasury.creditAvailableLabel(card))
          .thenReturn('₱38k of ₱50k available');
      when(treasury.creditNearLimit(card)).thenReturn(false);
      when(treasury.canPayCredit(card)).thenReturn(true);
      when(treasury.creditDueInfo(card))
          .thenReturn((label: 'Due in 5d', imminent: false));
      when(treasury.monthEndOutlook).thenReturn(const MonthEndOutlook(
        liquidNow: 45000,
        toReceive: 0,
        upcomingBills: 1699,
        setAsidesDue: 0,
        budgetLeft: 8000,
        projected: 35301,
      ));
      when(treasury.nextMonthForecast).thenReturn(const NextMonthForecast(
        month: '2026-08',
        fromMonth: '2026-07',
        startingCash: 35301,
        toReceive: 30000,
        bills: 1699,
        installments: 0,
        setAsides: 0,
        budget: 20000,
        budgetCarriedForward: true,
      ));
      when(treasury.goalAndSavingsAccounts).thenReturn([goal]);
      when(treasury.recentTransactions(limit: 4)).thenReturn([txn]);
      when(treasury.categoryById('cat1')).thenReturn(cat);
      when(treasury.accountById('a1')).thenReturn(bank);
      when(bills.accounts).thenReturn([bank]);

      final cards = Column(
        children: [
          NetWorthHubCard(treasury: treasury, onNavigate: () {}),
          SpendingPulseHubCard(treasury: treasury, onNavigate: () {}),
          CategoryBreakdownHubCard(treasury: treasury, onNavigate: () {}),
          BudgetHealthHubCard(treasury: treasury, onNavigate: () {}),
          UpcomingBillsHubCard(
              treasury: treasury, bills: bills, onNavigate: () {}),
          AccountsHubCard(treasury: treasury, onNavigate: () {}),
          CreditCardsHubCard(
              treasury: treasury, bills: bills, onNavigate: () {}),
          CashOutlookHubCard(treasury: treasury, onNavigate: () {}),
          GoalsSavingsHubCard(treasury: treasury, onNavigate: () {}),
          RecentActivityHubCard(
              treasury: treasury, onNavigate: () {}, onAddTransaction: () {}),
          // Compact mode spot checks
          NetWorthHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
          SpendingPulseHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
          CategoryBreakdownHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
          BudgetHealthHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
          UpcomingBillsHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
          AccountsHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
          CreditCardsHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
          CashOutlookHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
          GoalsSavingsHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
          RecentActivityHubCard(
              treasury: treasury, onNavigate: () {}, isCompact: true),
        ],
      );

      await pumpBothThemes(tester, cards, surface: const Size(360, 800));
    });
  });
}
