# PayRozgar — Design Spec

**Date:** 2026-08-22
**Status:** Approved for planning
**Stack:** Flutter (mobile) + FastAPI + PostgreSQL

## 1. Context and decisions

PayRozgar is a payroll, attendance and overtime tool for small owner-operated
Indian businesses. This spec replaces the existing vanilla-JS PWA prototype in
this repository, which is a localStorage demo with seeded data and no backend.

Decisions taken during brainstorming:

| Question | Decision |
|---|---|
| Purpose | Real product for real shops |
| Roles | Owner **and** employee logins from v1 |
| Connectivity | Online-only; clear errors and retry when offline |
| Auth | Phone + password, implemented in FastAPI (no third-party auth) |
| Salary models | Monthly fixed and daily wage. No hourly, no piece rate |
| Monthly day rate | Monthly salary / actual days in that month |
| Overtime | Per employee: flat rupees-per-hour **or** multiplier |
| Payslip | In-app screen, shared as formatted text/image. No PDF in v1 |
| Hosting | Provider-neutral: Docker + env config, host chosen at deploy time |
| Existing PWA | Deleted; recoverable from git history |

### Out of scope for v1

Offline mode, PDF payslips, hourly and piece-rate salaries, leave balances,
carry-forward of unrecovered advances, multi-branch, multiple managers,
WhatsApp/SMS integration, tax and statutory filing, expense tracking.

## 2. Architecture

Monorepo:

```
backend/     FastAPI + SQLAlchemy 2.0 + Alembic + PostgreSQL
app/         Flutter, Riverpod, Dio, go_router
docs/        this spec and the implementation plan
```

Provider-neutral deployment: the backend is a Dockerfile plus
`docker-compose.yml` for local Postgres, configured entirely through
environment variables. No managed-service SDKs in application code.

### Cross-cutting rules

**Money is integer paise.** Every monetary column, field and API value is an
integer number of paise. No floats anywhere in the money path. Formatting to
rupees happens only in Flutter (`core/money.dart`).

**Tenancy is enforced in one place.** Every table carries `business_id`. It is
never accepted from the client. A FastAPI dependency resolves it from the JWT
and injects it into every query. This single choke point is what satisfies the
acceptance criterion "unauthorized users cannot access another business's
payroll data".

**Audit everything that touches money or payroll state.** Employee salary
changes, adjustments, finalize, reopen and payment marking all write an
`audit_log` row in the same transaction as the change.

## 3. Data model

Employee and user account are deliberately separate tables. An `employee` is a
payroll subject that exists whether or not that person ever logs in, and must
survive deactivation because payroll history references it. A `user_account`
is a login: the owner has one, an employee has one only if the owner creates it.

```
business        id, name, category, phone, address,
                normal_hours_per_day (default 8),
                recovery_email (nullable), created_at

user_account    id, business_id, phone UNIQUE, password_hash,
                role[owner|employee], employee_id (null for owner),
                is_active, created_at

employee        id, business_id, name, phone, designation, joining_date,
                salary_type[monthly|daily], salary_amount_paise,
                ot_mode[flat|multiplier], ot_rate_paise, ot_multiplier,
                is_active, deactivated_at

attendance      id, business_id, employee_id, date,
                status[present|absent|half_day|leave], leave_is_paid,
                clock_in, clock_out, ot_hours, note
                UNIQUE(employee_id, date)

adjustment      id, business_id, employee_id,
                kind[advance|deduction|addition], amount_paise, date,
                reason, created_by, created_at

payroll_run     id, business_id, period_year, period_month,
                status[finalized], finalized_by, finalized_at
                -- 'finalized' is the only stored state; drafts are computed
                -- and full payment is derived from payroll_item rows
                UNIQUE(business_id, period_year, period_month)

payroll_item    id, run_id, employee_id,
                base_paise, present_days, absent_days, half_days,
                paid_leave_days, unpaid_leave_days, day_rate_paise,
                ot_hours, ot_rate_paise, ot_amount_paise,
                additions_paise, advances_paise, deductions_paise,
                net_paise,
                payment_status[unpaid|paid], paid_on, method, reference

audit_log       id, business_id, actor_user_id, action, entity, entity_id,
                detail jsonb, created_at
```

### Three modelling choices worth stating

**Overtime has no table.** OT hours live on the attendance row. Overtime always
occurs on a date and attendance is already unique per employee per date; a
separate table adds a join and a second uniqueness problem for no benefit.
Recording OT for a day with no attendance row creates that row. Manual overtime
*money* adjustments are `adjustment` rows of kind `addition`.

**Draft payroll is never stored.** A `payroll_run` row exists only once
finalized. Draft payroll is computed on demand from source records. This avoids
the stale-draft bug class, where an owner generates payroll, then corrects an
attendance mistake, and the stored draft silently disagrees with reality.

