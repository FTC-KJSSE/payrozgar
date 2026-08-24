from datetime import date

import pytest
from sqlalchemy.exc import IntegrityError

from app.db.models import Attendance, Business, Employee, PayrollRun, UserAccount


def make_business(db) -> Business:
    business = Business(name="Sharma Kirana", category="grocery", phone="9800000000")
    db.add(business)
    db.flush()
    return business


def make_employee(db, business) -> Employee:
    employee = Employee(
        business_id=business.id,
        name="Ravi",
        joining_date=date(2026, 1, 1),
        salary_type="monthly",
        salary_amount_paise=1_500_000,
    )
    db.add(employee)
    db.flush()
    return employee


def test_attendance_is_unique_per_employee_and_date(db):
    """FR-03: the database, not application code, prevents duplicates."""
    business = make_business(db)
    employee = make_employee(db, business)
    for _ in range(2):
        db.add(
            Attendance(
                business_id=business.id,
                employee_id=employee.id,
                date=date(2026, 3, 1),
                status="present",
            )
        )
    with pytest.raises(IntegrityError):
        db.flush()


def test_payroll_run_is_unique_per_business_and_period(db):
    """A double-tapped Finalize button cannot create two runs."""
    business = make_business(db)
    owner = UserAccount(
        business_id=business.id,
        phone="9700000000",
        password_hash="x",
        role="owner",
    )
    db.add(owner)
    db.flush()
    for _ in range(2):
        db.add(
            PayrollRun(
                business_id=business.id,
                period_year=2026,
                period_month=3,
                finalized_by=owner.id,
            )
        )
    with pytest.raises(IntegrityError):
        db.flush()
