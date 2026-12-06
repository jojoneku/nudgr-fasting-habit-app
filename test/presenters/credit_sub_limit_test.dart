import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/installment.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/models/notification_preferences.dart';
import 'package:intermittent_fasting/models/user_stats.dart';
import 'package:intermittent_fasting/presenters/bills_receivables_presenter.dart';
import 'package:intermittent_fasting/presenters/installment_presenter.dart';
import 'package:intermittent_fasting/presenters/ledger_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_dashboard_presenter.dart';
import 'package:intermittent_fasting/utils/credit_cycle.dart';
import 'package:intermittent_fasting/utils/finance_format.dart';
import '../mocks.mocks.dart';

/// A credit SUB-LIMIT: a second limit on the same physical card, as BPI's
/// installment-only "Madness" limit. Its plans hold their unbilled months
/// against the sub-limit's own limit, but each month is billed on the card's
/// statement — the bank sends one bill.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockStorageService storage;
  late MockStatsPresenter stats;
  late MockNotificationService notifications;
  late LedgerPresenter ledger;
  late InstallmentPresenter installments;
  late BillsReceivablesPresenter bills;

  late List<FinancialAccount> accountsState;
  late List<TransactionRecord> txnState;
  late List<Installment> planState;
  late List<Bill> billState;

  final today = DateTime(2026, 12, 16, 10);

  final shopping = FinanceCategory(
    id: 'cat-shop',
    name: 'Shopping',
    colorHex: '#3366FF',
    icon: 'bag',
    type: CategoryType.expense,
  );

  // The regular limit: closes the 15th, due the 5th of the next month.
  final bpi = FinancialAccount(
    id: 'bpi',
    name: 'BPI CC',
    category: AccountCategory.creditCard,
    balance: 1000,
    creditLimit: 75000,
    statementDay: 15,
    paymentDueDay: 5,
    colorHex: '#B11116',
    icon: 'creditCard',
  );

  // The Madness limit: its own ₱75,000, billed with the BPI card. The stale
  // statement day it kept from when it billed on its own is ignored.
  final madness = FinancialAccount(
    id: 'madness',
    name: 'Madness (BPI)',
    category: AccountCategory.creditCard,
    balance: 0,
    creditLimit: 75000,
    statementDay: 15,
    paymentDueDay: 4,
    billedWithAccountId: 'bpi',
    colorHex: '#B11116',
    icon: 'creditCard',
  );

  final bank = FinancialAccount(
    id: 'bank',
    name: 'BPI Savings',
    category: AccountCategory.bank,
    balance: 50000,
    colorHex: '#123456',
    icon: 'bank',
  );

  // Bought Dec 1, inside the cycle closing Dec 15 (due Jan 5): six months
  // from January.
  final phone = Installment(
    id: 'phone',
    name: 'Phone',
    accountId: 'madness',
    totalAmount: 11998.98,
    monthlyAmount: 1999.83,
    totalMonths: 6,
    startMonth: '2027-01',
    purchaseDate: DateTime(2026, 12, 1),
    categoryId: 'cat-shop',
  );

  TransactionRecord charge(String id, double amount, DateTime on) =>
      TransactionRecord(
        id: id,
        date: on,
        accountId: 'bpi',
        categoryId: 'cat-shop',
        amount: amount,
        type: TransactionType.outflow,
        description: id,
        month: toMonthKey(on),
      );

  FinancialAccount acct(String id) =>
      ledger.accounts.firstWhere((a) => a.id == id);

  List<Bill> statementsOf(String accountId) => bills.allBills
      .where((b) => b.isAutoStatement && b.accountId == accountId)
      .toList();

  Future<void> loadAll() async {
    ledger = LedgerPresenter(storage, stats);
    installments = InstallmentPresenter(storage, ledger, stats);
    bills = BillsReceivablesPresenter(
      storage,
      ledger,
      stats,
      notifications: notifications,
      installments: installments,
      clock: () => today,
    );
    await ledger.load();
    await installments.load();
    await bills.load();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    storage = MockStorageService();
    stats = MockStatsPresenter();
    notifications = MockNotificationService();

    accountsState = [bpi, madness, bank];
    // ₱1,000 spent on the regular limit in the cycle closing Dec 15.
    txnState = [charge('dinner', 1000, DateTime(2026, 12, 3))];
    planState = [phone];
    billState = [];

    when(storage.loadAccounts()).thenAnswer((_) async => accountsState);
    when(storage.saveAccounts(any)).thenAnswer((inv) async {
      accountsState =
          List<FinancialAccount>.from(inv.positionalArguments.first as List);
    });
    when(storage.loadFinanceCategories()).thenAnswer((_) async => [shopping]);
    when(storage.saveFinanceCategories(any)).thenAnswer((_) async {});
    when(storage.loadTransactions()).thenAnswer((_) async => txnState);
    when(storage.saveTransactions(any)).thenAnswer((inv) async {
      txnState =
          List<TransactionRecord>.from(inv.positionalArguments.first as List);
    });
    when(storage.loadInstallments()).thenAnswer((_) async => planState);
    when(storage.saveInstallments(any)).thenAnswer((inv) async {
      planState = List<Installment>.from(inv.positionalArguments.first as List);
    });
    when(storage.loadBills()).thenAnswer((_) async => billState);
    when(storage.saveBills(any)).thenAnswer((inv) async {
      billState = List<Bill>.from(inv.positionalArguments.first as List);
    });
    when(storage.loadReceivables()).thenAnswer((_) async => []);
    when(storage.saveReceivables(any)).thenAnswer((_) async {});
    when(storage.loadBudgetedExpenses()).thenAnswer((_) async => []);
    when(storage.loadBudgets()).thenAnswer((_) async => []);
    when(storage.loadMonthlySummaries()).thenAnswer((_) async => []);
    when(storage.saveMonthlySummaries(any)).thenAnswer((_) async {});
    when(storage.loadFinanceDictionary()).thenAnswer((_) async => []);
    when(storage.loadAwardedXpKeys()).thenAnswer((_) async => <String>{});
    when(storage.saveAwardedXpKeys(any)).thenAnswer((_) async {});
    when(storage.loadNotificationPreferences())
        .thenAnswer((_) async => NotificationPreferences.defaults());
    when(storage.loadDismissedStatementKeys())
        .thenAnswer((_) async => <String>{});
    when(storage.saveDismissedStatementKeys(any)).thenAnswer((_) async {});
    when(stats.addXp(any)).thenAnswer((_) async {});
    when(stats.awardStat(any)).thenAnswer((_) async {});
    when(stats.stats).thenReturn(UserStats.initial());
  });

  group('the model', () {
    test('a sub-limit has no billing cycle of its own', () {
      expect(madness.isSubLimit, isTrue);
      expect(madness.hasBillingCycle, isFalse);
      expect(madness.cycleClosingIn(2026, 12), isNull);
      expect(bpi.isSubLimit, isFalse);
      expect(bpi.hasBillingCycle, isTrue);
    });

    test('billingAccountOf finds the card, or falls back to itself', () {
      expect(billingAccountOf(madness, [bpi, madness]).id, 'bpi');
      expect(billingAccountOf(bpi, [bpi, madness]).id, 'bpi');
      // Its card is gone: nothing to bill on, so the sub-limit itself.
      expect(billingAccountOf(madness, [madness]).id, 'madness');
    });

    test('survives a JSON round trip, and copyWith can clear it', () {
      final back = FinancialAccount.fromJson(madness.toJson());
      expect(back.billedWithAccountId, 'bpi');
      expect(bpi.toJson().containsKey('billedWithAccountId'), isFalse);
      expect(madness.copyWith(billedWithAccountId: null).isSubLimit, isFalse);
      expect(madness.copyWith(name: 'x').billedWithAccountId, 'bpi');
    });
  });

  group('billing', () {
    test('its months are billed on the card statement, not its own', () async {
      await loadAll();

      final posted = ledger.allTransactions
          .where((t) => t.installmentId == 'phone' && !t.isInstallment)
          .toList();
      expect(posted, hasLength(1));
      expect(posted.single.accountId, 'bpi');
      expect(posted.single.date, DateTime(2026, 12, 15));

      // One bill from the bank: the regular spend plus the Madness month.
      final card = statementsOf('bpi');
      expect(card, hasLength(1));
      expect(card.single.month, '2027-01');
      expect(card.single.amount, closeTo(2999.83, 0.005));
      expect(statementsOf('madness'), isEmpty);

      expect(acct('madness').balance, 0);
      expect(acct('bpi').balance, closeTo(2999.83, 0.005));
    });

    test('its unbilled months use its own limit, not the card', () async {
      await loadAll();

      final m = acct('madness');
      expect(m.unbilledInstallments, closeTo(5 * 1999.83, 0.005));
      expect(m.availableCredit, closeTo(75000 - 5 * 1999.83, 0.005));

      final card = acct('bpi');
      expect(card.unbilledInstallments, 0);
      // Only the months already billed sit on the regular limit.
      expect(card.availableCredit, closeTo(75000 - 2999.83, 0.005));
    });

    test('an open statement it made on its own is swept; a paid one stays',
        () async {
      billState = [
        Bill(
          id: 'old-paid',
          name: 'Madness statement',
          billType: BillType.creditCard,
          amount: 1999.83,
          dueDay: 4,
          month: '2026-11',
          categoryId: 'cat-shop',
          accountId: 'madness',
          isPaid: true,
          paidAmount: 1999.83,
          paymentNote: Bill.autoStatementNote,
        ),
        Bill(
          id: 'stray-open',
          name: 'Madness statement',
          billType: BillType.creditCard,
          amount: 1999.83,
          dueDay: 4,
          month: '2026-12',
          categoryId: 'cat-shop',
          accountId: 'madness',
          paymentNote: Bill.autoStatementNote,
        ),
      ];
      await loadAll();

      expect(statementsOf('madness').map((b) => b.id), ['old-paid']);
    });

    test('the installment row links to the card statement', () async {
      await loadAll();

      expect(installments.billsOnStatement(phone), isTrue);
      expect(installments.canMarkPaid(phone), isFalse);
      final status = bills.installmentStatementStatus(phone);
      expect(status, isNotNull);
    });

    test('a new plan on it starts on the card cycle', () async {
      await loadAll();

      // Dec 20 is after the Dec 15 close: the Jan 15 statement, due Feb 5.
      expect(
        installments.suggestedStartMonth(
            accountId: 'madness', purchaseDate: DateTime(2026, 12, 20)),
        '2027-02',
      );
      expect(
        installments.cycleHint(
            accountId: 'madness', purchaseDate: DateTime(2026, 12, 20)),
        contains('Jan 15 statement'),
      );
    });
  });

  group('display', () {
    test('the credit line says where it is billed', () async {
      await loadAll();

      expect(bills.creditLineSubtitle(acct('madness')),
          contains('billed with BPI CC'));
      expect(bills.creditLineSubtitle(acct('madness')),
          isNot(contains('statement')));
    });

    test('the dashboard cycle note names the card instead of warning',
        () async {
      await loadAll();
      final dashboard =
          TreasuryDashboardPresenter(storage, ledger, null, bills, () => today);
      await dashboard.load();

      final note = dashboard.creditCycleNote(acct('madness'));
      expect(note?.warning, isFalse);
      expect(note?.label, 'Installments billed on the BPI CC statement');
    });

    test('the Bills-with picker offers only cards with their own statement',
        () async {
      await loadAll();
      final dashboard =
          TreasuryDashboardPresenter(storage, ledger, null, bills, () => today);
      await dashboard.load();

      // Editing Madness: BPI only (not itself, not the bank).
      expect(dashboard.billedWithOptions(accountId: 'madness').map((a) => a.id),
          ['bpi']);
      // Editing BPI: it already has a sub-limit, so it cannot become one.
      expect(dashboard.billedWithOptions(accountId: 'bpi'), isEmpty);
      // A new account: BPI.
      expect(dashboard.billedWithOptions().map((a) => a.id), ['bpi']);
    });
  });
}
