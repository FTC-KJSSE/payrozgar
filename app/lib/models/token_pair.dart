import 'package:json_annotation/json_annotation.dart';

part 'token_pair.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class TokenPair {
  TokenPair({
    required this.accessToken,
    required this.refreshToken,
    required this.role,
  });

  factory TokenPair.fromJson(Map<String, dynamic> json) =>
      _$TokenPairFromJson(json);

  final String accessToken;
  final String refreshToken;

  /// 'owner' | 'employee' — selects the shell at login, once.
  final String role;

  Map<String, dynamic> toJson() => _$TokenPairToJson(this);
}
