// Account categories — covers the full Philippine banking/fintech landscape.
// No institution names are ever hardcoded. Users name their own accounts.
//
// PH structural patterns this model supports:
//   1. Single flat account      → Komo, MariBank, GrabPay, traditional banks
//   2. Main + goal pockets      → GoTyme (Go Save), Tonik (Stashes), Maya (Personal Goals)
//                                  parentAccountId links each pocket to its parent
//   3. Main wallet + products   → GCash (GSave, GFunds, GCredit), Maya (Wallet + Bank)
//                                  each product is a separate FinancialAccount
//   4. Traditional multi-acct   → BPI, BDO — each product is its own account
//   5. Credit-only              → BNPL (SPayLater, BillEase) — balance = outstanding debt
//   6. Custodian                → money handed to you but not yours (friend's cash, group
//                                  fund, collected payments). Excluded from net worth.
//
// Top-level (parentAccountId == null):
//   bank, ewallet, cash, creditCard, creditLine, bnpl, investment, custodian
// Sub-account (parentAccountId != null):
//   savings, goal, timeDeposit, investment (can also be a top-level product)
//
// Liability types (balance = what you owe, not what you have):
//   creditCard, creditLine, bnpl
enum AccountCategory {
  // Liquid / asset accounts
  bank,
  ewallet,
  cash,
  // Locked / sub-accounts (ring-fenced pockets)
  savings,
  goal,
  timeDeposit,
  // Liability accounts — balance represents debt owed
  creditCard,
  creditLine,
  bnpl,
  // Non-liquid asset accounts
  investment,
  // External — money held on behalf of others, not part of personal net worth
  custodian,
}

/// Where a goal account sits in its lifecycle. Derived from the two stamps
/// below, never stored — see [FinancialAccount.goalStage].
///
/// The distinction that matters: `balance` is a *current quantity*, while
/// reaching and spending a goal are *historical facts*. Deriving achievement
/// from the live balance made a completed goal (spent, back to ₱0) render
/// identically to one never started.
enum GoalStage {
  /// Not a goal account, or a goal with no usable target.
  notAGoal,

  /// Still accumulating toward the target.
  saving,

  /// Reached the target at least once. Stays funded even if the balance is
  /// later drawn down — that is the whole point of recording it.
  funded,

  /// The user confirmed the money was spent on what it was for.
  redeemed,
}

/// copyWith sentinel: distinguishes "leave this field as is" (omit it) from
/// "clear it" (pass an explicit `null`). Needed by the goal stamps, which have
/// to be clearable when a goal is restarted or its target re-planned upward —
/// `field ?? this.field` never could. Mirrors the pattern in
/// `budgeted_expense.dart`.
const Object _kUnset = Object();

/// Upper bound for [FinancialAccount.dueDaysAfterStatement]. PH issuers sit at
/// 15–25 days; the headroom covers slower ones without admitting nonsense.
const int kMaxDueDaysAfterStatement = 45;

/// How a credit account's minimum amount due is derived from its statement.
enum CreditMinimumRule {
  /// A share of the statement with a floor (the card preset's rate/floor, BSP
  /// defaults otherwise). Revolving credit cards.
  percentOfBalance,

  /// A flat amount, e.g. a monthly installment, never above the statement.
  fixedAmount,

  /// No minimum: the whole statement is due. Credit lines and BNPL plans.
  payInFull,
}

/// The minimum rule a [category] gets when none is chosen: a credit card
/// revolves (percent of balance with a floor); a credit line or BNPL plan
/// bills its statement to be settled in full. Shared by
/// [FinancialAccount.effectiveMinimumRule] and the account forms, which preset
/// a new account's rule from its category.
CreditMinimumRule defaultMinimumRuleFor(AccountCategory category) =>
    category == AccountCategory.creditCard
        ? CreditMinimumRule.percentOfBalance
        : CreditMinimumRule.payInFull;

// Supports both main accounts and sub-accounts (savings pots, goals, time deposits).
//
// Main account:  parentAccountId == null, category ∈ {bank, ewallet, cash, ...}
// Sub-account:   parentAccountId != null, category ∈ {savings, goal, timeDeposit}
//
// Example tree:
//   Maya (ewallet)
//   ├── Maya Savings (savings)
//   ├── Braces Fund (goal, goalTarget: 50000)
//   └── Time Deposit Jan (timeDeposit, maturityDate: 2026-06-01)
class FinancialAccount {
  final String id;
  final String name;
  final AccountCategory category;
  final String? parentAccountId; // null = top-level account
  final double balance; // current balance (user-maintained)
  final String currency; // default 'PHP'
  final String colorHex;
  final String icon; // MDI icon name
  final bool isActive;

