import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'payroll.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class PayrollLine {
  PayrollLine({
    required this.itemId,
    required this.employeeId,
    required this.employeeName,
    required this.periodYear,
    required this.periodMonth,
    required this.basePaise,
    required this.presentDays,
    required this.absentDays,
    required this.halfDays,
    required this.paidLeaveDays,
    required this.unpaidLeaveDays,
    required this.dayRatePaise,
    required this.otHours,
    required this.otRatePaise,
    required this.otAmountPaise,
    required this.additionsPaise,
    required this.advancesPaise,
    required this.deductionsPaise,
    required this.netPaise,
    required this.paymentStatus,
    required this.paidOn,
    required this.method,
    required this.reference,
  });

  factory PayrollLine.fromJson(Map<String, dynamic> json) =>
      _$PayrollLineFromJson(json);

  /// Null on a draft line — a draft is computed, never stored.
  final int? itemId;
  final int employeeId;
  final String employeeName;

  /// Null on a draft line; the period endpoint carries the label instead.
  final int? periodYear;
  final int? periodMonth;

  final int basePaise;
  final int presentDays;
  final int absentDays;
  final int halfDays;
  final int paidLeaveDays;
  final int unpaidLeaveDays;
  final int dayRatePaise;

  @JsonKey(fromJson: decimalFromJson, toJson: decimalToJson)
  final double otHours;

  final int otRatePaise;
  final int otAmountPaise;
  final int additionsPaise;
  final int advancesPaise;
  final int deductionsPaise;
  final int netPaise;

  /// 'unpaid' | 'paid'
  final String paymentStatus;

  @JsonKey(fromJson: nullableDateFromJson, toJson: nullableDateToJson)
  final DateTime? paidOn;

  final String? method;
  final String? reference;

  bool get isDraft => itemId == null;
  bool get isPaid => paymentStatus == 'paid';

  Map<String, dynamic> toJson() => _$PayrollLineToJson(this);
}

@JsonSerializable(fieldRename: FieldRename.snake)
class PayrollPeriod {
  PayrollPeriod({
    required this.year,
    required this.month,
    required this.status,
    required this.fullyPaid,
    required this.totalNetPaise,
    required this.items,
  });

  factory PayrollPeriod.fromJson(Map<String, dynamic> json) =>
      _$PayrollPeriodFromJson(json);

  final int year;
  final int month;

  /// 'draft' | 'finalized'
  final String status;
  final bool fullyPaid;
  final int totalNetPaise;
  final List<PayrollLine> items;

  bool get isFinalized => status == 'finalized';

  Map<String, dynamic> toJson() => _$PayrollPeriodToJson(this);
}
