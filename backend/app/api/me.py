from fastapi import APIRouter
from sqlalchemy.orm import contains_eager

from app.api.attendance import month_bounds
from app.api.payroll import _line_from_item
from app.core.deps import CurrentUser, DbSession
from app.core.errors import AppError
from app.db.models import Attendance, Employee, PayrollItem, PayrollRun
from app.schemas.attendance import AttendanceOut
from app.schemas.employee import EmployeeOut
from app.schemas.payroll import PayrollLineOut

router = APIRouter(prefix="/me", tags=["me"])


def _self_employee(db, user) -> Employee:
    """The employee record behind the signed-in account.

    Owners have no employee row, so these endpoints are employee-only. The
    employee id comes from the account (resolved from the verified JWT via
    get_current_user), never from the request.
    """
    if user.role != "employee" or user.employee_id is None:
        raise AppError("not_an_employee", "This view is for employees.", status=403)
    employee = db.get(Employee, user.employee_id)
    if employee is None:
        raise AppError("not_found", "Employee record not found.", status=404)
    return employee


@router.get("", response_model=EmployeeOut)
def me(user: CurrentUser, db: DbSession) -> EmployeeOut:
    employee = _self_employee(db, user)
    return EmployeeOut.model_validate(employee, from_attributes=True).model_copy(
        update={"has_login": True}
    )


@router.get("/attendance", response_model=list[AttendanceOut])
def my_attendance(user: CurrentUser, db: DbSession, month: str) -> list[Attendance]:
    employee = _self_employee(db, user)
    first, last = month_bounds(month)
    return (
        db.query(Attendance)
        .filter(
            Attendance.employee_id == employee.id,
            Attendance.date >= first,
            Attendance.date <= last,
        )
        .order_by(Attendance.date)
        .all()
    )


@router.get("/payslips", response_model=list[PayrollLineOut])
def my_payslips(user: CurrentUser, db: DbSession) -> list[PayrollLineOut]:
    employee = _self_employee(db, user)
    items = (
        db.query(PayrollItem)
        .join(PayrollRun, PayrollItem.run_id == PayrollRun.id)
        .options(contains_eager(PayrollItem.run))
        .filter(PayrollItem.employee_id == employee.id)
        .order_by(PayrollRun.period_year.desc(), PayrollRun.period_month.desc())
        .all()
    )
    return [_line_from_item(item) for item in items]


@router.get("/payslips/{item_id}", response_model=PayrollLineOut)
def my_payslip(item_id: int, user: CurrentUser, db: DbSession) -> PayrollLineOut:
    employee = _self_employee(db, user)
    item = db.query(PayrollItem).filter_by(id=item_id, employee_id=employee.id).first()
    if item is None:
        raise AppError("not_found", "Payslip not found.", status=404)
    return _line_from_item(item)
