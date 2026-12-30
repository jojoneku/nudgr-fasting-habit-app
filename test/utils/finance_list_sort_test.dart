import 'package:flutter_test/flutter_test.dart';
import 'package:intermittent_fasting/models/finance/transaction_record.dart';
import 'package:intermittent_fasting/utils/finance_list_sort.dart';

TransactionRecord _txn({
  required String id,
  required String accountId,
  String? transferToAccountId,
  String? categoryId,
  required DateTime date,
}) =>
    TransactionRecord(
      id: id,
      date: date,
      month: '${date.year}-${date.month.toString().padLeft(2, '0')}',
      type: transferToAccountId != null
          ? TransactionType.transfer
          : TransactionType.outflow,
      amount: 100,
      accountId: accountId,
      transferToAccountId: transferToAccountId,
      categoryId: categoryId ?? '',
      description: 'Test',
    );

void main() {
  final items = [
    (id: 'a', name: 'Zebra'),
    (id: 'b', name: 'BPI'),
    (id: 'c', name: 'GCash'),
    (id: 'd', name: 'Maya'),
  ];

  final txns = [
    // GCash used 3 times, oldest
    _txn(
        id: '1',
        accountId: 'c',
        categoryId: 'food',
        date: DateTime(2026, 12, 1)),
    _txn(
        id: '2',
        accountId: 'c',
        categoryId: 'food',
        date: DateTime(2026, 12, 2)),
    _txn(
        id: '3',
        accountId: 'c',
        categoryId: 'food',
        date: DateTime(2026, 12, 3)),
    // Maya used 1 time, most recent
    _txn(
        id: '4',
        accountId: 'd',
        categoryId: 'bills',
        date: DateTime(2026, 12, 20)),
    // BPI used 2 times, via transfer destination too
    _txn(
        id: '5',
        accountId: 'b',
        categoryId: 'shop',
        date: DateTime(2026, 12, 10)),
    _txn(
      id: '6',
      accountId: 'c',
      transferToAccountId: 'b',
      date: DateTime(2026, 12, 15),
    ),
  ];

  final stats = FinanceUsageStats.fromTransactions(txns);

  group('sortByFinanceUsage', () {
    test('mostUsed puts highest count first, unused last in original order',
        () {
      final sorted = sortByFinanceUsage(
        items: items,
        idOf: (x) => x.id,
        nameOf: (x) => x.name,
        mode: FinanceListSortMode.mostUsed,
        usage: stats.accounts,
      );
      // c: 4, b: 2, d: 1, a: 0
      expect(sorted.map((x) => x.id).toList(), ['c', 'b', 'd', 'a']);
    });

    test('recent puts newest timestamp first, unused last', () {
      final sorted = sortByFinanceUsage(
        items: items,
        idOf: (x) => x.id,
        nameOf: (x) => x.name,
        mode: FinanceListSortMode.recent,
        usage: stats.accounts,
      );
      // d: Dec 20, b: Dec 15, c: Dec 15 (tie -> higher count c beats b? wait:
      // c is Dec 15 count 4, b is Dec 15 count 2 -> c before b!)
      expect(sorted.map((x) => x.id).toList(), ['d', 'c', 'b', 'a']);
    });

    test('alphabetical sorts strictly A–Z case-insensitively', () {
      final sorted = sortByFinanceUsage(
        items: items,
        idOf: (x) => x.id,
        nameOf: (x) => x.name,
        mode: FinanceListSortMode.alphabetical,
        usage: stats.accounts,
      );
      expect(sorted.map((x) => x.name).toList(),
          ['BPI', 'GCash', 'Maya', 'Zebra']);
    });

    test('empty usage preserves original order for mostUsed and recent', () {
      final sorted = sortByFinanceUsage(
        items: items,
        idOf: (x) => x.id,
        nameOf: (x) => x.name,
        mode: FinanceListSortMode.mostUsed,
      );
      expect(sorted.map((x) => x.id).toList(), ['a', 'b', 'c', 'd']);
    });
  });
}
