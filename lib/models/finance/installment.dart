import 'finance_category.dart';
import 'transaction_record.dart';

/// System category an installment charge falls back to when its plan has no
/// category of its own.
const String kInstallmentCategoryId = '__installment__';

/// The [kInstallmentCategoryId] category, created on first use.
FinanceCategory installmentFallbackCategory() => FinanceCategory(
      id: kInstallmentCategoryId,
      name: 'Installment',
      type: CategoryType.expense,
      icon: 'credit_card',
      colorHex: '#9C27B0',
    );

/// Who owns an installment's [Installment.startMonth] (Plan 068).
enum StartMonthSource {
  /// Worked out from the card's cycle, the purchase date and the deferral.
  /// The installment presenter recomputes it when any of them changes.
  computed,

  /// Set or kept by hand. Never recomputed.
  manual,

  /// A plan saved before this field whose month differs from the card's
  /// cycle. Not recomputed; listed until the user picks one month.
  review,
}

/// Parses a [StartMonthSource] name; null for a missing or unknown value, so
/// a plan saved before the field loads as "not decided yet".
StartMonthSource? startMonthSourceFromName(String? name) {
  for (final s in StartMonthSource.values) {
    if (s.name == name) return s;
  }
  return null;
}

/// copyWith sentinel: lets [Installment.copyWith] clear [paidForName] with an
/// explicit `null`, while leaving it out keeps the current value.
const Object _kUnset = Object();

// Represents a purchase split into equal monthly payments.
// Each month the installment is "due", and paying it creates a
// TransactionRecord with installmentId linking back to this installment.
//
// Examples: credit card 0% plans (3/6/12/24 months), SPayLater, BillEase.
class Installment {
  final String id;
  final String name; // "MacBook Pro 14"" / "Braces DP"
  final String accountId; // credit card / BNPL account being charged
  final double totalAmount; // original purchase price
  final double monthlyAmount; // amount per payment
  final int totalMonths; // total number of payments
  final String startMonth; // 'YYYY-MM' — first payment month
  final DateTime? purchaseDate; // date the installment purchase was made

  /// When the lender posted the purchase, if not [purchaseDate] (Plan 072):
  /// Shopee PayLater posts an order when it is received. A computed first
  /// payment month uses this date when it is set.
  final DateTime? postedDate;
  final int deferralMonths; // months first payment is deferred (0 = none)
  final double
      interestRate; // monthly add-on interest rate in percent (0.0 = 0% promo)
  final String? note;
  final String?
      categoryId; // category of the original purchase (e.g. tech, food)
  final bool isActive; // false = cancelled early

  /// The person this plan was bought for, who pays each month back. Null when
  /// the plan is your own. While set, every payment month has a receivable
  /// from this person (see `planInstallmentReceivables`).
  final String? paidForName;

  /// Who owns [startMonth]. Null on a plan saved before Plan 068 until the
  /// installment presenter's migration decides.
  final StartMonthSource? startMonthSource;
  final DateTime updatedAt;

