import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'attendance.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class AttendanceRow {
  AttendanceRow({
    required this.id,
    required this.employeeId,
    required this.date,
    required this.status,
    required this.leaveIsPaid,
    required this.otHours,
    required this.note,
  });

  factory AttendanceRow.fromJson(Map<String, dynamic> json) =>
      _$AttendanceRowFromJson(json);

  final int id;
  final int employeeId;

  @JsonKey(fromJson: dateFromJson, toJson: dateToJson)
  final DateTime date;

  /// 'present' | 'absent' | 'half_day' | 'leave'
  final String status;
  final bool leaveIsPaid;

  @JsonKey(fromJson: decimalFromJson, toJson: decimalToJson)
  final double otHours;

  final String? note;

  Map<String, dynamic> toJson() => _$AttendanceRowToJson(this);
}

/// One row of a bulk upsert. The backend rejects the whole payload if an
/// employee_id repeats, so callers must send at most one mark per employee.
@JsonSerializable(fieldRename: FieldRename.snake)
class AttendanceMark {
  AttendanceMark({
    required this.employeeId,
    required this.status,
    this.leaveIsPaid = false,
    this.otHours = 0,
    this.note,
  });

  factory AttendanceMark.fromJson(Map<String, dynamic> json) =>
      _$AttendanceMarkFromJson(json);

  final int employeeId;
  final String status;
  final bool leaveIsPaid;

  @JsonKey(toJson: decimalToJson)
  final double otHours;

  final String? note;

  Map<String, dynamic> toJson() => _$AttendanceMarkToJson(this);

  AttendanceMark copyWith({
    String? status,
    bool? leaveIsPaid,
    double? otHours,
  }) => AttendanceMark(
    employeeId: employeeId,
    status: status ?? this.status,
    leaveIsPaid: leaveIsPaid ?? this.leaveIsPaid,
    otHours: otHours ?? this.otHours,
    note: note,
  );
}