  /// Credit and BNPL only: the lender posts a charge when the order is
  /// received, not when it was ordered (Shopee PayLater, Lazada PayLater).
  /// Turns on the received date on this account's purchases and the
  /// statement's "confirm received date" notice (Plan 072).
  final bool postsOnReceipt;
  final double? goalTarget; // only used when category == goal

  /// When the balance first reached [goalTarget]. Write-once per goal cycle and
  /// never cleared by a withdrawal: spending a goal must not look like never
  /// having saved for it. Cleared only on an explicit restart, or when the user
  /// raises the target above the current balance (a re-plan, not an
  /// achievement).
  final DateTime? goalFundedAt;

  /// When the user confirmed the money was spent on what the goal was for.
  /// **Only ever set by explicit user action** — the app cannot tell "bought the
  /// phone" from "raided the jar for an emergency", and those are a success and
  /// a setback. Guessing would mislabel one as the other.
  final DateTime? goalRedeemedAt;

  /// How much left the account at redemption, captured so the completed card
  /// can say what the goal actually delivered once the balance is long gone.
  final double? goalRedeemedAmount;

  final DateTime? maturityDate; // only used when category == timeDeposit
  final String?
      linkedAccountId; // custodian only: the liquid account where these funds physically live
  // Liability-only credit fields (creditCard / creditLine / bnpl). All nullable
  // so stored accounts from older versions deserialize unchanged.
  final double? creditLimit; // total approved limit
  final int? statementDay; // 1–28, day of month the statement closes
  final int? paymentDueDay; // 1–28, day of month payment is due

  /// Due date as a fixed number of days after the statement closes (e.g. 15
  /// for "due 15 days after statement"). When set it wins over
  /// [paymentDueDay]: issuers that count days drift a day against any fixed
  /// day-of-month whenever a cycle has 31 days. 1–[kMaxDueDaysAfterStatement].
  final int? dueDaysAfterStatement;

  /// How the minimum amount due is worked out. Null means the category
  /// default — see [effectiveMinimumRule].
  final CreditMinimumRule? minimumRule;

  /// The flat minimum for [CreditMinimumRule.fixedAmount] (e.g. a monthly
  /// installment). Ignored under the other rules.
  final double? minimumFixedAmount;
  final double? financeChargeRate; // monthly NOMINAL rate, e.g. 0.03 = 3%
  final String? creditBrand; // preset key, e.g. 'bpi_rewards'; null = manual

  /// Optional last 3–4 digits of the card or bank account number (e.g. "1637").
  /// Stored as digits only, synced via `finance_accounts`, and used by Capture
  /// Inbox, Nudgy (chat + receipt photos), and Quick Add to identify accounts.
  final String? accountLast4;

  /// Credit only: makes this account a SUB-LIMIT of the card with this id — a
  /// second limit on the same physical card, such as BPI's installment-only
  /// "Madness" limit. Its installment plans hold their unbilled months against
  /// THIS account's [creditLimit], but each month is billed on the card's
  /// statement, so it has no billing cycle or statement of its own (see
  /// [hasBillingCycle]). Null for an ordinary account.
  final String? billedWithAccountId;

  /// What this account's installment plans will still bill: remaining months
  /// × monthly amount, summed over its active plans — add-on interest
  /// included, since that is what issuers hold against the limit.
  ///
  /// DERIVED, never stored. [toJson] leaves it out and [fromJson] ignores any
  /// value older builds wrote, because a stored copy lags the plans and the
  /// payments it is computed from. The installment owner's live plan list is
  /// the source: `LedgerPresenter.accounts` stamps it on as it hands accounts
  /// out (see `Installment.holdsByAccount`). Zero on an account read straight
  /// from storage.
  final double unbilledInstallments;
  final DateTime updatedAt;

