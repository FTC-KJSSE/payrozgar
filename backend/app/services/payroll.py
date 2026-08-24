"""Pure payroll calculation. No database, no I/O, no framework imports.

Monthly staff use a deduction model: start from full salary and subtract only
what is explicitly marked, because shop owners do not mark weekly offs as
present. Daily staff use an accrual model: pay only for days actually worked.
"""

from calendar import monthrange
from dataclasses import dataclass
from datetime import date
from decimal import ROUND_HALF_UP, Decimal

HALF = Decimal("0.5")


@dataclass(frozen=True)
class EmployeeInput:
    id: int
    salary_type: str            # "monthly" | "daily"
    salary_amount_paise: int
    ot_mode: str                # "flat" | "multiplier"
    ot_rate_paise: int
    ot_multiplier: Decimal
    joining_date: date
    deactivated_at: date | None


@dataclass(frozen=True)
class AttendanceInput:
    date: date
    status: str                 # "present" | "absent" | "half_day" | "leave"
    leave_is_paid: bool
    ot_hours: Decimal


@dataclass(frozen=True)
class AdjustmentInput:
    kind: str                   # "advance" | "deduction" | "addition"
    amount_paise: int


@dataclass(frozen=True)
class PayrollSnapshot:
    base_paise: int
    present_days: int
    absent_days: int
    half_days: int
    paid_leave_days: int
    unpaid_leave_days: int
    day_rate_paise: int
    ot_hours: Decimal
    ot_rate_paise: int
    ot_amount_paise: int
    additions_paise: int
    advances_paise: int
    deductions_paise: int
    net_paise: int


def _to_paise(value: Decimal) -> int:
    """Quantize to whole paise. Called once per component, never on a running
    total, so the payslip's line items sum exactly to the net."""
    return int(value.quantize(Decimal("1"), rounding=ROUND_HALF_UP))


def _employed_days(employee: EmployeeInput, first: date, last: date) -> int:
    start = max(first, employee.joining_date)
    end = min(last, employee.deactivated_at or last)
    if end < start:
        return 0
    return (end - start).days + 1


def compute_payroll(
    employee: EmployeeInput,
    attendance: list[AttendanceInput],
    adjustments: list[AdjustmentInput],
    year: int,
    month: int,
    normal_hours_per_day: int = 8,
) -> PayrollSnapshot:
    if employee.salary_type not in ("monthly", "daily"):
        raise ValueError(f"unsupported salary_type: {employee.salary_type}")
    if employee.ot_mode not in ("flat", "multiplier"):
        raise ValueError(f"unsupported ot_mode: {employee.ot_mode}")

    days_in_month = monthrange(year, month)[1]
    first = date(year, month, 1)
    last = date(year, month, days_in_month)

    window_start = max(first, employee.joining_date)
    window_end = min(last, employee.deactivated_at or last)
    rows = [
        a for a in attendance if first <= a.date <= last and window_start <= a.date <= window_end
    ]

    present = sum(1 for a in rows if a.status == "present")
    absent = sum(1 for a in rows if a.status == "absent")
    half = sum(1 for a in rows if a.status == "half_day")
    paid_leave = sum(1 for a in rows if a.status == "leave" and a.leave_is_paid)
    unpaid_leave = sum(1 for a in rows if a.status == "leave" and not a.leave_is_paid)

    salary = Decimal(employee.salary_amount_paise)

    if employee.salary_type == "monthly":
        day_rate = salary / days_in_month
        day_rate_paise = _to_paise(day_rate)
        outside = days_in_month - _employed_days(employee, first, last)
        # Deductions are counted in whole-paise units of the (already
        # rounded) day rate, so N days off costs exactly N * day_rate_paise
        # rather than re-rounding a fractional day rate N separate times.
        # Rounding the half-day unit separately means two half-days can cost
        # 1 paisa more than one full absence at the same day rate -- an
        # accepted, bounded consequence of reconciling against the printed
        # day rate rather than a hidden fractional one.
        half_unit_paise = _to_paise(Decimal(day_rate_paise) * HALF)
        deduction_paise = day_rate_paise * (absent + unpaid_leave + outside) + (
            half_unit_paise * half
        )
        off_days = Decimal(absent + unpaid_leave + outside) + HALF * half
        if off_days >= days_in_month:
            # Whole month off: deduct the exact salary rather than the
            # day-rate product, which can miss it by a few paise (e.g.
            # 48387 * 31 = 1,499,997, three paise short of Rs 15,000).
            deduction_paise = employee.salary_amount_paise
        # Absences can never manufacture a negative base; only advances make
        # net pay negative, and that is handled below.
        base_paise = max(employee.salary_amount_paise - deduction_paise, 0)
    else:
        day_rate = salary
        day_rate_paise = _to_paise(day_rate)
        base_paise = _to_paise(day_rate * (present + paid_leave + HALF * half))

    ot_hours = sum((a.ot_hours for a in rows), Decimal(0))
    if employee.ot_mode == "flat":
        ot_rate_paise = employee.ot_rate_paise
    else:
        ot_rate_paise = _to_paise(
            Decimal(day_rate_paise) / Decimal(normal_hours_per_day) * employee.ot_multiplier
        )
    ot_amount_paise = _to_paise(ot_hours * Decimal(ot_rate_paise))

    additions = sum(a.amount_paise for a in adjustments if a.kind == "addition")
    advances = sum(a.amount_paise for a in adjustments if a.kind == "advance")
    deductions = sum(a.amount_paise for a in adjustments if a.kind == "deduction")

    net_paise = base_paise + ot_amount_paise + additions - advances - deductions

    return PayrollSnapshot(
        base_paise=base_paise,
        present_days=present,
        absent_days=absent,
        half_days=half,
        paid_leave_days=paid_leave,
        unpaid_leave_days=unpaid_leave,
        day_rate_paise=day_rate_paise,
        ot_hours=ot_hours,
        ot_rate_paise=ot_rate_paise,
        ot_amount_paise=ot_amount_paise,
        additions_paise=additions,
        advances_paise=advances,
        deductions_paise=deductions,
        net_paise=net_paise,
    )
