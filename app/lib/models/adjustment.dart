import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'adjustment.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class Adjustment {
  Adjustment({
    required this.id,
    required this.employeeId,
    required this.kind,
    required this.amountPaise,
    required this.date,
    required this.reason,
    required this.createdAt,
  });

  factory Adjustment.fromJson(Map<String, dynamic> json) =>
      _$AdjustmentFromJson(json);

  final int id;
  final int employeeId;

  /// 'advance' | 'deduction' | 'addition' — all stored positive; the engine
  /// subtracts advances and deductions and adds additions.
  final String kind;
  final int amountPaise;

  @JsonKey(fromJson: dateFromJson, toJson: dateToJson)
  final DateTime date;

  final String? reason;

  /// Full timestamp (not just a date) — backend's AdjustmentOut.created_at.
  /// Uses json_serializable's built-in DateTime handling (full ISO-8601),
  /// distinct from the date-only `date` field above.
  final DateTime createdAt;

  Map<String, dynamic> toJson() => _$AdjustmentToJson(this);
}