  FinancialAccount({
    required this.id,
    required this.name,
    required this.category,
    this.parentAccountId,
    required this.balance,
    this.currency = 'PHP',
    required this.colorHex,
    required this.icon,
    this.isActive = true,
    this.postsOnReceipt = false,
    this.goalTarget,
    this.goalFundedAt,
    this.goalRedeemedAt,
    this.goalRedeemedAmount,
    this.maturityDate,
    this.linkedAccountId,
    this.creditLimit,
    this.statementDay,
    this.paymentDueDay,
    this.dueDaysAfterStatement,
    this.minimumRule,
    this.minimumFixedAmount,
    this.financeChargeRate,
    this.creditBrand,
    this.accountLast4,
    this.billedWithAccountId,
    this.unbilledInstallments = 0.0,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);

  bool get isSubAccount => parentAccountId != null;
  bool get isLiquid =>
      category == AccountCategory.bank ||
      category == AccountCategory.ewallet ||
      category == AccountCategory.cash;
  bool get isLocked =>
      category == AccountCategory.savings ||
      category == AccountCategory.goal ||
      category == AccountCategory.timeDeposit ||
      category == AccountCategory.investment;

  /// A deliberate set-aside pocket: plain savings, a goal, or a sinking fund
  /// (modeled as a goal/time deposit). Used to attribute transfers as monthly
  /// "savings contributions". Excludes [AccountCategory.investment] — deploying
  /// capital into investments is a separate act from setting money aside, and
  /// folding it in would inflate the savings figure.
  bool get isSavingsPocket =>
      category == AccountCategory.savings ||
      category == AccountCategory.goal ||
      category == AccountCategory.timeDeposit;
  // balance = debt owed, not funds available
  bool get isLiability =>
      category == AccountCategory.creditCard ||
      category == AccountCategory.creditLine ||
      category == AccountCategory.bnpl;

  /// A second limit on another card, billed on that card's statement — see
  /// [billedWithAccountId].
  bool get isSubLimit => isLiability && billedWithAccountId != null;

  /// True when the account can be billed: it knows when the statement closes
  /// and when payment falls due (a fixed day or a days-after-close offset).
  ///
  /// Never for a [isSubLimit]: it has no statement of its own. Its plans run
  /// on the card's cycle — resolve that card with `billingAccountOf`.
  bool get hasBillingCycle =>
      isLiability &&
      !isSubLimit &&
      statementDay != null &&
      (paymentDueDay != null || dueDaysAfterStatement != null);

  /// [minimumRule], or the category default when unset. A credit card revolves
  /// (percent of balance with a floor); a credit line or BNPL plan bills its
  /// statement to be settled in full.
  CreditMinimumRule get effectiveMinimumRule =>
      minimumRule ?? defaultMinimumRuleFor(category);

  /// True when a card/account last-4 digit suffix makes sense for this account
  /// (banks, cards, e-wallets, savings, BNPL — not physical cash or custodian).
  bool get supportsAccountLast4 =>
      category != AccountCategory.cash && category != AccountCategory.custodian;

  /// Strips non-digits and keeps up to the last 4 digits; returns null if fewer
  /// than 3 digits remain.
  static String? normalizeLast4(String? raw) {
    if (raw == null) return null;
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 3) return null;
    return digits.length > 4 ? digits.substring(digits.length - 4) : digits;
  }

  // balance = funds held for others — excluded from net worth and liquid cash
  bool get isCustodian => category == AccountCategory.custodian;

  // --- Goal lifecycle (meaningful only when category == goal) ---

  /// Whether this account is a goal with a usable target to track against.
  bool get hasGoalTarget =>
      category == AccountCategory.goal && (goalTarget ?? 0) > 0;

  /// Lifecycle position. See [GoalStage]; derived, never stored.
  GoalStage get goalStage {
    if (!hasGoalTarget) return GoalStage.notAGoal;
    if (goalRedeemedAt != null) return GoalStage.redeemed;
    if (goalFundedAt != null) return GoalStage.funded;
    return GoalStage.saving;
  }

  /// Progress toward the target, 0..1.
  ///
  /// Pinned at 1.0 once funded, whatever the balance says. A goal that was
  /// reached and then spent is complete, not back to zero, and a bar that fell
  /// to 0% would report a success as a regression.
  double get goalProgress {
    if (!hasGoalTarget) return 0;
    if (goalFundedAt != null) return 1;
    return (balance / goalTarget!).clamp(0.0, 1.0);
  }

