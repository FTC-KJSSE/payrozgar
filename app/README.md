# PayRozgar — Flutter client

Owner and employee apps for the PayRozgar payroll backend. The owner records
attendance, runs payroll and tracks payments; an employee sees their own
attendance and payslips and nothing else.

## Running it

Start the backend first (from the repo root):

```bash
cd backend && .venv/bin/uvicorn app.main:app --port 8000
```

Then, from `app/`:

```bash
flutter run                              # Android emulator or a connected device
flutter run -d chrome --web-port=8080    # browser
```

The web port matters: the backend grants CORS only to the origins listed in
`CORS_ORIGINS` in `backend/.env`, which is `http://localhost:8080` by default. A
different port means every request is blocked by the browser.

## Pointing at another API

```bash
flutter run --dart-define=PAYROZGAR_API=https://api.example.com
flutter build apk --dart-define=PAYROZGAR_API=https://api.example.com
```

Without the define, the app uses `http://10.0.2.2:8000` on mobile (how the
Android emulator reaches the host's localhost) and `http://localhost:8000` on
web. A **physical** device reaches neither — pass the host machine's LAN IP.

Release builds must be given an `https` origin. Cleartext HTTP is permitted only
in debug builds, via `android/app/src/debug/res/xml/network_security_config.xml`;
release builds inherit Android's default, which blocks it outright, so a shipped
app cannot talk to an unencrypted API even if it is pointed at one.

## Layout

```
lib/
  core/       money.dart      paise <-> rupee formatting, the only place it happens
              errors.dart     backend error code -> user-facing copy
              api_client.dart Dio + the token-refresh interceptor
              token_store.dart, router.dart, providers.dart, theme.dart
  models/     json_serializable only; no freezed
  data/       one repository per backend resource
  features/   auth, shell, dashboard, employees, attendance, adjustments,
              payroll, payslip, settings, me
```

Two rules worth knowing before changing anything:

- **Money is integer paise everywhere.** No `double` ever holds an amount.
  Conversion happens only in `core/money.dart`, which parses rupee strings as
  integers rather than through `double` — `(1.005 * 100).round()` is 100, not
  101, and that is money quietly lost.
- **Role is checked in exactly one place**, the router's `redirect`. Login
  resolves the role once and the router picks a shell. No widget asks.

## Tests

```bash
flutter test
```

53 unit tests covering money formatting and parsing, error-code coverage, model
decoding against real captured backend payloads, the API client's refresh
behaviour, the attendance default-to-present merge, and payslip text.

There are **no widget tests in v1**, by design (spec §8). Screens are verified by
running them. Anything worth pinning is pulled out as a plain function and tested
directly — `buildEmployeeUpdatePayload` is the clearest example.

## Known gaps

These are backend limitations the client surfaces rather than hides:

- **No owner password reset.** There is no SMS or SMTP provider, so a locked-out
  owner has no automated recovery. The login screen says so instead of offering a
  dead "Forgot password?" link. Employee passwords are reset by the owner.
- **No payment correction.** Marking paid is refused on an already-paid item and a
  period cannot be reopened once anything in it is paid, so a mistyped reference
  cannot be fixed in the app. The mark-paid form warns before saving. The intended
  fix is a reversal endpoint (`DELETE /payroll/items/{id}/pay`) that clears the
  payment and writes its own audit row, rather than an overwrite.
- **A finalized month rejects all writes** — attendance, adjustments, and
  adjustment deletion all return `period_finalized`. Every one of those screens
  routes the owner to reopen the period.
- **Sharing a payslip** uses the platform share sheet, which does not exist in a
  headless browser; it is unverified on web and expected to work on device.
