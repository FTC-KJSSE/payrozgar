# Data model

PostgreSQL, defined in `backend/app/db/models.py`, migrated by Alembic
(`backend/alembic/versions/`). Every `*_paise` column is a plain **INTEGER**, so
no single amount may exceed 2,147,483,647 paise (₹21,474,836.47) — the Pydantic
schemas enforce that bound at the edge so it surfaces as a 422 rather than a 500.

```text
business ─┬─ user_account ── (employee_id, for staff logins)
          ├─ employee ──┬── attendance
          │             ├── adjustment
          │             └── payroll_item ── payroll_run ── business
          └─ audit_log
```

## business

The tenant. Everything else hangs off it.

| Column | Type | Notes |
|--------|------|-------|
| `id` | PK | |
| `name` | varchar(120) | |
| `category` | varchar(60) | free text; the client offers a list |
| `phone` | varchar(20) | the owner's number at registration |
| `address` | varchar(255) | nullable |
| `normal_hours_per_day` | int, default 8 | divisor for multiplier-mode overtime |
| `recovery_email` | varchar(255) | nullable, recorded but **not used** — see [limitations](limitations.md) |
| `created_at` | timestamptz | server default |

## user_account

A login. Either the owner or a member of staff.

| Column | Type | Notes |
|--------|------|-------|
| `business_id` | FK business, indexed | the tenant, taken from here into every request |
| `phone` | varchar(20), **unique**, indexed | the username |
| `password_hash` | varchar(255) | Argon2 |
| `role` | varchar(10) | `owner` \| `employee` |
| `employee_id` | FK employee, nullable | set for staff, null for the owner |
| `is_active` | bool, default true | false blocks login *and* refresh |
| `failed_attempts` | int, default 0 | reset on success or password reset |
| `locked_until` | timestamptz, nullable | 15 minutes after the 5th failure |

The unique constraint on `phone` is the source of truth for "this number is
taken" — the pre-checks in the routes are an optimisation, and an
`IntegrityError` from a concurrent registration is caught and turned into the
same 409.

## employee

| Column | Type | Notes |
|--------|------|-------|
| `business_id` | FK business, indexed | |
| `name` | varchar(120) | |
| `phone` / `designation` | nullable | |
| `joining_date` | date | days before this are outside the employment window |
| `salary_type` | varchar(10) | `monthly` \| `daily` — read [payroll.md](payroll.md) |
| `salary_amount_paise` | int | monthly salary **or** daily wage, per `salary_type` |
| `ot_mode` | varchar(12), default `flat` | `flat` \| `multiplier` |
| `ot_rate_paise` | int, default 0 | used when `ot_mode = flat`; must be > 0 |
| `ot_multiplier` | numeric(4,2), default 1.00 | used when `ot_mode = multiplier`; 1.00–9.99 |
| `is_active` | bool, default true | |
| `deactivated_at` | date, nullable | end of the employment window |

There is no delete. Deactivation sets `is_active = false` and stamps
`deactivated_at` (and disables the linked login); reactivation clears both.

## attendance

One row per employee per day. **Absence of a row is not absence of the
employee** — for monthly staff an unmarked day is paid.

| Column | Type | Notes |
|--------|------|-------|
| `business_id`, `employee_id`, `date` | FKs + date, all indexed | |
| `status` | varchar(10) | `present` \| `absent` \| `half_day` \| `leave` |
| `leave_is_paid` | bool, default false | only meaningful when `status = leave` |
| `clock_in` / `clock_out` | time, nullable | recorded, not used by the engine |
| `ot_hours` | numeric(5,2), default 0 | 0–24, validated at the schema |
| `note` | varchar(255), nullable | |

**`uq_attendance_employee_date`** — unique on `(employee_id, date)`. The bulk
upsert relies on it by name for `ON CONFLICT DO UPDATE`, so re-marking a day
overwrites rather than duplicating.

## adjustment

| Column | Type | Notes |
|--------|------|-------|
| `business_id`, `employee_id` | FKs, indexed | |
| `kind` | varchar(10) | `advance` \| `deduction` \| `addition` |
| `amount_paise` | int | always **positive**; the kind decides the sign |
| `date` | date, indexed | decides which month it lands in |
| `reason` | varchar(255), nullable | |
| `created_by` | FK user_account | |
| `created_at` | timestamptz | |

## payroll_run

One per finalized month per business.

| Column | Type | Notes |
|--------|------|-------|
| `business_id` | FK, indexed | |
| `period_year`, `period_month` | int | |
| `status` | varchar(12), default `finalized` | |
| `finalized_by` | FK user_account | |
| `finalized_at` | timestamptz | |

**`uq_payroll_period`** — unique on `(business_id, period_year, period_month)`.
A double-tapped finalize on a slow connection loses on this constraint and gets
the same `already_finalized` 409.

Items are loaded `ORDER BY employee_name`, matching the draft's SQL ordering —
one Postgres collation, one order in both views, so the owner does not tick off
a reordered list while handing out cash.

## payroll_item

The frozen payslip. Deliberately **values, not references**: a later rename or
salary change cannot rewrite what was paid.

| Group | Columns |
|-------|---------|
| Identity | `run_id` (FK, `ON DELETE CASCADE`), `employee_id`, `employee_name` |
| Day counts | `present_days`, `absent_days`, `half_days`, `paid_leave_days`, `unpaid_leave_days` |
| Money | `base_paise`, `day_rate_paise`, `ot_hours`, `ot_rate_paise`, `ot_amount_paise`, `additions_paise`, `advances_paise`, `deductions_paise`, `net_paise` |
| Payment | `payment_status` (`unpaid` \| `paid`), `paid_on`, `method`, `reference` |

## audit_log

| Column | Type | Notes |
|--------|------|-------|
| `business_id` | FK, indexed | |
| `actor_user_id` | FK, nullable | |
| `action` | varchar(40) | `create`, `update`, `deactivate`, `reactivate`, `create_login`, `reset_password`, `delete`, `upsert`, `finalize`, `reopen`, `pay` |
| `entity` | varchar(40) | `employee`, `attendance`, `adjustment`, `business`, `payroll_run`, `payroll_item` |
| `entity_id` | int, nullable | null for bulk writes such as attendance |
| `detail` | JSONB | for updates, `{field: [before, after]}` |
| `created_at` | timestamptz | |

Written inside the caller's transaction, so the log and the change it describes
commit or roll back together.

## Migrations

```bash
cd backend
.venv/bin/alembic upgrade head            # apply
.venv/bin/alembic revision --autogenerate -m "what changed"
```

Two revisions exist: the initial schema, and one adding the `employee_name`
snapshot to `payroll_item`.
