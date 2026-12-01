import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/budgeted_expense.dart';
import 'package:intermittent_fasting/models/finance/receivable.dart';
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
}
