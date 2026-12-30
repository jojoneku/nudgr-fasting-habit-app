import '../models/finance/transaction_record.dart';

/// Sort order for account and category lists / pickers.
enum FinanceListSortMode {
  /// Most frequently used first (tie-broken by most recently used, then A–Z).
  mostUsed,

  /// Most recently used first (tie-broken by usage count, then A–Z).
  recent,

  /// Alphabetical A–Z (case-insensitive).
  alphabetical;

  String get label => switch (this) {
        FinanceListSortMode.mostUsed => 'Most used',
        FinanceListSortMode.recent => 'Recent',
        FinanceListSortMode.alphabetical => 'A–Z',
      };

  FinanceListSortMode get next => switch (this) {
        FinanceListSortMode.mostUsed => FinanceListSortMode.recent,
        FinanceListSortMode.recent => FinanceListSortMode.alphabetical,
        FinanceListSortMode.alphabetical => FinanceListSortMode.mostUsed,
      };
}

/// Usage counts and last-used timestamps for accounts or categories, derived
/// from [TransactionRecord]s.
class FinanceUsageStats {
  final Map<String, int> counts;
  final Map<String, DateTime> lastUsed;

  const FinanceUsageStats({
    this.counts = const {},
    this.lastUsed = const {},
  });

  static const empty = FinanceUsageStats();

  bool get isEmpty => counts.isEmpty && lastUsed.isEmpty;

  int countOf(String id) => counts[id] ?? 0;

  DateTime? lastUsedAt(String id) => lastUsed[id];

  /// Computes account and category usage stats in a single pass over
  /// [transactions].
  static ({FinanceUsageStats accounts, FinanceUsageStats categories})
      fromTransactions(Iterable<TransactionRecord> transactions) {
    final accCounts = <String, int>{};
    final accLast = <String, DateTime>{};
    final catCounts = <String, int>{};
    final catLast = <String, DateTime>{};

    void record(
      Map<String, int> counts,
      Map<String, DateTime> last,
      String? id,
      DateTime at,
    ) {
      if (id == null || id.isEmpty) return;
      counts[id] = (counts[id] ?? 0) + 1;
      final prev = last[id];
      if (prev == null || at.isAfter(prev)) {
        last[id] = at;
      }
    }

    for (final t in transactions) {
      record(accCounts, accLast, t.accountId, t.date);
      record(accCounts, accLast, t.transferToAccountId, t.date);
      record(catCounts, catLast, t.categoryId, t.date);
    }

    return (
      accounts: FinanceUsageStats(counts: accCounts, lastUsed: accLast),
      categories: FinanceUsageStats(counts: catCounts, lastUsed: catLast),
    );
  }
}

/// Returns a new list of [items] ordered according to [mode] and [usage].
///
/// Never mutates [items]. For [FinanceListSortMode.mostUsed] and
/// [FinanceListSortMode.recent], items that have never been used stay below
/// used items and preserve their original relative order so lists with no
/// transaction history keep their existing order.
List<T> sortByFinanceUsage<T>({
  required List<T> items,
  required String Function(T) idOf,
  required String Function(T) nameOf,
  required FinanceListSortMode mode,
  FinanceUsageStats usage = FinanceUsageStats.empty,
}) {
  if (items.length <= 1) return List<T>.of(items);

  if (mode == FinanceListSortMode.alphabetical) {
    final out = List<T>.of(items);
    out.sort(
        (a, b) => nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase()));
    return out;
  }

  // No recorded usage at all → keep original order cleanly.
  if (usage.isEmpty) return List<T>.of(items);

  // Pair with original index so unused items keep deterministic original order.
  final indexed = [
    for (var i = 0; i < items.length; i++) (item: items[i], index: i),
  ];

  int compareDates(DateTime? a, DateTime? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1; // unused goes after used
    if (b == null) return -1;
    return b.compareTo(a); // newest first
  }

  indexed.sort((a, b) {
    final idA = idOf(a.item);
    final idB = idOf(b.item);
    final countA = usage.countOf(idA);
    final countB = usage.countOf(idB);
    final lastA = usage.lastUsedAt(idA);
    final lastB = usage.lastUsedAt(idB);

    if (mode == FinanceListSortMode.mostUsed) {
      final byCount = countB.compareTo(countA);
      if (byCount != 0) return byCount;
      final byRecent = compareDates(lastA, lastB);
      if (byRecent != 0) return byRecent;
    } else {
      // FinanceListSortMode.recent
      final byRecent = compareDates(lastA, lastB);
      if (byRecent != 0) return byRecent;
      final byCount = countB.compareTo(countA);
      if (byCount != 0) return byCount;
    }

    // Both used equally → A–Z; both unused → preserve original order.
    if (countA > 0) {
      final byName =
          nameOf(a.item).toLowerCase().compareTo(nameOf(b.item).toLowerCase());
      if (byName != 0) return byName;
    }
    return a.index.compareTo(b.index);
  });

  return [for (final e in indexed) e.item];
}
