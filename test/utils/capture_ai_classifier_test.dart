import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/models/finance/raw_capture.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/utils/capture_ai_classifier.dart';

void main() {
  final accounts = [
    FinancialAccount(
      id: 'bpi_cc',
      name: 'BPI Rewards',
      category: AccountCategory.creditCard,
      balance: 0,
      colorHex: '#9B2C2C',
      icon: 'creditCard',
      accountLast4: '1637',
    ),
    FinancialAccount(
      id: 'gcash',
      name: 'GCash',
      category: AccountCategory.ewallet,
      balance: 1000,
      colorHex: '#1565C0',
      icon: 'ewallet',
    ),
  ];

  final categories = [
    FinanceCategory(
      id: 'cat_food',
      name: 'Food & Dining',
      type: CategoryType.expense,
      icon: 'food',
      colorHex: '#FF8A4C',
    ),
    FinanceCategory(
      id: 'cat_salary',
      name: 'Salary',
      type: CategoryType.income,
      icon: 'salary',
      colorHex: '#46BD6B',
    ),
  ];

  test('buildCaptureDecisionPrompt includes accountLast4', () {
    final prompt = buildCaptureDecisionPrompt(
      raw: RawCapture(
        packageName: 'com.bpi.ng.app',
        appLabel: 'BPI',
        postedAt: DateTime(2026, 12, 26, 12, 0),
        title: 'Card Alert',
        text: 'PHP 420.00 charged on card ending 1637 at Starbucks',
        fingerprint: 'fp1',
      ),
      accounts: accounts,
      categories: categories,
    );
    expect(prompt, contains('"last4":"1637"'));
    expect(prompt, contains('BPI Rewards'));
    expect(prompt, contains('Food & Dining'));
  });

  test('parseCaptureDecisionResponse rejects non-transaction marketing', () {
    final verdict = parseCaptureDecisionResponse(
      text: '{"is_transaction":false,"type":null,"amount":null}',
      accounts: accounts,
      categories: categories,
    );
    expect(verdict, isNotNull);
    expect(verdict!.isTransaction, isFalse);
  });

  test('parseCaptureDecisionResponse strips think tags & resolves entities',
      () {
    const rawReply = '''
<think>This is a completed coffee purchase on BPI Rewards.</think>
```json
{"is_transaction":true,"type":"outflow","amount":420.0,"account":"BPI Rewards","transferTo":null,"category":"Food & Dining","description":"Starbucks"}
```
''';
    final verdict = parseCaptureDecisionResponse(
      text: rawReply,
      accounts: accounts,
      categories: categories,
    );
    expect(verdict, isNotNull);
    expect(verdict!.isTransaction, isTrue);
    expect(verdict.type, TransactionType.outflow);
    expect(verdict.amount, 420.0);
    expect(verdict.accountId, 'bpi_cc');
    expect(verdict.categoryId, 'cat_food');
    expect(verdict.description, 'Starbucks');
  });
}
