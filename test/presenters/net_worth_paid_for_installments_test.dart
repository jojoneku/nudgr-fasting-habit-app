import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/installment.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/presenters/stats_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_dashboard_presenter.dart';
import 'package:intermittent_fasting/presenters/treasury_presenters.dart';
import 'package:intermittent_fasting/services/local_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  FinancialAccount bankAccount(double balance) => FinancialAccount(
        id: 'bank',
        name: 'BPI Savings',
        category: AccountCategory.bank,
        balance: balance,
        colorHex: '#2563EB',
        icon: 'bank',
      );

  FinancialAccount creditCard({
    String id = 'madness',
    String name = 'Madness Limit',
    double balance = 0,
    double creditLimit = 75000,
  }) =>
      FinancialAccount(
        id: id,
        name: name,
        category: AccountCategory.creditCard,
        balance: balance,
        colorHex: '#6366F1',
        icon: 'credit_card',
        creditLimit: creditLimit,
      );

  Future<TreasuryDashboardPresenter> buildPresenter({
    required List<FinancialAccount> accounts,
    required List<Installment> installments,
    List<TransactionRecord> transactions = const [],
  }) async {
    SharedPreferences.setMockInitialValues({});
    final storage = LocalStorageService();
    await storage.saveAccounts(accounts);
    await storage.saveInstallments(installments);
    await storage.saveTransactions(transactions);

    final graph = TreasuryPresenters(
      storage: storage,
      stats: StatsPresenter(storage),
    );
    await graph.ledger.load();
    await graph.installments.load();
    await graph.dashboard.load();
    return graph.dashboard;
  }

  test('paid-for-someone installment does not drag down netWorth', () async {
    final refPlan = Installment(
      id: 'inst_ref',
      name: 'Panasonic Refrigerator',
      accountId: 'madness',
      totalAmount: 25992,
      monthlyAmount: 2166,
      totalMonths: 12,
      startMonth: '2027-02',
      paidForName: 'Parents',
    );
    final ownPlan = Installment(
      id: 'inst_chair',
      name: 'Ergo Chair',
      accountId: 'madness',
      totalAmount: 6000,
      monthlyAmount: 2000,
      totalMonths: 3,
      startMonth: '2027-01',
    );

    final presenter = await buildPresenter(
      accounts: [bankAccount(50000), creditCard()],
      installments: [refPlan, ownPlan],
    );

    // Full credit hold stays in totalLiabilities and totalCreditOwed.
    expect(presenter.totalLiabilities, closeTo(31992, 0.01));
    expect(presenter.totalCreditOwed, closeTo(31992, 0.01));
    // Only the paid-for-someone plan is offset from netWorth.
    expect(presenter.paidForOthersInstallments, closeTo(25992, 0.01));
    expect(presenter.netWorth, closeTo(50000 - 6000, 0.01));
  });

  test('paidForOthersInstallments shrinks as months are billed', () async {
    final phonePlan = Installment(
      id: 'inst_phone',
      name: "Papa's Phone",
      accountId: 'madness',
      totalAmount: 12000,
      monthlyAmount: 2000,
      totalMonths: 6,
      startMonth: '2026-11',
      paidForName: 'Papa',
    );
    // 3 of 6 months already billed -> 3 remaining (6000 unbilled).
    final billed = [
      for (var n = 1; n <= 3; n++)
        phonePlan.chargeRecord(
          recordId: phonePlan.chargeId(n),
          number: n,
          date: DateTime(2026, 9 + n, 15),
          month: '2026-${(9 + n).toString().padLeft(2, '0')}',
          categoryId: kInstallmentCategoryId,
        ),
    ];

    final presenter = await buildPresenter(
      accounts: [bankAccount(20000), creditCard()],
      installments: [phonePlan],
      transactions: billed,
    );

    expect(presenter.paidForOthersInstallments, closeTo(6000, 0.01));
    expect(presenter.netWorth, closeTo(20000, 0.01));
  });

  test('inactive paid-for plan does not offset netWorth', () async {
    final inactivePlan = Installment(
      id: 'inst_cancelled',
      name: 'Cancelled',
      accountId: 'card1',
      totalAmount: 6000,
      monthlyAmount: 2000,
      totalMonths: 3,
      startMonth: '2027-01',
      paidForName: 'Parents',
      isActive: false,
    );

    final presenter = await buildPresenter(
      accounts: [
        bankAccount(10000),
        creditCard(id: 'card1', name: 'Card 1', balance: 1000),
      ],
      installments: [inactivePlan],
    );

    expect(presenter.paidForOthersInstallments, 0);
    expect(presenter.netWorth, closeTo(9000, 0.01));
  });

  test('clamps offset when unbilledInstallments is not hydrated', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = LocalStorageService();
    await storage.saveAccounts([
      bankAccount(10000),
      creditCard(id: 'card1', name: 'Card 1', balance: 3000),
    ]);
    await storage.saveInstallments([
      Installment(
        id: 'inst_ref',
        name: 'Ref',
        accountId: 'card1',
        totalAmount: 12000,
        monthlyAmount: 1000,
        totalMonths: 12,
        startMonth: '2027-02',
        paidForName: 'Parents',
      ),
    ]);

    // Standalone dashboard presenter without LedgerPresenter -> unbilledInstallments is 0.
    final presenter = TreasuryDashboardPresenter(storage);
    await presenter.load();

    expect(presenter.paidForOthersInstallments, 0);
    expect(presenter.netWorth, closeTo(7000, 0.01));
  });
}
