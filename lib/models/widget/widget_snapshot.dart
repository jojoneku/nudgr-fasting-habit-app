import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Route a home-screen widget tap maps to inside the app.
enum WidgetRoute {
  financeDashboard,
  financeBills,
  financeBudget,
  financeLogExpense,
  financeLogIncome,
  financeLogTransfer,
  financeScanReceipt,
  financeCaptureInbox,
  financeAi,
  financeAiPrompt,
}

/// A parsed widget launch payload delivered from Android's `MainActivity` or
/// `WidgetOverlayActivity`.
@immutable
class WidgetLaunchAction {
  final WidgetRoute route;

  /// Optional starter prompt (used by the Gemini-style Ask Nudgy chips).
  final String? prompt;

  const WidgetLaunchAction({
    required this.route,
    this.prompt,
  });

  /// Parses the map payload `{route: String, prompt?: String}` sent over
  /// `com.nudgr.app/widgets`. Returns null for unknown/empty payloads.
  static WidgetLaunchAction? fromChannelPayload(Object? raw) {
    if (raw is! Map) return null;
    final routeKey = raw['route'] as String?;
    final route = parseRouteKey(routeKey);
    if (route == null) return null;
    final prompt = (raw['prompt'] as String?)?.trim();
    return WidgetLaunchAction(
      route: route,
      prompt: (prompt == null || prompt.isEmpty) ? null : prompt,
    );
  }