**`payroll_item` freezes values, not references.** A finalized payslip renders
entirely from its own row and never reads `employee` or `attendance` again.
Raising a salary in June therefore cannot retroactively alter March's payslip.

## 4. Payroll engine

A single pure function, no database access and no I/O:

```python
compute_payroll(employee, attendance_rows, adjustments, year, month, business)
    -> PayrollItemSnapshot
```

Draft view and finalize call the same function, so what the owner reviews is
byte-for-byte what gets stored.

### Monthly staff use a deduction model

Start from full salary and subtract only what is explicitly marked. Shop owners
do not mark weekly offs as "present"; under an accrual model those days would
silently dock four days of pay every month. Unmarked days are paid.

```
day_rate = salary_amount / days_in_month            # actual days in the month
base     = salary_amount
           - day_rate * (absent_days + unpaid_leave_days)
           - day_rate * 0.5 * half_days
           - day_rate * days_outside_employment_window
```

### Daily-wage staff use an accrual model

```
base = daily_wage * (present_days + paid_leave_days + 0.5 * half_days)
```

Absences and unpaid leave simply earn nothing; no deduction term is needed.

### Employment window

`days_outside_employment_window` counts days in the period that fall before
`joining_date` or after `deactivated_at`. This handles mid-month joiners and
mid-month deactivations without a special case in either model.

Attendance rows are filtered to the employment window before their statuses are
counted. Without this, a day that is both outside the window and marked absent
is deducted twice — once as an absence and once as an unemployed day. Nobody can
be absent from a job they had not yet started.

When the days off cover the entire period, the deduction is the exact salary
rather than `day_rate_paise x days`. Because the day rate is rounded to whole
paise, the product falls a few paise short of the salary (48,387 x 31 =
1,499,997), which would otherwise pay a few paise to someone who did no work at
all.

### Overtime

```
ot_mode = flat:        ot_amount = ot_hours * ot_rate_paise
ot_mode = multiplier:  ot_amount = ot_hours
                                   * (day_rate / business.normal_hours_per_day)
                                   * ot_multiplier
```

### Net pay

```
net = base + ot_amount + additions - advances - deductions
```

**Arithmetic:** `decimal.Decimal` throughout, quantized to whole paise with
`ROUND_HALF_UP`. The rounded `day_rate_paise` is the unit of account for every
derived figure — deductions are `day_rate_paise x days`, and the overtime
multiplier path derives its rate from `day_rate_paise` too. This is what makes
the payslip self-consistent: an owner who recomputes any line from the printed
day rate gets the printed answer. Rounding an unrounded day rate once at the end
would be marginally more precise and would print totals that do not match their
own line items.

**Negative net is permitted.** If an advance exceeds the month's earnings the
owner sees a negative figure rendered in red. Carry-forward to the next month is
stateful and out of scope for v1; the owner resolves it by editing the advance.

## 5. API

Errors use one shape everywhere: `{code, message, detail}`. Flutter maps `code`
to user-facing strings in a single file, which also makes localisation a
one-file change later. This includes Pydantic validation failures: a
`RequestValidationError` handler renders them as
`{"code": "validation_error", ..., "detail": {"fields": [...]}}` rather than
FastAPI's default body, so the client has exactly one error-parsing path.

### Auth

Access token 15 minutes, refresh token 30 days, both JWT. Argon2 password
hashing. There is no token-revocation table: `user_account.is_active` is checked
at refresh, which revokes a deactivated employee's access within 15 minutes at
zero schema cost. Login is rate-limited per phone number.

Login must not reveal which phone numbers are registered. Returning the same
error code is not sufficient on its own: if an unknown phone short-circuits
before Argon2 runs, the response arrives about eleven times faster and the
timing alone enumerates every registered number. The unknown-phone path
therefore verifies the supplied password against a fixed dummy hash so both
paths cost the same.

Registration pre-checks the phone for a clean 409, but the `UNIQUE` constraint
on `user_account.phone` is the real guarantee: two interleaved registrations can
both pass the pre-check, so the resulting `IntegrityError` is caught and
returned as the same 409 rather than escaping as a 500.

```
POST /auth/register-business    business + owner account, one transaction
POST /auth/login                {phone, password} -> access, refresh
POST /auth/refresh
```

### Owner endpoints

```
GET   PATCH  /business
GET   POST   /employees
GET   PATCH  /employees/{id}
POST         /employees/{id}/deactivate
POST         /employees/{id}/account
POST         /employees/{id}/account/reset-password
GET          /attendance?month=YYYY-MM | ?date=YYYY-MM-DD
PUT          /attendance                    bulk upsert: one day, many employees
GET   POST   /adjustments
DELETE       /adjustments/{id}
GET          /payroll/{year}/{month}        draft, or snapshot if finalized
POST         /payroll/{year}/{month}/finalize
POST         /payroll/{year}/{month}/reopen
POST         /payroll/items/{id}/pay
GET          /dashboard
```

