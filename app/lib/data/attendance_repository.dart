import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/providers.dart';
import '../models/attendance.dart';
import '../models/converters.dart';

final attendanceRepositoryProvider = Provider(
  (ref) => AttendanceRepository(ref.watch(apiClientProvider)),
);

class AttendanceRepository {
  AttendanceRepository(this._api);
  final ApiClient _api;

  Future<List<AttendanceRow>> forDate(DateTime date) async {
    final body = await _api.get(
      '/attendance',
      query: {'date': dateToJson(date)},
    );
    return (body as List)
        .map((e) => AttendanceRow.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<AttendanceRow>> forMonth(String month) async {
    final body = await _api.get('/attendance', query: {'month': month});
    return (body as List)
        .map((e) => AttendanceRow.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<AttendanceRow>> save(
    DateTime date,
    List<AttendanceMark> marks,
  ) async {
    final body = await _api.put(
      '/attendance',
      body: {
        'date': dateToJson(date),
        'marks': marks.map((m) => m.toJson()).toList(),
      },
    );
    return (body as List)
        .map((e) => AttendanceRow.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}
