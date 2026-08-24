import 'package:json_annotation/json_annotation.dart';

part 'business.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class Business {
  Business({
    required this.id,
    required this.name,
    required this.category,
    required this.phone,
    required this.address,
    required this.normalHoursPerDay,
    required this.recoveryEmail,
  });

  factory Business.fromJson(Map<String, dynamic> json) =>
      _$BusinessFromJson(json);

  final int id;
  final String name;
  final String category;
  final String phone;
  final String? address;
  final int normalHoursPerDay;
  final String? recoveryEmail;

  Map<String, dynamic> toJson() => _$BusinessToJson(this);
}