  /// Whether a funded (not yet redeemed) goal has had money taken out of it.
  /// Drives the quiet "spent it?" hint next to the Mark-as-spent action — a
  /// nudge only, never an automatic redemption.
  bool get goalLooksSpent =>
      goalStage == GoalStage.funded && balance < goalTarget!;

  // --- Credit getters (meaningful only when isLiability) ---

  /// What you currently owe on this card/line. Zero for non-liability accounts.
  /// A negative balance means the card is overpaid (the bank owes you) — that's
  /// a credit balance, not extra debt, so it floors at zero here.
  double get currentPayable => isLiability && balance > 0 ? balance : 0;

  /// Total debt on this credit account: the balance plus what its installment
  /// plans will still bill ([unbilledInstallments], interest included).
  ///
  /// An overpaid card (negative balance) offsets its installment hold — the
  /// credit balance is the bank's money already sitting against those future
  /// bills — so this is `balance + hold`, floored at zero only as a whole.
  /// Agrees with the dashboard's `totalLiabilities`, which sums the same
  /// `balance + hold` per account.
  double get totalDebt {
    if (!isLiability) return 0;
    final owed = balance + unbilledInstallments;
    return owed > 0 ? owed : 0;
  }

  /// Limit minus what's owed. Null when no limit is set or not a liability.
  /// Uses [totalDebt] so unbilled installments hold credit limit immediately,
  /// while an overpaid card can't show MORE than the limit as available.
  double? get availableCredit =>
      (isLiability && creditLimit != null) ? creditLimit! - totalDebt : null;

  /// Owed / limit as a 0..1 ratio for the utilization meter. Null when no limit.
  /// Floors at 0 via [totalDebt] so an overpaid card isn't negative.
  double? get utilization =>
      (isLiability && creditLimit != null && creditLimit! > 0)
          ? totalDebt / creditLimit!
          : null;

