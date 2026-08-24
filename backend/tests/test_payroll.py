from datetime import date
from decimal import Decimal

import pytest

from app.services.payroll import (
    AdjustmentInput,
    AttendanceInput,
    EmployeeInput,
    compute_payroll,
)


def monthly_employee(**overrides) -> EmployeeInput:
    defaults = dict(
        id=1,
        salary_type="monthly",
        salary_amount_paise=1_500_000,   # Rs 15,000
        ot_mode="flat",
        ot_rate_paise=8_000,             # Rs 80/hour
        ot_multiplier=Decimal("1.5"),
        joining_date=date(2020, 1, 1),
        deactivated_at=None,
    )
    defaults.update(overrides)
    return EmployeeInput(**defaults)


def days(year, month, count, status="present", ot_hours="0", leave_is_paid=False):
    return [
        AttendanceInput(
            date=date(year, month, d),
            status=status,
            leave_is_paid=leave_is_paid,
            ot_hours=Decimal(ot_hours),
        )
        for d in range(1, count + 1)
    ]


def test_srs_worked_example():
    """25 present days, 8 OT hours at Rs 80, Rs 2000 advance -> Rs 13,640 net."""
    attendance = days(2026, 3, 25)
    attendance[0] = AttendanceInput(
        date=date(2026, 3, 1),
        status="present",
        leave_is_paid=False,
        ot_hours=Decimal("8"),
    )
    result = compute_payroll(
        monthly_employee(),
        attendance,
        [AdjustmentInput(kind="advance", amount_paise=200_000)],
        2026,
        3,
    )
    assert result.base_paise == 1_500_000     # unmarked days are paid
    assert result.ot_amount_paise == 64_000   # Rs 640
    assert result.advances_paise == 200_000
    assert result.net_paise == 1_364_000      # Rs 13,640


def test_monthly_unmarked_days_are_paid():
    """Deduction model: marking nothing at all still pays full salary."""
    result = compute_payroll(monthly_employee(), [], [], 2026, 3)
    assert result.net_paise == 1_500_000


def test_monthly_absence_deducted_at_actual_days_in_month():
    """March has 31 days: Rs 15,000 / 31 = Rs 483.87/day, one absence."""
    attendance = days(2026, 3, 1, status="absent")
    result = compute_payroll(monthly_employee(), attendance, [], 2026, 3)
    assert result.day_rate_paise == 48_387        # rounded half-up from 48387.09
    assert result.absent_days == 1
    assert result.net_paise == 1_500_000 - 48_387


def test_february_day_rate_differs_from_march():
    """The divisor is the actual month length, so February costs more per day."""
    attendance = days(2026, 2, 1, status="absent")
    result = compute_payroll(monthly_employee(), attendance, [], 2026, 2)
    assert result.day_rate_paise == 53_571        # 1,500,000 / 28
    assert result.net_paise == 1_500_000 - 53_571


def test_half_day_deducts_half():
    attendance = days(2026, 3, 1, status="half_day")
    result = compute_payroll(monthly_employee(), attendance, [], 2026, 3)
    assert result.half_days == 1
    assert result.net_paise == 1_500_000 - 24_194   # half of 48,387.09, rounded


def test_paid_leave_is_not_deducted_but_unpaid_leave_is():
    paid = compute_payroll(
        monthly_employee(),
        days(2026, 3, 2, status="leave", leave_is_paid=True),
        [],
        2026,
        3,
    )
    assert paid.paid_leave_days == 2
    assert paid.net_paise == 1_500_000

    unpaid = compute_payroll(
        monthly_employee(),
        days(2026, 3, 2, status="leave", leave_is_paid=False),
        [],
        2026,
        3,
    )
    assert unpaid.unpaid_leave_days == 2
    assert unpaid.net_paise == 1_500_000 - (48_387 * 2)


def test_monthly_mid_month_joiner_is_prorated():
    """Joined 16 March: 15 days outside the employment window are unpaid."""
    employee = monthly_employee(joining_date=date(2026, 3, 16))
    result = compute_payroll(employee, [], [], 2026, 3)
    assert result.net_paise == 1_500_000 - (48_387 * 15)


def test_monthly_mid_month_deactivation_is_prorated():
    """Left after 10 March: 21 days outside the window are unpaid."""
    employee = monthly_employee(deactivated_at=date(2026, 3, 10))
    result = compute_payroll(employee, [], [], 2026, 3)
    assert result.net_paise == 1_500_000 - (48_387 * 21)


def test_daily_wage_uses_accrual_model():
    """Daily staff are paid only for days actually worked."""
    employee = monthly_employee(salary_type="daily", salary_amount_paise=60_000)
    attendance = days(2026, 3, 20)
    result = compute_payroll(employee, attendance, [], 2026, 3)
    assert result.day_rate_paise == 60_000
    assert result.present_days == 20
    assert result.net_paise == 60_000 * 20


def test_daily_wage_half_day_pays_half():
    employee = monthly_employee(salary_type="daily", salary_amount_paise=60_000)
    attendance = days(2026, 3, 1, status="half_day")
    result = compute_payroll(employee, attendance, [], 2026, 3)
    assert result.net_paise == 30_000