### Employee endpoints

Three read-only endpoints rather than role-branching inside the owner's:

```
GET /me
GET /me/attendance?month=YYYY-MM
GET /me/payslips
GET /me/payslips/{id}
```

### Correctness at the boundaries

- `PUT /attendance` is `INSERT ... ON CONFLICT (employee_id, date) DO UPDATE`.
  The database enforces one attendance row per employee per day.
- Finalize runs in one transaction against
  `UNIQUE(business_id, period_year, period_month)`; a double-tapped button
  cannot create two runs. The pre-check for an existing run is only a fast
  path — two concurrent finalize requests can both pass it, so the resulting
  `IntegrityError` is caught and returned as the same 409 rather than escaping
  as a 500. The same applies anywhere a pre-check guards a `UNIQUE` column:
  registration, employee-account creation, and finalize all share this shape.
- Reopen deletes the run and its items and writes the audit row atomically.
- Marking paid sets `payment_status`, `paid_on`, `method`, `reference` and
  writes an audit row.
- A run has no `paid` status of its own. "Fully paid" is derived from whether
  every `payroll_item` in the run is paid, so the two can never disagree.

`GET /dashboard` returns, for the current period: active employee count, total
computed payable, count and total of unpaid items, today's attendance-marked
count, and month-to-date overtime hours.

## 6. Flutter application

```
app/lib/
  main.dart
  core/       api_client.dart   Dio + auth refresh interceptor
              router.dart       go_router
              theme.dart
              money.dart        paise <-> rupee formatting, single source
              errors.dart       error code -> user-facing message
  models/     json_serializable only; no freezed
  data/       one repository per resource
  features/   auth/ dashboard/ employees/ attendance/ adjustments/
              payroll/ payslip/ settings/ me/
```

State management is Riverpod `AsyncNotifier`. Tokens are stored in
`flutter_secure_storage`. Payslips are shared with `share_plus`.

`freezed` is deliberately not used: for roughly eight models it is a
`build_runner` cost with no offsetting benefit.

### Role-based shells

Login resolves the role, and the role selects one of two shells. Role checks do
not appear in individual widgets.

- **Owner:** Dashboard, Employees, Attendance, Payroll, Settings
- **Employee:** Attendance, Payslips, Profile

### The attendance screen

This screen determines whether the product is used at all. It is a date selector
and one row per active employee with a P / A / H / L segmented control
defaulting to Present, and a single Save that issues one bulk upsert. An owner
marking twelve people must be able to finish in under thirty seconds without
entering a dialog or scrolling horizontally. Overtime hours are an optional
inline field on the row, collapsed by default.

## 7. Non-functional requirements

- **Usability:** mobile-first, Indian currency and date formats, minimal steps
  for the daily attendance task.
- **Performance:** payroll computation for 100 employees completes in well under
  a second; it is arithmetic over at most ~3,100 attendance rows.
- **Reliability:** payroll operations are transactional; duplicate payroll and
  duplicate attendance are prevented by database constraints.
- **Security:** Argon2 hashing, TLS in transit, tenancy enforced by dependency,
  audit trail on payroll changes, employee data limited to product needs.

### Known gap: owner password reset

With no SMS provider, a locked-out owner has no automated recovery path. The
`business.recovery_email` column exists from the first migration; the reset flow
over SMTP is deferred and tracked as the first post-v1 item. Employee password
resets are performed by the owner and need no external service.

## 8. Testing

- `tests/test_payroll.py` is table-driven over the engine: monthly with
  absences, monthly mid-month joiner, monthly mid-month deactivation, daily
  wage, both overtime modes, half-days, paid vs unpaid leave, negative net,
  February vs a 31-day month, and rounding where line items must sum to net.
- API tests cover auth, token refresh, and tenancy isolation — asserting
  explicitly that business A cannot read business B's data — plus
  finalize/reopen/pay.
- No Flutter widget tests in v1.

## 9. Acceptance criteria

- Owner registers a business and logs in with phone and password.
- Owner adds, edits and deactivates employees; deactivated employees retain
  payroll history.
- Attendance is recorded per employee per date, with duplicates impossible.
- Overtime hours are recorded and priced by flat rate or multiplier.
- Advances, deductions and additions are recorded with amount, date and reason.
- Payroll is computed for a period and reviewed before finalization.
- Net pay follows the configured salary model and the rules in section 4.
- Owner finalizes payroll, marks individual employees paid, and can reopen a
  finalized period.
- A pay statement can be viewed and shared as text.
- An employee logs in and sees their own attendance, overtime and payslips.
- A user of business A cannot read any data belonging to business B.