  Installment({
    required this.id,
    required this.name,
    required this.accountId,
    required this.totalAmount,
    required this.monthlyAmount,
    required this.totalMonths,
    required this.startMonth,
    this.purchaseDate,
    this.postedDate,
    this.deferralMonths = 0,
    this.interestRate = 0.0,
    this.note,
    this.categoryId,
    this.isActive = true,
    this.paidForName,
    this.startMonthSource,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);

  /// True when the plan was bought for someone else ([paidForName] is set).
  bool get isPaidForSomeone => paidForName != null;

  /// Whether this installment incurs interest.
  bool get hasInterest => interestRate > 0;

  /// Monthly interest amount charged per payment period.
  double get monthlyInterest =>
      hasInterest ? (totalAmount * (interestRate / 100.0)) : 0.0;

  /// Total interest charged over the lifetime of the installment.
  double get totalInterest => monthlyInterest * totalMonths;

  /// Total payable amount (original purchase price / principal + total interest).
  double get totalPayable => totalAmount + totalInterest;

  /// Computes the suggested monthly payment for a [principal] amount split across [months]
  /// at a monthly add-on [monthlyRate] in percent.
  static double computeMonthlyAmount({
    required double principal,
    required int months,
    double monthlyRate = 0.0,
  }) {
    if (months <= 0) return principal;
    final monthlyPrincipal = principal / months;
    final monthlyInterest = principal * (monthlyRate / 100.0);
    return monthlyPrincipal + monthlyInterest;
  }

  // The 'YYYY-MM' key of the final payment month.
  String get endMonth => _offsetMonth(startMonth, totalMonths - 1);

  // Whether this installment has a payment due in [month].
  bool isDueIn(String month) =>
      isActive &&
      month.compareTo(startMonth) >= 0 &&
      month.compareTo(endMonth) <= 0;

  // The 'YYYY-MM' key for payment index [i] (0-based).
  String monthForIndex(int i) => _offsetMonth(startMonth, i);

  /// How many of this plan's monthly charges fall in or before [month] — the
  /// number a statement due in [month] should have billed by now. Zero before
  /// the first month, [totalMonths] from the last month on.
  int chargesDueBy(String month) {
    var n = 0;
    while (n < totalMonths && monthForIndex(n).compareTo(month) <= 0) {
      n++;
    }
    return n;
  }

  /// Deterministic id for this plan's [number]th charge (1-based), so two
  /// devices billing the same statement write the same ledger row.
  String chargeId(int number) => 'instchg_${id}_$number';

  /// The ledger record for one month of this plan billed onto its card: an
  /// outflow on [accountId] in the plan's category, which raises the card's
  /// balance and — being a non-purchase record linked by [installmentId] —
  /// counts toward [paidCount], releasing that month from the hold.
  TransactionRecord chargeRecord({
    required String recordId,
    required int number,
    required DateTime date,
    required String month,
    required String categoryId,
    double? amount,
    // The card the month is billed on, when it is not the plan's own account
    // (a plan on a sub-limit bills on its card).
    String? accountId,
  }) =>
      TransactionRecord(
        id: recordId,
        date: date,
        accountId: accountId ?? this.accountId,
        categoryId: categoryId,
        amount: amount ?? monthlyAmount,
        type: TransactionType.outflow,
        description: '$name — Installment $number/$totalMonths',
        month: month,
        installmentId: id,
      );

  /// How many payments have been recorded for this installment in [transactions].
  int paidCount(Iterable<TransactionRecord> transactions) => transactions
      .where((t) => t.installmentId == id && !t.isInstallment)
      .length;

  /// Remaining unpaid/unbilled payment periods.
  int remainingMonths(Iterable<TransactionRecord> transactions) =>
      (totalMonths - paidCount(transactions)).clamp(0, totalMonths);

  /// What this plan will still bill: [remainingMonths] × [monthlyAmount].
  ///
  /// Not remaining principal — [monthlyAmount] carries the add-on interest
  /// ([monthlyInterest]), so an interest-bearing plan holds principal AND the
  /// interest still to come. That is deliberate: it is what the issuer holds
  /// against the credit limit, and what the card's "owe" figure should show.
  double remainingAmount(Iterable<TransactionRecord> transactions) =>
      remainingMonths(transactions) * monthlyAmount;

  /// What the active plans on [accountId] will still bill, interest included
  /// (see [remainingAmount]).
  static double totalUnbilledForAccount(
    String accountId,
    Iterable<Installment> installments,
    Iterable<TransactionRecord> transactions,
  ) =>
      holdsByAccount(
        installments.where((i) => i.accountId == accountId),
        transactions,
      )[accountId] ??
      0.0;

  /// The credit hold of every account with an active plan: account id → what
  /// its plans will still bill, interest included (see [remainingAmount]).
  /// Accounts with no active plan are absent.
  ///
  /// [remainingAmount] stays the single source of the per-plan figure. Only
  /// the scan is indexed: transactions are grouped by `installmentId` once, so
  /// each plan reads its own records instead of every plan rescanning the
  /// whole ledger. That relies on [paidCount] counting only records linked to
  /// the plan by `installmentId` — which is what links a payment to a plan.
  static Map<String, double> holdsByAccount(
    Iterable<Installment> installments,
    Iterable<TransactionRecord> transactions,
  ) {
    final active = installments.where((i) => i.isActive).toList();
    if (active.isEmpty) return const {};
    final planIds = {for (final i in active) i.id};
    final byPlan = <String, List<TransactionRecord>>{};
    for (final t in transactions) {
      final id = t.installmentId;
      if (id != null && planIds.contains(id)) {
        (byPlan[id] ??= []).add(t);
      }
    }
    final holds = <String, double>{};
    for (final plan in active) {
      final remaining = plan.remainingAmount(byPlan[plan.id] ?? const []);
      holds[plan.accountId] = (holds[plan.accountId] ?? 0.0) + remaining;
    }
    return holds;
  }

  static String _offsetMonth(String monthKey, int months) {
    final date = DateTime.parse('$monthKey-01');
    final result = DateTime(date.year, date.month + months);
    return '${result.year}-${result.month.toString().padLeft(2, '0')}';
  }

  factory Installment.fromJson(Map<String, dynamic> json) {
    return Installment(
      id: json['id'] as String,
      name: json['name'] as String,
      accountId: json['accountId'] as String,
      totalAmount: (json['totalAmount'] as num).toDouble(),
      monthlyAmount: (json['monthlyAmount'] as num).toDouble(),
      // num, not int: a cloud round-trip can hand back 12.0.
      totalMonths: (json['totalMonths'] as num).toInt(),
      startMonth: json['startMonth'] as String,
      purchaseDate: json['purchaseDate'] != null
          ? DateTime.tryParse(json['purchaseDate'] as String)
          : null,
      postedDate: json['postedDate'] is String
          ? DateTime.tryParse(json['postedDate'] as String)
          : null,
      deferralMonths: (json['deferralMonths'] as num?)?.toInt() ?? 0,
      interestRate: (json['interestRate'] as num?)?.toDouble() ?? 0.0,
      note: json['note'] as String?,
      categoryId: json['categoryId'] as String?,
      isActive: json['isActive'] as bool? ?? true,
      paidForName: json['paidForName'] as String?,
      startMonthSource:
          startMonthSourceFromName(json['startMonthSource'] as String?),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'accountId': accountId,
        'totalAmount': totalAmount,
        'monthlyAmount': monthlyAmount,
        'totalMonths': totalMonths,
        'startMonth': startMonth,
        if (purchaseDate != null)
          'purchaseDate': purchaseDate!.toIso8601String(),
        if (postedDate != null) 'postedDate': postedDate!.toIso8601String(),
        if (deferralMonths > 0) 'deferralMonths': deferralMonths,
        if (interestRate > 0) 'interestRate': interestRate,
        'note': note,
        if (categoryId != null) 'categoryId': categoryId,
        'isActive': isActive,
        if (paidForName != null) 'paidForName': paidForName,
        if (startMonthSource != null)
          'startMonthSource': startMonthSource!.name,
        'updatedAt': updatedAt.toIso8601String(),
      };

  Installment copyWith({
    String? name,
    String? accountId,
    double? totalAmount,
    double? monthlyAmount,
    int? totalMonths,
    String? startMonth,
    DateTime? purchaseDate,
    Object? postedDate = _kUnset,
    int? deferralMonths,
    double? interestRate,
    String? note,
    String? categoryId,
    bool? isActive,
    Object? paidForName = _kUnset,
    StartMonthSource? startMonthSource,
    DateTime? updatedAt,
  }) {
    return Installment(
      id: id,
      name: name ?? this.name,
      accountId: accountId ?? this.accountId,
      totalAmount: totalAmount ?? this.totalAmount,
      monthlyAmount: monthlyAmount ?? this.monthlyAmount,
      totalMonths: totalMonths ?? this.totalMonths,
      startMonth: startMonth ?? this.startMonth,
      purchaseDate: purchaseDate ?? this.purchaseDate,
      postedDate: identical(postedDate, _kUnset)
          ? this.postedDate
          : postedDate as DateTime?,
      deferralMonths: deferralMonths ?? this.deferralMonths,
      interestRate: interestRate ?? this.interestRate,
      note: note ?? this.note,
      categoryId: categoryId ?? this.categoryId,
      isActive: isActive ?? this.isActive,
      paidForName: identical(paidForName, _kUnset)
          ? this.paidForName
          : paidForName as String?,
      startMonthSource: startMonthSource ?? this.startMonthSource,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
