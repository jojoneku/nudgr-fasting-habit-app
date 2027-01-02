import 'package:flutter/material.dart';

/// Which metric a Hub hero ring slot displays.
enum HubHeroSlot {
  fast,
  food,
  move,
  macros,
  finance,
  savingsRate,
  billsPaid,
  creditUsage,
  goalsProgress,
}

/// Default hero configuration (fasting users).
const List<HubHeroSlot> kDefaultHeroSlots = [
  HubHeroSlot.fast,
  HubHeroSlot.food,
  HubHeroSlot.move,
];

/// Hero configuration for users who do not fast — slot 1 shows the macro-split
/// ring instead of the Fast countdown.
const List<HubHeroSlot> kNonFasterHeroSlots = [
  HubHeroSlot.macros,
  HubHeroSlot.food,
  HubHeroSlot.move,
];

/// Finance-first hero configuration.
const List<HubHeroSlot> kFinanceHeroSlots = [
  HubHeroSlot.finance,
  HubHeroSlot.billsPaid,
  HubHeroSlot.savingsRate,
];

/// Resolves the three hero slots. An explicit user configuration wins;
/// otherwise slot 1 defaults to the macro-split ring for non-fasters,
/// and food adapts to finance if food logging is inactive while treasury is used.
List<HubHeroSlot> resolveHeroSlots({
  required List<HubHeroSlot>? configured,
  required bool hasEverFasted,
  bool hasFoodLogs = true,
  bool hasTreasury = false,
}) {
  if (configured != null && configured.length == 3) return configured;
  if (!hasFoodLogs && hasTreasury) {
    return hasEverFasted
        ? const [HubHeroSlot.fast, HubHeroSlot.finance, HubHeroSlot.move]
        : const [HubHeroSlot.macros, HubHeroSlot.finance, HubHeroSlot.move];
  }
  return hasEverFasted ? kDefaultHeroSlots : kNonFasterHeroSlots;
}

/// Parses an enum name back to a [HubHeroSlot], or null if unrecognised.
HubHeroSlot? heroSlotFromName(String name) {
  for (final s in HubHeroSlot.values) {
    if (s.name == name) return s;
  }
  return null;
}

/// Display label for a [HubHeroSlot] (shared by Settings & Customize Hub).
String hubHeroSlotLabel(HubHeroSlot slot) => switch (slot) {
      HubHeroSlot.fast => 'Fast',
      HubHeroSlot.food => 'Food',
      HubHeroSlot.move => 'Move',
      HubHeroSlot.macros => 'Macros',
      HubHeroSlot.finance => 'Budget',
      HubHeroSlot.savingsRate => 'Savings Rate',
      HubHeroSlot.billsPaid => 'Bills Paid',
      HubHeroSlot.creditUsage => 'Credit Usage',
      HubHeroSlot.goalsProgress => 'Goals Funded',
    };

/// Icon for a [HubHeroSlot] (shared by Settings & Customize Hub).
IconData hubHeroSlotIcon(HubHeroSlot slot) => switch (slot) {
      HubHeroSlot.fast => Icons.timer_outlined,
      HubHeroSlot.food => Icons.restaurant,
      HubHeroSlot.move => Icons.directions_run,
      HubHeroSlot.macros => Icons.egg_alt_outlined,
      HubHeroSlot.finance => Icons.account_balance_wallet_outlined,
      HubHeroSlot.savingsRate => Icons.savings_outlined,
      HubHeroSlot.billsPaid => Icons.receipt_long_outlined,
      HubHeroSlot.creditUsage => Icons.credit_card_outlined,
      HubHeroSlot.goalsProgress => Icons.flag_outlined,
    };

/// Whether [slot] belongs to the Finance domain.
bool hubHeroSlotIsFinance(HubHeroSlot slot) => switch (slot) {
      HubHeroSlot.finance ||
      HubHeroSlot.savingsRate ||
      HubHeroSlot.billsPaid ||
      HubHeroSlot.creditUsage ||
      HubHeroSlot.goalsProgress =>
        true,
      HubHeroSlot.fast ||
      HubHeroSlot.food ||
      HubHeroSlot.move ||
      HubHeroSlot.macros =>
        false,
    };
