# API reference

Base URL in development: `http://localhost:8000`. Interactive docs are served
at `/docs` (FastAPI generates them from the same schemas described here).

## Conventions

**Auth.** Every endpoint except `/health`, `/auth/*` requires
`Authorization: Bearer <access_token>`. Routes marked **owner** return 403
(`forbidden`) for a staff account; `/me/*` returns 403 (`not_an_employee`) for
an owner.

**Tenancy.** No endpoint takes a business id. It comes from the token.

**Money.** All amounts are integer **paise**.

**Dates** are `YYYY-MM-DD`. A `month` query parameter is `YYYY-MM`.

**Errors.** Always this shape, whatever went wrong:

```json
{ "code": "period_finalized", "message": "Human sentence.", "detail": {} }
```

A 422 from schema validation uses `code: "validation_error"` and fills
`detail.fields` with `[{"field": "...", "message": "..."}]`.

---

## Auth

### `POST /auth/register-business` → 201

Creates the business and its owner account in one call, and signs you in.

```json
{ "business_name": "Sharma Kirana", "category": "grocery",
  "owner_phone": "9876543210", "password": "secret1", "address": "optional" }
```

→ `{ "access_token": "…", "refresh_token": "…", "role": "owner" }`

`409 phone_taken` if the number is already registered.

### `POST /auth/login`

`{ "phone": "…", "password": "…" }` → the same token pair.

* `401 bad_credentials` — wrong password **or** unknown number (deliberately
  indistinguishable, in body and in response time)
* `429 too_many_attempts` — 5 failures locks the account for 15 minutes
* `401 account_disabled`

### `POST /auth/refresh`

`{ "refresh_token": "…" }` → a fresh pair. `401 invalid_token` if malformed,
expired, or not a refresh token; `401 account_disabled` if the account was
turned off.

---

## Business — **owner**

### `GET /business`

```json
{ "id": 1, "name": "…", "category": "…", "phone": "…", "address": null,
  "normal_hours_per_day": 8, "recovery_email": null }
```

### `PATCH /business`

Any subset of `name`, `category`, `phone`, `address`, `normal_hours_per_day`
(1–24), `recovery_email`. **Unknown fields are rejected** (422) rather than
silently ignored — a typo'd key returning 200 would be a lie about a correction
the owner believes was applied.

### `GET /dashboard`

```json
{ "period_year": 2026, "period_month": 8, "payroll_status": "draft",
  "active_employees": 4, "total_payable_paise": 5200000,
  "marked_today": 4, "month_ot_hours": "6.50",
  "last_finalized": { "period_year": 2026, "period_month": 7,
    "total_payable_paise": 5100000, "unpaid_count": 1,
    "unpaid_total_paise": 1500000 } }
```

`total_payable_paise` is the current month, recomputed live. Payment chasing
lives under `last_finalized`, because the current month can never be finalized
while it is still running.

---

## Employees — **owner**

### `GET /employees?include_inactive=false`

Array of employee objects, ordered by name:

```json
{ "id": 7, "name": "Ravi", "phone": null, "designation": "Helper",
  "joining_date": "2026-01-15", "salary_type": "monthly",
  "salary_amount_paise": 1500000, "ot_mode": "flat", "ot_rate_paise": 5000,
  "ot_multiplier": "1.00", "is_active": true, "has_login": false }
```

### `POST /employees` → 201

Required: `name`, `joining_date`, `salary_type`, `salary_amount_paise`.
Optional: `phone`, `designation`, `ot_mode` (default `flat`), `ot_rate_paise`,
`ot_multiplier`.

`422 invalid_ot_config` if `ot_mode` is `flat` and the rate is not above zero.

### `GET /employees/{id}` · `PATCH /employees/{id}`

PATCH takes any subset of the create fields, and rejects unknown ones.

* `422 salary_amount_required` — changing `salary_type` without also sending the
  new amount. ₹15,000 read as a *daily* wage is a 30×-class error reported as a
  success, so the pair must move together.
* `422 invalid_ot_config` — validated against the **merged** result, so setting
  `ot_mode: "flat"` while a stale zero rate sits in the row is caught.
* `404 not_found` — including for a row that belongs to another business.

### `POST /employees/{id}/deactivate` · `POST /employees/{id}/reactivate`

Deactivate sets `is_active = false`, stamps `deactivated_at` with today, and
disables the linked login. Reactivate undoes all three — without it a misclick
would be unrecoverable, since there is no delete and recreating the login 409s.

### `POST /employees/{id}/account` → 201

`{ "phone": "…", "password": "…" }` — creates a staff login for this employee.
`409 account_exists`, `409 phone_taken`.

### `POST /employees/{id}/account/reset-password`

`{ "password": "…" }`. Also clears the lockout counter. `404 no_account`.

---

## Attendance — **owner**

### `GET /attendance?month=2026-03` or `?date=2026-03-04`

Optional `employee_id`. One of `month` or `date` is required
(`400 missing_filter`); a malformed month is `400 bad_month`.

### `PUT /attendance`

Bulk upsert for one day — the shape the attendance screen posts.

