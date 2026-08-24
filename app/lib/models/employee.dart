import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'employee.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class Employee {
  Employee({
    required this.id,
    required this.name,
    required this.phone,
    required this.designation,
    required this.joiningDate,
    required this.salaryType,
    required this.salaryAmountPaise,
    required this.otMode,
    required this.otRatePaise,
    required this.otMultiplier,
    required this.isActive,
    required this.hasLogin,
  });

  factory Employee.fromJson(Map<String, dynamic> json) =>
      _$EmployeeFromJson(json);

  final int id;
  final String name;
  final String? phone;
  final String? designation;

  @JsonKey(fromJson: dateFromJson, toJson: dateToJson)
  final DateTime joiningDate;

  /// 'monthly' | 'daily'
  final String salaryType;
  final int salaryAmountPaise;

  /// 'flat' | 'multiplier'
  final String otMode;
  final int otRatePaise;

  @JsonKey(fromJson: decimalFromJson, toJson: decimalToJson)
  final double otMultiplier;

  final bool isActive;
  final bool hasLogin;

  Map<String, dynamic> toJson() => _$EmployeeToJson(this);
}
