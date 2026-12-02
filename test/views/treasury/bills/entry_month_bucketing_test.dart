import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/budgeted_expense.dart';
import 'package:intermittent_fasting/models/finance/receivable.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/models/notification_preferences.dart';
import 'package:intermittent_fasting/models/user_stats.dart';
import 'package:intermittent_fasting/presenters/bills_receivables_presenter.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:intermittent_fasting/views/app_theme.dart';
import 'package:intermittent_fasting/views/treasury/bills/add_bill_sheet.dart';
import 'package:intermittent_fasting/views/treasury/bills/add_budgeted_expense_sheet.dart';
import 'package:intermittent_fasting/views/treasury/bills/add_receivable_sheet.dart';
import 'package:intermittent_fasting/views/web/design/web_theme.dart';
import 'package:intermittent_fasting/views/web/pages/bills/web_bills_forms_v2.dart';
import 'package:intermittent_fasting/views/web/web_keys.dart';

import '../../../mocks.mocks.dart';

void main() {
  const nov = '2026-11';
  const dec = '2026-12';

  late MockStorageService storage;
  late MockStatsPresenter stats;
  late MockNotificationService notifications;
  late LedgerPresenter ledger;
  late BillsReceivablesPresenter presenter;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    storage = MockStorageService();
    stats = MockStatsPresenter();
    notifications = MockNotificationService();

    when(notifications.cancelBillsReminder()).thenAnswer((_) async {});
    when(notifications.scheduleBillsReminder(any)).thenAnswer((_) async {});
    when(notifications.cancelBillReminder(any)).thenAnswer((_) async {});
    when(storage.loadNotificationPreferences())
        .thenAnswer((_) async => NotificationPreferences.defaults());
    when(storage.loadAccounts()).thenAnswer((_) async => []);
    when(storage.loadTransactions()).thenAnswer((_) async => []);
    when(storage.loadFinanceCategories()).thenAnswer((_) async => []);
    when(storage.saveFinanceCategories(any)).thenAnswer((_) async {});
    when(storage.loadFinanceDictionary()).thenAnswer((_) async => []);
    when(storage.loadBills()).thenAnswer((_) async => []);
    when(storage.loadReceivables()).thenAnswer((_) async => []);
    when(storage.loadInstallments()).thenAnswer((_) async => []);
    when(storage.loadBudgetedExpenses()).thenAnswer((_) async => []);
    when(storage.loadAwardedXpKeys()).thenAnswer((_) async => <String>{});
    when(storage.loadDismissedStatementKeys())
        .thenAnswer((_) async => <String>{});
    when(storage.saveAwardedXpKeys(any)).thenAnswer((_) async {});
    when(storage.saveBills(any)).thenAnswer((_) async {});
    when(storage.saveReceivables(any)).thenAnswer((_) async {});
    when(storage.saveBudgetedExpenses(any)).thenAnswer((_) async {});
    when(storage.saveAccounts(any)).thenAnswer((_) async {});
    when(storage.saveTransactions(any)).thenAnswer((_) async {});
    when(stats.addXp(any)).thenAnswer((_) async {});
    when(stats.stats).thenReturn(UserStats.initial());

    ledger = LedgerPresenter(storage, stats);
    presenter = BillsReceivablesPresenter(
      storage,
      ledger,
      stats,
      notifications: notifications,
      clock: () => DateTime(2026, 11, 30),
    );
  });

  Future<void> pumpMobileSheet(
    WidgetTester tester,
    Widget Function() sheetBuilder,
  ) async {
    await ledger.load();
    await presenter.load();
    await presenter.setMonth(nov);
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      theme: buildDarkTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => sheetBuilder(),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Advances Flutter's Material date picker one month forward and picks [day].
  Future<void> pickNextMonthDay(WidgetTester tester, String day) async {
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(day));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }

  group('Receivable / Reimbursement month bucketing', () {
    testWidgets(
        'creating a receivable in Nov with a Dec date files it in Dec and offers View toast',
        (tester) async {
      await pumpMobileSheet(
        tester,
        () => AddReceivableSheet(presenter: presenter),
      );

      await tester.enterText(
          find.byType(TextFormField).at(0), 'Year-end bonus');
      await tester.enterText(find.byType(TextFormField).at(1), '5000');

      await tester.tap(find.byKey(const ValueKey('receivable.expectedDate')));
      await tester.pumpAndSettle();
      await pickNextMonthDay(tester, '15');

      await tester.tap(find.text('Save receivable'));
      await tester.pumpAndSettle();

      // Stays on Nov, entry is filed in Dec rather than Nov.
      expect(presenter.selectedMonth, nov);
      expect(presenter.receivablesIn(nov), isEmpty);
      expect(presenter.receivablesIn(dec).single.name, 'Year-end bonus');
      expect(presenter.receivablesIn(dec).single.expectedDate,
          DateTime(2026, 12, 15));

      // Toast names the target month and lets the user jump there.
      expect(find.text('Receivable saved to December 2026'), findsOneWidget);
      await tester.tap(find.text('View'));
      await tester.pumpAndSettle();
      expect(presenter.selectedMonth, dec);
    });

    testWidgets(
        'editing a Nov receivable to a Dec date transfers it to Dec and clears sortIndex',
        (tester) async {
      final novRec = Receivable(
        id: 'r1',
        name: 'Client invoice',
        receivableType: ReceivableType.business,
        amount: 3200,
        expectedDate: DateTime(2026, 11, 25),
        month: nov,
        categoryId: '',
        sortIndex: 2,
      );
      when(storage.loadReceivables()).thenAnswer((_) async => [novRec]);

      await pumpMobileSheet(
        tester,
        () => AddReceivableSheet(presenter: presenter, existing: novRec),
      );

      await tester.tap(find.byKey(const ValueKey('receivable.expectedDate')));
      await tester.pumpAndSettle();
      await pickNextMonthDay(tester, '18');

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(presenter.receivablesIn(nov), isEmpty);
      final moved = presenter.receivablesIn(dec).single;
      expect(moved.id, 'r1');
      expect(moved.expectedDate, DateTime(2026, 12, 18));
      expect(moved.sortIndex, isNull,
          reason: 'manual rank from Nov must not carry into Dec');
    });

    testWidgets(
        'moving an ASAP reimbursement from Nov to Dec keeps expectedDate null and updates month',
        (tester) async {
      final asapReimb = Receivable(
        id: 'reimb1',
        name: 'Team lunch reimbursement',
        receivableType: ReceivableType.reimbursement,
        amount: 850,
        expectedDate: null,
        month: nov,
        categoryId: '',
      );
      when(storage.loadReceivables()).thenAnswer((_) async => [asapReimb]);

      await pumpMobileSheet(
        tester,
        () => AddReceivableSheet(presenter: presenter, existing: asapReimb),
      );

      // Existing ASAP state is preserved on open.
      expect(find.text('Show in month'.toUpperCase()), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('receivable.asapMonth')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dec'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(presenter.receivablesIn(nov), isEmpty);
      final moved = presenter.receivablesIn(dec).single;
      expect(moved.expectedDate, isNull);
      expect(moved.month, dec);
      expect(find.text('Receivable saved to December 2026'), findsOneWidget);
    });
  });

  group('Bill month bucketing', () {
    testWidgets(
        'moving a Nov bill due date to Dec transfers it to Dec without duplicating series copies',
        (tester) async {
      final novBill = Bill(
        id: 'b1',
        name: 'Internet',
        billType: BillType.utility,
        amount: 1699,
        dueDay: 20,
        month: nov,
        categoryId: '',
        isRecurring: true,
        recurrenceType: RecurrenceType.monthly,
        seriesId: 's_net',
      );
      final janBill = Bill(
        id: 'b2',
        name: 'Internet',
        billType: BillType.utility,
        amount: 1699,
        dueDay: 20,
        month: '2027-01',
        categoryId: '',
        isRecurring: true,
        recurrenceType: RecurrenceType.monthly,
        seriesId: 's_net',
      );
      when(storage.loadBills()).thenAnswer((_) async => [novBill, janBill]);

      await pumpMobileSheet(
        tester,
        () => AddBillSheet(presenter: presenter, existing: novBill),
      );

      await tester.tap(find.byKey(const ValueKey('bill.dueDate')));
      await tester.pumpAndSettle();
      await pickNextMonthDay(tester, '10');

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(presenter.billsIn(nov), isEmpty);
      final moved = presenter.billsIn(dec).single;
      expect(moved.id, 'b1');
      expect(moved.dueDay, 10);
      // Jan copy was untouched by the move.
      expect(presenter.billsIn('2027-01').single.dueDay, 20);
      expect(find.text('Bill saved to December 2026'), findsOneWidget);
    });
  });

  group('Set-aside month bucketing', () {
    testWidgets('editing a Nov set-aside to Dec moves it to Dec',
        (tester) async {
      final novSa = BudgetedExpense(
        id: 'sa1',
        name: 'Christmas gifts',
        budgetedType: SetAsideType.gift,
        month: nov,
        allocatedAmount: 4000,
        categoryId: '',
      );
      when(storage.loadBudgetedExpenses()).thenAnswer((_) async => [novSa]);

      await pumpMobileSheet(
        tester,
        () => AddBudgetedExpenseSheet(presenter: presenter, existing: novSa),
      );

      await tester.tap(find.byKey(const ValueKey('setAside.month')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dec'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(presenter.budgetedExpensesIn(nov), isEmpty);
      expect(presenter.budgetedExpensesIn(dec).single.name, 'Christmas gifts');
      expect(find.text('Set-aside saved to December 2026'), findsOneWidget);
    });
  });

  group('Web v2 dialogs month bucketing', () {
    Future<void> pumpWebLauncher(
      WidgetTester tester,
      void Function(BuildContext context) open,
    ) async {
      await ledger.load();
      await presenter.load();
      await presenter.setMonth(nov);
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        theme: buildWebDarkTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => open(context),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('web receivable ASAP month change moves entry to Dec',
        (tester) async {
      final novRec = Receivable(
        id: 'wr1',
        name: 'Office reimbursement',
        receivableType: ReceivableType.reimbursement,
        amount: 1500,
        expectedDate: null,
        month: nov,
        categoryId: '',
      );
      when(storage.loadReceivables()).thenAnswer((_) async => [novRec]);

      await pumpWebLauncher(
        tester,
        (ctx) => showWebReceivableDialog(ctx,
            presenter: presenter, existing: novRec),
      );

      await tester.tap(find.byKey(WebKeys.billsFormMonth));
      await tester.pumpAndSettle();
      await tester.tap(find.text('December 2026').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(WebKeys.billsDialogSubmit));
      await tester.pumpAndSettle();

      expect(presenter.receivablesIn(nov), isEmpty);
      expect(presenter.receivablesIn(dec).single.id, 'wr1');
      expect(presenter.receivablesIn(dec).single.expectedDate, isNull);
    });

    testWidgets('web set-aside Month dropdown moves entry to Dec',
        (tester) async {
      final novSa = BudgetedExpense(
        id: 'wsa1',
        name: 'Travel fund',
        budgetedType: SetAsideType.savings,
        month: nov,
        allocatedAmount: 2500,
        categoryId: '',
      );
      when(storage.loadBudgetedExpenses()).thenAnswer((_) async => [novSa]);

      await pumpWebLauncher(
        tester,
        (ctx) =>
            showWebSetAsideDialog(ctx, presenter: presenter, existing: novSa),
      );

      await tester.tap(find.byKey(WebKeys.billsFormMonth));
      await tester.pumpAndSettle();
      await tester.tap(find.text('December 2026').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(WebKeys.billsDialogSubmit));
      await tester.pumpAndSettle();

      expect(presenter.budgetedExpensesIn(nov), isEmpty);
      expect(presenter.budgetedExpensesIn(dec).single.id, 'wsa1');
    });
  });

  group('Review regressions', () {
    test(
        'one-off entries placed into an unvisited future month do not block recurring seeding',
        () async {
      when(storage.loadBills()).thenAnswer((_) async => [
            Bill(
              id: 'rent_nov',
              name: 'Rent',
              billType: BillType.other,
              amount: 12000,
              dueDay: 5,
              month: nov,
              categoryId: '',
              isRecurring: true,
            ),
          ]);
      when(storage.loadReceivables()).thenAnswer((_) async => [
            Receivable(
              id: 'sal_nov',
              name: 'Salary',
              receivableType: ReceivableType.salary,
              amount: 45000,
              expectedDate: DateTime(2026, 11, 15),
              month: nov,
              categoryId: '',
              isRecurring: true,
            ),
          ]);
      when(storage.loadBudgetedExpenses()).thenAnswer((_) async => [
            BudgetedExpense(
              id: 'ef_nov',
              name: 'Emergency fund',
              budgetedType: SetAsideType.savings,
              month: nov,
              allocatedAmount: 5000,
              categoryId: '',
              isRecurring: true,
            ),
          ]);

      await ledger.load();
      await presenter.load();
      await presenter.setMonth(nov);

      // Place one-off entries into Dec BEFORE ever visiting Dec.
      await presenter.addBill(Bill(
        id: 'repair_dec',
        name: 'Car repair',
        billType: BillType.other,
        amount: 3500,
        dueDay: 12,
        month: dec,
        categoryId: '',
      ));
      await presenter.addReceivable(Receivable(
        id: 'reimb_dec',
        name: 'Flight reimbursement',
        receivableType: ReceivableType.reimbursement,
        amount: 8000,
        expectedDate: null,
        month: dec,
        categoryId: '',
      ));
      await presenter.addBudgetedExpense(BudgetedExpense(
        id: 'gift_dec',
        name: 'Holiday gifts',
        budgetedType: SetAsideType.gift,
        month: dec,
        allocatedAmount: 4000,
        categoryId: '',
      ));

      // Opening Dec must still seed Rent, Salary, and Emergency fund alongside
      // the one-off December entries.
      await presenter.setMonth(dec);

      expect(
        presenter.billsIn(dec).map((b) => b.name).toSet(),
        equals({'Car repair', 'Rent'}),
      );
      expect(
        presenter.receivablesIn(dec).map((r) => r.name).toSet(),
        equals({'Flight reimbursement', 'Salary'}),
      );
      expect(
        presenter.budgetedExpensesIn(dec).map((e) => e.name).toSet(),
        equals({'Holiday gifts', 'Emergency fund'}),
      );
    });

    test(
        'moving or adding a recurring bill into an unvisited future month still seeds sibling recurring series',
        () async {
      final rentNov = Bill(
        id: 'rent_nov',
        name: 'Rent',
        billType: BillType.other,
        amount: 12000,
        dueDay: 5,
        month: nov,
        categoryId: '',
        isRecurring: true,
      );
      final netNov = Bill(
        id: 'net_nov',
        name: 'Internet',
        billType: BillType.utility,
        amount: 1699,
        dueDay: 20,
        month: nov,
        categoryId: '',
        isRecurring: true,
      );
      when(storage.loadBills()).thenAnswer((_) async => [rentNov, netNov]);

      await ledger.load();
      await presenter.load();
      await presenter.setMonth(nov);

      // Move Internet from Nov -> Dec before Dec is visited.
      await presenter.updateBill(netNov.copyWith(month: dec, dueDay: 10));
      await presenter.setMonth(dec);

      expect(
        presenter.billsIn(dec).map((b) => b.name).toList()..sort(),
        equals(['Internet', 'Rent']),
        reason:
            'moving Internet to Dec must neither drop Rent nor duplicate Internet',
      );
    });

    test(
        'syncing a reimbursable outflow in Ledger preserves an ASAP receivable moved to Dec',
        () async {
      final outflow = TransactionRecord(
        id: 'tx1',
        date: DateTime(2026, 11, 20),
        accountId: 'acc1',
        categoryId: 'cat1',
        amount: 1200,
        type: TransactionType.outflow,
        description: 'Client dinner',
        month: nov,
        reimbursable: true,
        owedBy: 'Acme',
        reimbursementReceivableId: 'rec1',
      );

      await ledger.load();
      await presenter.load();
      await presenter.setMonth(nov);

      await presenter.createReimbursementReceivable(outflow, null);
      expect(presenter.receivablesIn(nov).single.month, nov);

      // User moves the ASAP reimbursement to Dec in Bills.
      final created = presenter.receivablesIn(nov).single;
      await presenter.updateReceivable(created.copyWith(month: dec));
      expect(presenter.receivablesIn(dec).single.month, dec);

      // User later edits the outflow's amount in Ledger while leaving payback ASAP.
      await presenter.updateReimbursementReceivable(
        outflow.copyWith(amount: 1350),
        updateExpectedDate: true,
        expectedDate: null,
      );
      expect(presenter.receivablesIn(nov), isEmpty);
      expect(presenter.receivablesIn(dec).single.amount, 1350);

      // Conversely, setting a Dec date and later clearing it back to ASAP
      // returns the receivable to the outflow's month.
      await presenter.updateReimbursementReceivable(
        outflow.copyWith(amount: 1350),
        updateExpectedDate: true,
        expectedDate: DateTime(2026, 12, 22),
      );
      await presenter.updateReimbursementReceivable(
        outflow.copyWith(amount: 1350),
        updateExpectedDate: true,
        expectedDate: null,
      );
      expect(presenter.receivablesIn(nov).single.id, 'rec1');
    });

    testWidgets(
        'toggling ASAP on and off preserves day-of-month and pre-fix expectedDate month',
        (tester) async {
      // Pre-fix legacy record: expectedDate was set to Dec 18, while month stayed Nov.
      final legacy = Receivable(
        id: 'leg1',
        name: 'Legacy receivable',
        receivableType: ReceivableType.other,
        amount: 2000,
        expectedDate: DateTime(2026, 12, 18),
        month: nov,
        categoryId: '',
      );
      when(storage.loadReceivables()).thenAnswer((_) async => [legacy]);

      await pumpMobileSheet(
        tester,
        () => AddReceivableSheet(presenter: presenter, existing: legacy),
      );

      // Touch target meets the 44 px minimum (Rule 4).
      expect(
        tester.getSize(find.byKey(const ValueKey('receivable.asap'))).height,
        greaterThanOrEqualTo(44),
      );

      // Toggle ASAP on -> Show in month defaults to December 2026 (from expectedDate), not Nov!
      await tester.tap(find.byKey(const ValueKey('receivable.asap')));
      await tester.pumpAndSettle();
      expect(find.text('December 2026'), findsOneWidget);

      // Toggle ASAP back off -> restores Dec 18 rather than resetting to Dec 1.
      await tester.tap(find.byKey(const ValueKey('receivable.asap')));
      await tester.pumpAndSettle();
      expect(find.text('Dec 18, 2026'), findsOneWidget);
    });
  });
}
