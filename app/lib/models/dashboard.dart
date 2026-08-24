import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'dashboard.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class FinalizedPeriod {
  FinalizedPeriod({
    required this.periodYear,
    required this.periodMonth,
    required this.totalPayablePaise,
    required this.unpaidCount,
    required this.unpaidTotalPaise,
  });

  factory FinalizedPeriod.fromJson(Map<String, dynamic> json) =>
      _$FinalizedPeriodFromJson(json);

  final int periodYear;
  final int periodMonth;
  final int totalPayablePaise;
  final int unpaidCount;
  final int unpaidTotalPaise;

  Map<String, dynamic> toJson() => _$FinalizedPeriodToJson(this);
}

@JsonSerializable(fieldRename: FieldRename.snake)
class Dashboard {
  Dashboard({
    required this.periodYear,
    required this.periodMonth,
    required this.payrollStatus,
    required this.activeEmployees,
    required this.totalPayablePaise,
    required this.markedToday,
    required this.monthOtHours,
    required this.lastFinalized,
  });

  factory Dashboard.fromJson(Map<String, dynamic> json) =>
      _$DashboardFromJson(json);

  final int periodYear;
  final int periodMonth;
  final String payrollStatus;
  final int activeEmployees;
  final int totalPayablePaise;
  final int markedToday;

  @JsonKey(fromJson: decimalFromJson, toJson: decimalToJson)
  final double monthOtHours;

  /// Null until the shop has finalised at least one month. Payment tracking
  /// lives here because the current month can never be finalised while running.
  final FinalizedPeriod? lastFinalized;

  Map<String, dynamic> toJson() => _$DashboardToJson(this);
}
