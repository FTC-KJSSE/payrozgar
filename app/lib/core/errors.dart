/// Thrown by ApiClient for any non-2xx response. `code` is the backend's
/// stable error code; `message` is its own wording, used only as a fallback.
class ApiException implements Exception {
  ApiException({
    required this.code,
    required this.message,
    required this.status,
    this.fields = const {},
  });

  final String code;
  final String message;
  final int status;

  /// Field-level validation errors, from `detail.fields` on a 422.
  final Map<String, String> fields;

  String get userMessage => messageForCode(code, fallback: message);

  @override
  String toString() => 'ApiException($status $code)';
}

/// Every code the backend's AppError call sites and validation handler emit.
/// The test in errors_test.dart asserts each one has copy below.
const backendErrorCodes = <String>[
  'account_disabled',
  'account_exists',
  'already_finalized',
  'already_paid',
  'amount_out_of_range',
  'bad_credentials',
  'bad_month',
  'bad_paid_on',
  'bad_period',
  'forbidden',
  'has_payments',
  'invalid_ot_config',
  'invalid_token',
  'missing_filter',
  'no_account',
  'no_employees',
  'not_an_employee',
  'not_finalized',
  'not_found',
  'period_finalized',
  'period_not_ended',
  'phone_taken',
  'salary_amount_required',
  'too_many_attempts',
  'unauthorized',
  'validation_error',
];

const errorMessages = <String, String>{
  'account_disabled':
      'This account has been turned off. Ask the owner to re-enable it.',
  'account_exists': 'This employee already has a login.',
  'already_finalized': 'Payroll for this month is already finalised.',
  'already_paid':
      'This payment is already recorded. Reopen the month to change it.',
  'amount_out_of_range': 'The total for this employee is too large. Check their advances and additions for the month.',
  'bad_credentials': 'Wrong phone number or password.',
  'bad_month': 'That month does not look right.',
  'bad_paid_on':
      'The payment date must be within the pay period and not in the future.',
  'bad_period': 'That pay period does not look right.',
  'forbidden': 'Only the owner can do this.',
  'has_payments':
      'Payments are already recorded for this month, so it cannot be reopened.',
  'invalid_ot_config':
      'Set an overtime rate above zero before choosing a flat rate.',
  'invalid_token': 'Your session has expired. Please sign in again.',
  'missing_filter': 'Choose a month or a date first.',
  'no_account': 'This employee does not have a login yet.',
  'no_employees': 'Add an employee before running payroll.',
  'not_an_employee': 'This screen is for staff accounts.',
  'not_finalized': 'This month has not been finalised yet.',
  'not_found': 'We could not find that.',
  'period_finalized':
      'Payroll for this month is finalised. Reopen it before making changes.',
  'period_not_ended': 'You can finalise a month only after it has ended.',
  'phone_taken': 'That phone number is already registered.',
  'salary_amount_required':
      'Enter the new salary amount when you change the salary type.',
  'too_many_attempts': 'Too many wrong attempts. Try again in a little while.',
  'unauthorized': 'Please sign in to continue.',
  'validation_error': 'Please check the details you entered.',
};

String messageForCode(String code, {String? fallback}) =>
    errorMessages[code] ??
    fallback ??
    'Something went wrong. Please try again.';
