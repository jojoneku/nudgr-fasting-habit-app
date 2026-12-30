import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/finance/finance_category.dart';
import 'package:intermittent_fasting/models/finance/financial_account.dart';
import 'package:intermittent_fasting/utils/finance_list_sort.dart';
import 'package:intermittent_fasting/views/treasury/shared/category_chips.dart';
import 'package:intermittent_fasting/views/treasury/shared/sheet_fields.dart';

void main() {
  final accounts = [
    FinancialAccount(
      id: 'z',
      name: 'Zebra Bank',
      category: AccountCategory.bank,
      balance: 1000,
      colorHex: '#2563EB',
      icon: 'bank',
    ),
    FinancialAccount(
      id: 'a',
      name: 'Alpha Bank',
      category: AccountCategory.bank,
      balance: 1000,
      colorHex: '#10B981',
      icon: 'bank',
    ),
    FinancialAccount(
      id: 'm',
      name: 'Maya',
      category: AccountCategory.ewallet,
      balance: 1000,
      colorHex: '#16A34A',
      icon: 'wallet',
    ),
  ];

  final accountUsage = FinanceUsageStats(
    counts: const {'m': 5, 'z': 1},
    lastUsed: {
      'm': DateTime(2026, 12, 10),
      'z': DateTime(2026, 12, 29),
    },
  );

  testWidgets('showAccountPicker ranks most-used first and cycles sort modes',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAccountPicker(
                context,
                accounts: accounts,
                usage: accountUsage,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // Default: Most used -> Maya (5) above Zebra (1) above Alpha (0)
    expect(find.text('Most used'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Maya')).dy,
      lessThan(tester.getTopLeft(find.text('Zebra Bank')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Zebra Bank')).dy,
      lessThan(tester.getTopLeft(find.text('Alpha Bank')).dy),
    );

    // Tap sort -> Recent -> Zebra (Dec 29) above Maya (Dec 10)
    await tester.tap(find.text('Most used'));
    await tester.pumpAndSettle();
    expect(find.text('Recent'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Zebra Bank')).dy,
      lessThan(tester.getTopLeft(find.text('Maya')).dy),
    );

    // Tap sort -> A–Z -> Alpha above Maya above Zebra
    await tester.tap(find.text('Recent'));
    await tester.pumpAndSettle();
    expect(find.text('A–Z'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Alpha Bank')).dy,
      lessThan(tester.getTopLeft(find.text('Maya')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Maya')).dy,
      lessThan(tester.getTopLeft(find.text('Zebra Bank')).dy),
    );
  });

  testWidgets('showCategoryPicker shows sort toggle and cycles modes',
      (tester) async {
    final cats = [
      FinanceCategory(
        id: 'c1',
        name: 'Utilities',
        type: CategoryType.expense,
        icon: 'u',
        colorHex: '#EF4444',
      ),
      FinanceCategory(
        id: 'c2',
        name: 'Dining',
        type: CategoryType.expense,
        icon: 'd',
        colorHex: '#F59E0B',
      ),
      FinanceCategory(
        id: 'c3',
        name: 'Transport',
        type: CategoryType.expense,
        icon: 't',
        colorHex: '#3B82F6',
      ),
    ];
    final usage = FinanceUsageStats(
      counts: const {'c3': 4, 'c1': 1},
      lastUsed: {'c3': DateTime(2026, 12, 1), 'c1': DateTime(2026, 12, 20)},
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showCategoryPicker(
                context,
                categories: cats,
                usage: usage,
              ),
              child: const Text('OpenCat'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OpenCat'));
    await tester.pumpAndSettle();

    expect(find.text('Most used'), findsOneWidget);
    await tester.tap(find.text('Most used'));
    await tester.pumpAndSettle();
    expect(find.text('Recent'), findsOneWidget);
    await tester.tap(find.text('Recent'));
    await tester.pumpAndSettle();
    expect(find.text('A–Z'), findsOneWidget);
  });
}