  /// Maps a Kotlin route constant (see `FinanceWidgetStore.kt`) to [WidgetRoute].
  static WidgetRoute? parseRouteKey(String? key) {
    switch (key) {
      case 'finance_dashboard':
        return WidgetRoute.financeDashboard;
      case 'finance_bills':
        return WidgetRoute.financeBills;
      case 'finance_budget':
        return WidgetRoute.financeBudget;
      case 'finance_log_expense':
        return WidgetRoute.financeLogExpense;
      case 'finance_log_income':
        return WidgetRoute.financeLogIncome;
      case 'finance_log_transfer':
        return WidgetRoute.financeLogTransfer;
      case 'finance_scan_receipt':
        return WidgetRoute.financeScanReceipt;
      case 'finance_capture_inbox':
        return WidgetRoute.financeCaptureInbox;
      case 'finance_ai':
        return WidgetRoute.financeAi;
      case 'finance_ai_prompt':
        return WidgetRoute.financeAiPrompt;
      default:
        return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is WidgetLaunchAction &&
      other.route == route &&
      other.prompt == prompt;

  @override
  int get hashCode => Object.hash(route, prompt);

  @override
  String toString() => 'WidgetLaunchAction(route: $route, prompt: $prompt)';
}

@immutable
class WidgetBillSnapshot {
  final String name;
  final String dueLabel;
  final String amountLabel;
  final bool urgent;

  const WidgetBillSnapshot({
    required this.name,
    required this.dueLabel,
    required this.amountLabel,
    required this.urgent,
  });

  Map<String, Object?> toJson() => {
        'name': name,
        'dueLabel': dueLabel,
        'amountLabel': amountLabel,
        'urgent': urgent,
      };

  @override
  bool operator ==(Object other) =>
      other is WidgetBillSnapshot &&
      other.name == name &&
      other.dueLabel == dueLabel &&
      other.amountLabel == amountLabel &&
      other.urgent == urgent;

  @override
  int get hashCode => Object.hash(name, dueLabel, amountLabel, urgent);
}

@immutable
class WidgetBudgetCategorySnapshot {
  final String name;
  final String leftLabel;

  const WidgetBudgetCategorySnapshot({
    required this.name,
    required this.leftLabel,
  });

  Map<String, Object?> toJson() => {
        'name': name,
        'leftLabel': leftLabel,
      };

  @override
  bool operator ==(Object other) =>
      other is WidgetBudgetCategorySnapshot &&
      other.name == name &&
      other.leftLabel == leftLabel;

  @override
  int get hashCode => Object.hash(name, leftLabel);
}

@immutable
class WidgetAccountSnapshot {
  final String name;
  final String balanceLabel;

  const WidgetAccountSnapshot({
    required this.name,
    required this.balanceLabel,
  });

  Map<String, Object?> toJson() => {
        'name': name,
        'balanceLabel': balanceLabel,
      };

  @override
  bool operator ==(Object other) =>
      other is WidgetAccountSnapshot &&
      other.name == name &&
      other.balanceLabel == balanceLabel;

  @override
  int get hashCode => Object.hash(name, balanceLabel);
}

/// Immutable, denormalized finance snapshot pushed to Android home-screen
/// widgets as a single atomic JSON string over `com.nudgr.app/widgets`.
@immutable
class FinanceWidgetSnapshot {
  final bool signedIn;
  final String snapshotDate;
  final String monthLabel;
  final String heroLabel;
  final String heroValueLabel;
  final bool heroIsNegative;
  final String savingsRateLabel;
  final String inflowLabel;
  final String outflowLabel;
  final int inflowProgress;
  final int outflowProgress;
  final String todaySpendLabel;
  final String liquidLabel;
  final String nextBillName;
  final String nextBillDueLabel;
  final String nextBillAmountLabel;
  final bool nextBillUrgent;
  final int upcomingBillsCount;
  final int pendingCapturesCount;

  // Upcoming Bills widget
  final String billsTotalDueLabel;
  final List<WidgetBillSnapshot> upcomingBills;

  // Budget Pulse widget
  final String budgetRemainingLabel;
  final String budgetAllocatedLabel;
  final int budgetUsedPct;
  final List<WidgetBudgetCategorySnapshot> topBudgetCategories;

  // Accounts widget
  final List<WidgetAccountSnapshot> topAccounts;

  const FinanceWidgetSnapshot({
    required this.signedIn,
    this.snapshotDate = '',
    this.monthLabel = '',
    this.heroLabel = 'FORECASTED ENDING',
    this.heroValueLabel = '₱0',
    this.heroIsNegative = false,
    this.savingsRateLabel = '',
    this.inflowLabel = '₱0',
    this.outflowLabel = '₱0',
    this.inflowProgress = 0,
    this.outflowProgress = 0,
    this.todaySpendLabel = '',
    this.liquidLabel = '',
    this.nextBillName = '',
    this.nextBillDueLabel = '',
    this.nextBillAmountLabel = '',
    this.nextBillUrgent = false,
    this.upcomingBillsCount = 0,
    this.pendingCapturesCount = 0,
    this.billsTotalDueLabel = '',
    this.upcomingBills = const [],
    this.budgetRemainingLabel = '',
    this.budgetAllocatedLabel = '',
    this.budgetUsedPct = 0,
    this.topBudgetCategories = const [],
    this.topAccounts = const [],
  });

  factory FinanceWidgetSnapshot.empty() => const FinanceWidgetSnapshot(
        signedIn: false,
      );

  Map<String, Object?> toJson() => {
        'signedIn': signedIn,
        'snapshotDate': snapshotDate,
        'monthLabel': monthLabel,
        'heroLabel': heroLabel,
        'heroValueLabel': heroValueLabel,
        'heroIsNegative': heroIsNegative,
        'savingsRateLabel': savingsRateLabel,
        'inflowLabel': inflowLabel,
        'outflowLabel': outflowLabel,
        'inflowProgress': inflowProgress,
        'outflowProgress': outflowProgress,
        'todaySpendLabel': todaySpendLabel,
        'liquidLabel': liquidLabel,
        'nextBillName': nextBillName,
        'nextBillDueLabel': nextBillDueLabel,
        'nextBillAmountLabel': nextBillAmountLabel,
        'nextBillUrgent': nextBillUrgent,
        'upcomingBillsCount': upcomingBillsCount,
        'pendingCapturesCount': pendingCapturesCount,
        'billsTotalDueLabel': billsTotalDueLabel,
        'upcomingBills': upcomingBills.map((b) => b.toJson()).toList(),
        'budgetRemainingLabel': budgetRemainingLabel,
        'budgetAllocatedLabel': budgetAllocatedLabel,
        'budgetUsedPct': budgetUsedPct,
        'topBudgetCategories':
            topBudgetCategories.map((c) => c.toJson()).toList(),
        'topAccounts': topAccounts.map((a) => a.toJson()).toList(),
      };

  String toJsonString() => jsonEncode(toJson());

  @override
  bool operator ==(Object other) =>
      other is FinanceWidgetSnapshot &&
      other.signedIn == signedIn &&
      other.snapshotDate == snapshotDate &&
      other.monthLabel == monthLabel &&
      other.heroLabel == heroLabel &&
      other.heroValueLabel == heroValueLabel &&
      other.heroIsNegative == heroIsNegative &&
      other.savingsRateLabel == savingsRateLabel &&
      other.inflowLabel == inflowLabel &&
      other.outflowLabel == outflowLabel &&
      other.inflowProgress == inflowProgress &&
      other.outflowProgress == outflowProgress &&
      other.todaySpendLabel == todaySpendLabel &&
      other.liquidLabel == liquidLabel &&
      other.nextBillName == nextBillName &&
      other.nextBillDueLabel == nextBillDueLabel &&
      other.nextBillAmountLabel == nextBillAmountLabel &&
      other.nextBillUrgent == nextBillUrgent &&
      other.upcomingBillsCount == upcomingBillsCount &&
      other.pendingCapturesCount == pendingCapturesCount &&
      other.billsTotalDueLabel == billsTotalDueLabel &&
      listEquals(other.upcomingBills, upcomingBills) &&
      other.budgetRemainingLabel == budgetRemainingLabel &&
      other.budgetAllocatedLabel == budgetAllocatedLabel &&
      other.budgetUsedPct == budgetUsedPct &&
      listEquals(other.topBudgetCategories, topBudgetCategories) &&
      listEquals(other.topAccounts, topAccounts);

  @override
  int get hashCode => Object.hashAll([
        signedIn,
        snapshotDate,
        monthLabel,
        heroLabel,
        heroValueLabel,
        heroIsNegative,
        savingsRateLabel,
        inflowLabel,
        outflowLabel,
        inflowProgress,
        outflowProgress,
        todaySpendLabel,
        liquidLabel,
        nextBillName,
        nextBillDueLabel,
        nextBillAmountLabel,
        nextBillUrgent,
        upcomingBillsCount,
        pendingCapturesCount,
        billsTotalDueLabel,
        Object.hashAll(upcomingBills),
        budgetRemainingLabel,
        budgetAllocatedLabel,
        budgetUsedPct,
        Object.hashAll(topBudgetCategories),
        Object.hashAll(topAccounts),
      ]);
}
