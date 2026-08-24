# The payroll engine

`backend/app/services/payroll.py` — a pure function, no database, no I/O.
`compute_payroll()` takes an employee, that month's attendance and that month's
adjustments, and returns a `PayrollSnapshot`. Everything below describes it
exactly; the worked numbers are output from the engine itself.

## Units and rounding

Every amount is an **integer number of paise**. `Decimal` is used for
intermediate arithmetic (never `float`), and `_to_paise` quantizes with
`ROUND_HALF_UP`.

`_to_paise` is applied **once per component, never to a running total**. That
is what makes a payslip add up: `base + overtime + additions − advances −
deductions` equals the printed net exactly, with no stray paisa.

## The two salary models

This is the single most important thing about the domain.

### Monthly — a deduction model

Start from the **full salary** and subtract only what was explicitly marked.

> **Unmarked days are paid.** Shop owners do not mark weekly offs, festivals or
> quiet Tuesdays. An accrual model would silently pay staff for the days
> somebody remembered to tap, which is not the deal anybody made.

```text
day_rate      = salary / days_in_month                (rounded to paise)
half_unit     = round(day_rate × 0.5)
off_days      = absent + unpaid_leave + days_outside_employment
deduction     = day_rate × off_days + half_unit × half_days
base          = max(salary − deduction, 0)
```

Deductions are counted in whole-paise multiples of the **already rounded** day
rate, so N days off costs exactly `N × day_rate` rather than re-rounding a
fractional rate N times. A consequence, accepted deliberately: two half-days can
cost one paisa more than one full absence, because the half unit rounds
separately. The alternative is a payslip whose printed day rate does not
reconcile with its own deduction.

**Whole month off is special-cased.** If `off_days >= days_in_month` the exact
salary is deducted rather than the day-rate product, which can miss by a few
paise — 48,387 × 31 = 1,499,997, three paise short of ₹15,000.

Absences can never drive the base below zero. Only advances can make a *net*
negative, and that is allowed: it means the employee owes the shop.

### Daily — an accrual model

Pay only for what was worked.

```text
day_rate = salary_amount_paise                        (the daily wage itself)
base     = day_rate × (present + paid_leave + 0.5 × half_days)
```

Absences and unpaid leave simply do not accrue. Nothing is deducted, because
nothing was granted.

## Employment window

Days before `joining_date` or after `deactivated_at` are **outside the
employment window**. For monthly staff those days are deducted, which is how a
mid-month joiner gets a part-month wage. Attendance rows outside the window are
ignored entirely.

An employee who left mid-month is still owed their final payslip, so
`employees_in_period` selects everyone employed at *any* point in the period —
filtering on `is_active` alone would silently drop them.

## Overtime

Overtime hours are summed from the attendance rows (`ot_hours`, `Numeric(5,2)`,
0–24 per day). The rate depends on the employee's `ot_mode`:

| Mode | Rate |
|------|------|
| `flat` | `ot_rate_paise` as configured — must be > 0 |
| `multiplier` | `round(day_rate / normal_hours_per_day × ot_multiplier)` |

`normal_hours_per_day` comes from the business (default 8). `ot_multiplier` is
`Numeric(4,2)`, constrained to 1.00–9.99.

```text
ot_amount = round(ot_hours × ot_rate)
```

Note that for a monthly employee the multiplier mode derives the hourly rate
from the *monthly* day rate, so it moves with the length of the month.

## Adjustments

Three kinds, each a positive amount, applied to the month they are dated in:

| Kind | Effect on net |
|------|---------------|
| `addition` | `+` — bonus, reimbursement |
| `advance` | `−` — money already handed over |
| `deduction` | `−` — damages, recovery, anything else withheld |

```text
net = base + ot_amount + additions − advances − deductions
```

## Worked examples

All for **March 2026** (31 days), a monthly salary of ₹15,000 unless stated,
`normal_hours_per_day = 8`.

**Two absences.** `day_rate = 1,500,000 / 31 = 48,387` paise (₹483.87).
Deduction `2 × 48,387 = 96,774`. **Base ₹14,032.26**, net the same.

**One half-day.** `half_unit = round(48,387 × 0.5) = 24,194`.
**Base ₹14,758.06**.

**Overtime, multiplier 1.5, 10 hours.** Hourly = `48,387 / 8 × 1.5 = 9,073`
paise (₹90.73). OT amount `10 × 9,073 = 90,730`. Nothing marked absent, so base
is the full ₹15,000 and **net ₹15,907.30**.

**Daily staff at ₹600/day**, 24 present, 1 half-day, 1 paid leave.
`600 × (24 + 1 + 0.5) = ₹15,300`. **Base ₹15,300**.

**Adjustments.** Full month worked, ₹2,000 advance, ₹500 addition, ₹100
deduction: `15,000 + 500 − 2,000 − 100` = **net ₹13,400**.

**Joined 15 March.** 14 days fall outside the employment window:
`1,500,000 − 14 × 48,387` = **base ₹8,225.82**.

**Absent all 31 days.** The whole-month rule applies: **base ₹0** (not −₹0.03).

## Draft vs finalized

A **draft** is a pure computation. Nothing is stored. `GET /payroll/{y}/{m}`
recomputes it from current attendance, adjustments and employee settings every
time it is called.

**Finalizing** writes a `payroll_run` and one immutable `payroll_item` per
employee, holding *values* rather than references — including
`employee_name`, so a later rename does not rewrite history. From then on the
period reads back from those rows and nothing recomputes.

Rules around the transition:

* A period cannot be finalized **before it has ended** (`period_not_ended`).
  Finalizing the current month would freeze a full month's pay for every monthly
  employee, since the absences not yet marked can never reach the snapshot.
* A period cannot be finalized twice (`already_finalized`), enforced by a unique
  constraint on `(business_id, period_year, period_month)` as well as a check.
* Once finalized, **every write into that month is rejected** with
  `period_finalized` — attendance, adjustment creation, adjustment deletion.
  Accepting them would return 200 and change nothing the owner is about to pay.
* **Reopening** deletes the run (cascading to its items) and returns to a draft,
  but is refused once any item is marked paid (`has_payments`).
* Right before values become permanent, every integer field of every snapshot is
  range-checked against int32 (`amount_out_of_range`). Individual inputs are
  already capped, but the snapshot holds *sums* and *products* of them. The check
  is at finalize rather than draft time deliberately: blocking the draft would
  leave no in-app way to find the offending adjustment.