  factory FinancialAccount.fromJson(Map<String, dynamic> json) {
    return FinancialAccount(
      id: json['id'] as String,
      name: json['name'] as String,
      category: AccountCategory.values.byName(json['category'] as String),
      parentAccountId: json['parentAccountId'] as String?,
      balance: (json['balance'] as num).toDouble(),
      currency: json['currency'] as String? ?? 'PHP',
      colorHex: json['colorHex'] as String,
      icon: json['icon'] as String,
      isActive: json['isActive'] as bool? ?? true,
      postsOnReceipt: json['postsOnReceipt'] as bool? ?? false,
      goalTarget: (json['goalTarget'] as num?)?.toDouble(),
      goalFundedAt: DateTime.tryParse(json['goalFundedAt'] as String? ?? ''),
      goalRedeemedAt:
          DateTime.tryParse(json['goalRedeemedAt'] as String? ?? ''),
      goalRedeemedAmount: (json['goalRedeemedAmount'] as num?)?.toDouble(),
      maturityDate: json['maturityDate'] != null
          ? DateTime.parse(json['maturityDate'] as String)
          : null,
      linkedAccountId: json['linkedAccountId'] as String?,
      creditLimit: (json['creditLimit'] as num?)?.toDouble(),
      statementDay: (json['statementDay'] as num?)?.toInt(),
      paymentDueDay: (json['paymentDueDay'] as num?)?.toInt(),
      dueDaysAfterStatement: (json['dueDaysAfterStatement'] as num?)?.toInt(),
      minimumRule: CreditMinimumRule.values
          .where((r) => r.name == json['minimumRule'])
          .firstOrNull,
      minimumFixedAmount: (json['minimumFixedAmount'] as num?)?.toDouble(),
      financeChargeRate: (json['financeChargeRate'] as num?)?.toDouble(),
      creditBrand: json['creditBrand'] as String?,
      accountLast4: normalizeLast4(json['accountLast4'] as String?),
      billedWithAccountId: json['billedWithAccountId'] as String?,
      // `unbilledInstallments` is derived from the live plans, never read
      // back: older builds stored it, one write behind the plans, and trusting
      // that copy double-counted on a cold start.
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category.name,
        'parentAccountId': parentAccountId,
        'balance': balance,
        'currency': currency,
        'colorHex': colorHex,
        'icon': icon,
        'isActive': isActive,
        if (postsOnReceipt) 'postsOnReceipt': true,
        'goalTarget': goalTarget,
        'goalFundedAt': goalFundedAt?.toIso8601String(),
        'goalRedeemedAt': goalRedeemedAt?.toIso8601String(),
        'goalRedeemedAmount': goalRedeemedAmount,
        'maturityDate': maturityDate?.toIso8601String(),
        'linkedAccountId': linkedAccountId,
        'creditLimit': creditLimit,
        'statementDay': statementDay,
        'paymentDueDay': paymentDueDay,
        'dueDaysAfterStatement': dueDaysAfterStatement,
        'minimumRule': minimumRule?.name,
        'minimumFixedAmount': minimumFixedAmount,
        'financeChargeRate': financeChargeRate,
        'creditBrand': creditBrand,
        if (accountLast4 != null) 'accountLast4': accountLast4,
        if (billedWithAccountId != null)
          'billedWithAccountId': billedWithAccountId,
        // No `unbilledInstallments`: derived, see the field.
        'updatedAt': updatedAt.toIso8601String(),
      };

  FinancialAccount copyWith({
    String? name,
    AccountCategory? category,
    String? parentAccountId,
    double? balance,
    String? currency,
    String? colorHex,
    String? icon,
    bool? isActive,
    bool? postsOnReceipt,
    double? goalTarget,
    // Sentinel-guarded: restarting a goal, or re-planning its target upward,
    // has to be able to clear these back to null.
    Object? goalFundedAt = _kUnset,
    Object? goalRedeemedAt = _kUnset,
    Object? goalRedeemedAmount = _kUnset,
    DateTime? maturityDate,
    String? linkedAccountId,
    double? creditLimit,
    int? statementDay,
    int? paymentDueDay,
    // Sentinel-guarded: switching the due rule back to a fixed day, or the
    // minimum rule away from a fixed amount, has to be able to clear these.
    Object? dueDaysAfterStatement = _kUnset,
    Object? minimumRule = _kUnset,
    Object? minimumFixedAmount = _kUnset,
    double? financeChargeRate,
    String? creditBrand,
    Object? accountLast4 = _kUnset,
    // Sentinel-guarded: turning a sub-limit back into its own card clears it.
    Object? billedWithAccountId = _kUnset,
    double? unbilledInstallments,
    DateTime? updatedAt,
  }) {
    return FinancialAccount(
      id: id,
      name: name ?? this.name,
      category: category ?? this.category,
      parentAccountId: parentAccountId ?? this.parentAccountId,
      balance: balance ?? this.balance,
      currency: currency ?? this.currency,
      colorHex: colorHex ?? this.colorHex,
      icon: icon ?? this.icon,
      isActive: isActive ?? this.isActive,
      postsOnReceipt: postsOnReceipt ?? this.postsOnReceipt,
      goalTarget: goalTarget ?? this.goalTarget,
      goalFundedAt: identical(goalFundedAt, _kUnset)
          ? this.goalFundedAt
          : goalFundedAt as DateTime?,
      goalRedeemedAt: identical(goalRedeemedAt, _kUnset)
          ? this.goalRedeemedAt
          : goalRedeemedAt as DateTime?,
      goalRedeemedAmount: identical(goalRedeemedAmount, _kUnset)
          ? this.goalRedeemedAmount
          : goalRedeemedAmount as double?,
      maturityDate: maturityDate ?? this.maturityDate,
      linkedAccountId: linkedAccountId ?? this.linkedAccountId,
      creditLimit: creditLimit ?? this.creditLimit,
      statementDay: statementDay ?? this.statementDay,
      paymentDueDay: paymentDueDay ?? this.paymentDueDay,
      dueDaysAfterStatement: identical(dueDaysAfterStatement, _kUnset)
          ? this.dueDaysAfterStatement
          : dueDaysAfterStatement as int?,
      minimumRule: identical(minimumRule, _kUnset)
          ? this.minimumRule
          : minimumRule as CreditMinimumRule?,
      minimumFixedAmount: identical(minimumFixedAmount, _kUnset)
          ? this.minimumFixedAmount
          : minimumFixedAmount as double?,
      financeChargeRate: financeChargeRate ?? this.financeChargeRate,
      creditBrand: creditBrand ?? this.creditBrand,
      accountLast4: identical(accountLast4, _kUnset)
          ? this.accountLast4
          : accountLast4 as String?,
      billedWithAccountId: identical(billedWithAccountId, _kUnset)
          ? this.billedWithAccountId
          : billedWithAccountId as String?,
      unbilledInstallments: unbilledInstallments ?? this.unbilledInstallments,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