def test_overtime_multiplier_mode():
    """day_rate 48,387.09 / 8 hours = 6,048.39/hr, x1.5 = 9,072.58 -> 9,073."""
    employee = monthly_employee(ot_mode="multiplier", ot_multiplier=Decimal("1.5"))
    attendance = [
        AttendanceInput(
            date=date(2026, 3, 1),
            status="present",
            leave_is_paid=False,
            ot_hours=Decimal("10"),
        )
    ]
    result = compute_payroll(employee, attendance, [], 2026, 3)
    assert result.ot_rate_paise == 9_073
    assert result.ot_amount_paise == 90_730


def test_additions_and_deductions_apply():
    result = compute_payroll(
        monthly_employee(),
        [],
        [
            AdjustmentInput(kind="addition", amount_paise=50_000),
            AdjustmentInput(kind="deduction", amount_paise=20_000),
            AdjustmentInput(kind="advance", amount_paise=100_000),
        ],
        2026,
        3,
    )
    assert result.additions_paise == 50_000
    assert result.deductions_paise == 20_000
    assert result.advances_paise == 100_000
    assert result.net_paise == 1_500_000 + 50_000 - 100_000 - 20_000


def test_net_may_be_negative_when_advance_exceeds_earnings():
    """Spec section 4: negative net is shown, never silently clamped."""
    employee = monthly_employee(salary_type="daily", salary_amount_paise=60_000)
    result = compute_payroll(
        employee,
        days(2026, 3, 1),
        [AdjustmentInput(kind="advance", amount_paise=500_000)],
        2026,
        3,
    )
    assert result.net_paise == 60_000 - 500_000


def test_base_never_goes_below_zero():
    """Absences cannot manufacture a negative base; only advances can go negative."""
    attendance = days(2026, 3, 31, status="absent")
    employee = monthly_employee(joining_date=date(2026, 3, 20))
    result = compute_payroll(employee, attendance, [], 2026, 3)
    assert result.base_paise == 0


def test_line_items_sum_exactly_to_net():
    """Absolute values for a mixed scenario (3 absences, 7 OT hours, addition,
    advance, deduction), plus a check that the lines still sum to the net.
    Absolute expectations catch rounding bugs that a pure summation check
    cannot, since net_paise is defined as that same sum."""
    attendance = days(2026, 3, 3, status="absent") + [
        AttendanceInput(
            date=date(2026, 3, 10),
            status="present",
            leave_is_paid=False,
            ot_hours=Decimal("7"),
        )
    ]
    result = compute_payroll(
        monthly_employee(),
        attendance,
        [
            AdjustmentInput(kind="addition", amount_paise=12_345),
            AdjustmentInput(kind="advance", amount_paise=67_890),
            AdjustmentInput(kind="deduction", amount_paise=1_111),
        ],
        2026,
        3,
    )
    assert result.base_paise == 1_354_839
    assert result.ot_amount_paise == 56_000
    assert result.net_paise == 1_354_183
    assert result.net_paise == (
        result.base_paise
        + result.ot_amount_paise
        + result.additions_paise
        - result.advances_paise
        - result.deductions_paise
    )


def test_attendance_outside_the_period_is_ignored():
    attendance = [
        AttendanceInput(
            date=date(2026, 4, 5),
            status="absent",
            leave_is_paid=False,
            ot_hours=Decimal("0"),
        )
    ]
    result = compute_payroll(monthly_employee(), attendance, [], 2026, 3)
    assert result.absent_days == 0
    assert result.net_paise == 1_500_000


def test_unknown_salary_type_is_rejected():
    with pytest.raises(ValueError):
        compute_payroll(monthly_employee(salary_type="hourly"), [], [], 2026, 3)


def test_unknown_ot_mode_is_rejected():
    with pytest.raises(ValueError):
        compute_payroll(monthly_employee(ot_mode="bonus"), [], [], 2026, 3)


def test_monthly_full_month_absent_pays_zero():
    """31 * 48,387 = 1,499,997, three paise short of Rs 15,000 -- a whole
    month off must still zero out exactly, not leave a few stray paise."""
    result = compute_payroll(
        monthly_employee(), days(2026, 3, 31, status="absent"), [], 2026, 3
    )
    assert result.base_paise == 0
    assert result.net_paise == 0

    result_feb = compute_payroll(
        monthly_employee(), days(2026, 2, 28, status="absent"), [], 2026, 2
    )
    assert result_feb.base_paise == 0
    assert result_feb.net_paise == 0


def test_absence_before_joining_is_not_deducted_twice():
    """Absences marked before the joining date fall outside the employment
    window and must not stack with the prorated outside-window deduction."""
    employee = monthly_employee(joining_date=date(2026, 3, 16))
    attendance = [
        AttendanceInput(
            date=date(2026, 3, 5),
            status="absent",
            leave_is_paid=False,
            ot_hours=Decimal("0"),
        ),
        AttendanceInput(
            date=date(2026, 3, 6),
            status="absent",
            leave_is_paid=False,
            ot_hours=Decimal("0"),
        ),
    ]
    result = compute_payroll(employee, attendance, [], 2026, 3)
    assert result.net_paise == 1_500_000 - (48_387 * 15)
