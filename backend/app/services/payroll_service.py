from calendar import monthrange
from datetime import date

from sqlalchemy.orm import Session

from app.db.models import Adjustment, Attendance, Business, Employee
from app.services.payroll import (
    AdjustmentInput,
    AttendanceInput,
    EmployeeInput,
    PayrollSnapshot,
    compute_payroll,
)


def _to_engine_employee(employee: Employee) -> EmployeeInput:
    return EmployeeInput(
        id=employee.id,
        salary_type=employee.salary_type,
        salary_amount_paise=employee.salary_amount_paise,
        ot_mode=employee.ot_mode,
        ot_rate_paise=employee.ot_rate_paise,
        ot_multiplier=employee.ot_multiplier,
        joining_date=employee.joining_date,
        deactivated_at=employee.deactivated_at,
    )


def employees_in_period(
    db: Session, business_id: int, year: int, month: int
) -> list[Employee]:
    """Everyone employed at any point during the period.

    An employee who left mid-month is still owed a part-month wage, so
    filtering on is_active alone would silently drop their final payslip.
    """
    last = date(year, month, monthrange(year, month)[1])
    first = date(year, month, 1)
    return (
        db.query(Employee)
        .filter(
            Employee.business_id == business_id,
            Employee.joining_date <= last,
            (Employee.deactivated_at.is_(None)) | (Employee.deactivated_at >= first),
        )
        .order_by(Employee.name)
        .all()
    )


def build_period(
    db: Session, business: Business, year: int, month: int
) -> list[tuple[Employee, PayrollSnapshot]]:
    """Compute the draft payroll for every employee in the period."""
    first = date(year, month, 1)
    last = date(year, month, monthrange(year, month)[1])
    staff = employees_in_period(db, business.id, year, month)
    if not staff:
        return []

    ids = [e.id for e in staff]

    attendance_rows = (
        db.query(Attendance)
        .filter(
            Attendance.employee_id.in_(ids),
            Attendance.date >= first,
            Attendance.date <= last,
        )
        .all()
    )
    adjustment_rows = (
        db.query(Adjustment)
        .filter(
            Adjustment.employee_id.in_(ids),
            Adjustment.date >= first,
            Adjustment.date <= last,
        )
        .all()
    )

    attendance_by_employee: dict[int, list[AttendanceInput]] = {i: [] for i in ids}
    for row in attendance_rows:
        attendance_by_employee[row.employee_id].append(
            AttendanceInput(
                date=row.date,
                status=row.status,
                leave_is_paid=row.leave_is_paid,
                ot_hours=row.ot_hours,
            )
        )

    adjustments_by_employee: dict[int, list[AdjustmentInput]] = {i: [] for i in ids}
    for row in adjustment_rows:
        adjustments_by_employee[row.employee_id].append(
            AdjustmentInput(kind=row.kind, amount_paise=row.amount_paise)
        )

    return [
        (
            employee,
            compute_payroll(
                _to_engine_employee(employee),
                attendance_by_employee[employee.id],
                adjustments_by_employee[employee.id],
                year,
                month,
                business.normal_hours_per_day,
            ),
        )
        for employee in staff
    ]