```json
{ "date": "2026-03-04",
  "marks": [ { "employee_id": 7, "status": "present", "ot_hours": "2.0" },
             { "employee_id": 8, "status": "leave", "leave_is_paid": true,
               "note": "wedding" } ] }
```

`status` is `present` | `absent` | `half_day` | `leave`; `ot_hours` is 0–24.
Re-marking a day overwrites it.

* `422` if the same `employee_id` appears twice in `marks`
* `404 not_found` if any employee is not yours — ownership of **every** mark is
  checked before anything is written, so one bad id cannot half-apply the day
* `409 period_finalized` if that month's payroll is frozen

---

## Adjustments — **owner**

### `GET /adjustments?month=2026-03&employee_id=7`

Both filters optional. Newest first.

### `POST /adjustments` → 201

```json
{ "employee_id": 7, "kind": "advance", "amount_paise": 200000,
  "date": "2026-03-10", "reason": "advance for rent" }
```

`kind` is `advance` | `deduction` | `addition`; `amount_paise` is positive and
at most 2,147,483,647. `409 period_finalized`.

### `DELETE /adjustments/{id}`

`404 not_found`, `409 period_finalized`.

---

## Payroll — **owner**

### `GET /payroll/{year}/{month}`

Returns the finalized run if one exists, otherwise a freshly computed draft.

```json
{ "year": 2026, "month": 3, "status": "draft", "fully_paid": false,
  "total_net_paise": 4300000,
  "items": [ { "item_id": null, "employee_id": 7, "employee_name": "Ravi",
    "period_year": null, "period_month": null,
    "base_paise": 1403226, "present_days": 20, "absent_days": 2,
    "half_days": 0, "paid_leave_days": 0, "unpaid_leave_days": 0,
    "day_rate_paise": 48387, "ot_hours": "10.00", "ot_rate_paise": 9073,
    "ot_amount_paise": 90730, "additions_paise": 0, "advances_paise": 200000,
    "deductions_paise": 0, "net_paise": 1293956,
    "payment_status": "unpaid", "paid_on": null, "method": null,
    "reference": null } ] }
```

`item_id` is `null` on a draft line — there is no stored row to point at.
`400 bad_period` outside month 1–12 / year 2000–2100.

### `POST /payroll/{year}/{month}/finalize`

Freezes the period: writes a `payroll_run` and one immutable item per employee.

* `409 period_not_ended` — the period must be over
* `409 already_finalized`
* `400 no_employees`
* `422 amount_out_of_range` — names the employee whose totals overflow int32

### `POST /payroll/{year}/{month}/reopen`

Deletes the run (cascading to its items) and returns the recomputed draft.

* `409 not_finalized`
* `409 has_payments` — **any** item marked paid blocks the reopen

### `POST /payroll/items/{item_id}/pay`

```json
{ "paid_on": "2026-04-02", "method": "UPI", "reference": "TXN123" }
```

* `404 not_found`, `409 already_paid`
* `422 bad_paid_on` — before the period started, or in the future

**This is one-way.** There is no un-pay endpoint; see
[limitations](limitations.md).

---

## Employee self-service — **employee**

Owners get `403 not_an_employee` on all four. The employee id comes from the
account behind the token, never from the request.

| Endpoint | Returns |
|----------|---------|
| `GET /me` | the caller's own employee record |
| `GET /me/attendance?month=2026-03` | their attendance for that month |
| `GET /me/payslips` | every finalized payslip, newest period first |
| `GET /me/payslips/{item_id}` | one payslip; `404 not_found` if it isn't theirs |

---

## `GET /health`

`{"status": "ok"}`. No auth.

---

## Error codes

| Code | Status | Meaning |
|------|--------|---------|
| `validation_error` | 422 | schema validation; see `detail.fields` |
| `unauthorized` | 401 | no bearer token |
| `invalid_token` | 401 | malformed/expired/wrong-type token — the only code the client auto-refreshes on |
| `account_disabled` | 401 | account turned off |
| `bad_credentials` | 401 | wrong phone or password |
| `too_many_attempts` | 429 | locked for 15 minutes |
| `forbidden` | 403 | owner-only route |
| `not_an_employee` | 403 | employee-only route |
| `not_found` | 404 | absent, or not yours |
| `no_account` | 404 | employee has no login |
| `phone_taken` | 409 | number already registered |
| `account_exists` | 409 | employee already has a login |
| `period_finalized` | 409 | write into a frozen month |
| `already_finalized` | 409 | finalize twice |
| `not_finalized` | 409 | reopen a draft |
| `period_not_ended` | 409 | finalize a month still running |
| `has_payments` | 409 | reopen after a payment |
| `already_paid` | 409 | pay an item twice |
| `no_employees` | 400 | nobody to pay |
| `bad_period` | 400 | year/month out of range |
| `bad_month` | 400 | malformed `month` parameter |
| `missing_filter` | 400 | neither `month` nor `date` given |
| `bad_paid_on` | 422 | payment date outside the allowed window |
| `salary_amount_required` | 422 | salary type changed without an amount |
| `invalid_ot_config` | 422 | flat overtime rate not above zero |
| `amount_out_of_range` | 422 | snapshot overflows an int32 column |

`app/lib/core/errors.dart` holds the user-facing copy for every one of these,
and a test asserts the list stays in sync.
