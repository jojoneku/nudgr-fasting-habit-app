import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/finance/bill.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/receivable.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/presenters/treasury_dashboard_presenter.dart';
import 'package:intermittent_fasting/services/local_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final today = DateTime(2026, 12, 10);
  const monthKey = '2026-12';

  late LocalStorageService storage;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = LocalStorageService();
  });

  FinancialAccount cashAccount(double balance) => FinancialAccount(
        id: 'cash',
        name: 'GCash',
        category: AccountCategory.ewallet,
        balance: balance,
        colorHex: '#2563EB',
        icon: 'wallet',
      );

  FinancialAccount bpiCard(double balance) => FinancialAccount(
        id: 'bpi_cc',
        name: 'BPI Credit Card',
        category: AccountCategory.creditCard,
        balance: balance,
        colorHex: '#DC2626',
        icon: 'credit_card',
        creditLimit: 50000,
        statementDay: 20,
        paymentDueDay: 5,
      );

  TransactionRecord reimbursableTxn({
    required String accountId,
    required double amount,
  }) =>
      TransactionRecord(
        id: 'txn_reimb',
        date: today,
        month: monthKey,
        type: TransactionType.outflow,
        amount: amount,
        accountId: accountId,
        categoryId: 'cat_food',
        description: 'Team lunch',
        reimbursable: true,
        reimbursementReceivableId: 'rec_1',
      );

  Receivable linkedReceivable({
    required double amount,
    bool received = false,
  }) =>
      Receivable(
        id: 'rec_1',
        name: 'Team lunch',
        receivableType: ReceivableType.reimbursement,
        amount: amount,
        month: monthKey,
        categoryId: 'cat_food',
        reimbursementForTxnId: 'txn_reimb',
        isReceived: received,
        receivedDate: received ? today : null,
      );

  Future<TreasuryDashboardPresenter> buildPresenter({
    required List<FinancialAccount> accounts,
    required List<TransactionRecord> transactions,
    required List<Receivable> receivables,
    List<Bill> bills = const [],
  }) async {
    await storage.saveAccounts(accounts);
    await storage.saveTransactions(transactions);
    await storage.saveReceivables(receivables);
    await storage.saveBills(bills);
    final presenter = TreasuryDashboardPresenter(
      storage,
      null,
      null,
      null,
      () => today,
    );
    await presenter.load();
    return presenter;
  }

  group('reimbursableCardReserve', () {
    test(
        'offsets unbilled credit-card reimbursable so projected end stays flat',
        () async {
      final p = await buildPresenter(
        accounts: [cashAccount(10000), bpiCard(1000)],
        transactions: [reimbursableTxn(accountId: 'bpi_cc', amount: 1000)],
        receivables: [linkedReceivable(amount: 1000)],
      );

      expect(p.reimbursableCardReserve, 1000);
      // Liquid 10,000 + Receivable 1,000 - Card reserve 1,000 = 10,000
      expect(p.forecastedNetBalance, 10000);
      expect(
        p.monthEndOutlook.lines.any((l) => l.label == 'Card reimbursables'),
        isTrue,
      );
      // Next month forecast does not double-count the 1,000 already reserved.
      expect(p.nextMonthForecast.startingCash, 10000);
      expect(p.nextMonthForecast.bills, 0);
    });

    test('keeps reserve after payback arrives until the card bill closes',
        () async {
      final p = await buildPresenter(
        accounts: [cashAccount(11000), bpiCard(1000)],
        transactions: [reimbursableTxn(accountId: 'bpi_cc', amount: 1000)],
        receivables: [linkedReceivable(amount: 1000, received: true)],
      );

      expect(p.reimbursableCardReserve, 1000);
      // Liquid 11,000 + Receivable 0 - Card reserve 1,000 = 10,000
      expect(p.forecastedNetBalance, 10000);
    });

    test(
        'drops to zero once statement bill covers the charge (no double-count)',
        () async {
      final statementBill = Bill(
        id: 'bill_bpi',
        name: 'BPI Statement',
        billType: BillType.creditCard,
        amount: 1000,
        dueDay: 5,
        month: monthKey,
        categoryId: 'cat_cc',
        accountId: 'bpi_cc',
      );
      final p = await buildPresenter(
        accounts: [cashAccount(11000), bpiCard(1000)],
        transactions: [reimbursableTxn(accountId: 'bpi_cc', amount: 1000)],
        receivables: [linkedReceivable(amount: 1000, received: true)],
        bills: [statementBill],
      );

      expect(p.reimbursableCardReserve, 0);
      // Liquid 11,000 - Bill 1,000 = 10,000
      expect(p.forecastedNetBalance, 10000);
    });

    test('does not reserve anything for cash/ewallet reimbursables', () async {
      final p = await buildPresenter(
        accounts: [cashAccount(9000)],
        transactions: [reimbursableTxn(accountId: 'cash', amount: 1000)],
        receivables: [linkedReceivable(amount: 1000)],
      );

      expect(p.reimbursableCardReserve, 0);
      // Liquid 9,000 + Receivable 1,000 = 10,000
      expect(p.forecastedNetBalance, 10000);
    });

    test(
        'does not reserve in current month when linked receivable lands next month',
        () async {
      final nextMonthReceivable = Receivable(
        id: 'rec_1',
        name: 'Team lunch',
        receivableType: ReceivableType.reimbursement,
        amount: 1000,
        month: '2027-01',
        categoryId: 'cat_food',
        reimbursementForTxnId: 'txn_reimb',
        isReceived: false,
      );
      final p = await buildPresenter(
        accounts: [cashAccount(10000), bpiCard(1000)],
        transactions: [reimbursableTxn(accountId: 'bpi_cc', amount: 1000)],
        receivables: [nextMonthReceivable],
      );

      // Receivable is in Jan, not Dec — so Dec cash & To receive are untouched.
      expect(p.reimbursableCardReserve, 0);
      expect(p.forecastedNetBalance, 10000);
      // Next month forecast: Jan To receive (+1,000) offsets Jan BPI bill (-1,000).
      expect(p.nextMonthForecast.toReceive, 1000);
      expect(p.nextMonthForecast.bills, 1000);
      expect(p.nextMonthForecast.ending, 10000);
    });
  });
}
