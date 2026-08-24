from calendar import monthrange
from datetime import date as date_type

from fastapi import APIRouter
from sqlalchemy.dialects.postgresql import insert

from app.api.employees import get_owned_employee
from app.api.payroll import ensure_period_not_finalized
from app.core.deps import DbSession, OwnerUser
from app.core.errors import AppError
from app.db.models import Attendance
from app.schemas.attendance import AttendanceBulkUpsert, AttendanceOut
from app.services.audit import record_audit

router = APIRouter(prefix="/attendance", tags=["attendance"])


def month_bounds(month: str) -> tuple[date_type, date_type]:
    try:
        year_str, month_str = month.split("-")
        year, month_number = int(year_str), int(month_str)
        first = date_type(year, month_number, 1)
    except (ValueError, AttributeError):
        raise AppError("bad_month", "Month must look like 2026-03.", status=400)
    return first, date_type(year, month_number, monthrange(year, month_number)[1])


@router.get("", response_model=list[AttendanceOut])
def list_attendance(
    owner: OwnerUser,
    db: DbSession,
    month: str | None = None,
    date: date_type | None = None,
    employee_id: int | None = None,
) -> list[Attendance]:
    query = db.query(Attendance).filter_by(business_id=owner.business_id)

    if date is not None:
        query = query.filter(Attendance.date == date)
    elif month is not None:
        first, last = month_bounds(month)
        query = query.filter(Attendance.date >= first, Attendance.date <= last)
    else:
        raise AppError("missing_filter", "Provide either month or date.", status=400)

    if employee_id is not None:
        query = query.filter(Attendance.employee_id == employee_id)

    return query.order_by(Attendance.date, Attendance.employee_id).all()


@router.put("", response_model=list[AttendanceOut])
def upsert_attendance(
    payload: AttendanceBulkUpsert, owner: OwnerUser, db: DbSession
) -> list[Attendance]:
    # Verify ownership of every employee before writing anything, so a single
    # foreign id cannot half-apply the day's marks.
    for mark in payload.marks:
        get_owned_employee(db, owner.business_id, mark.employee_id)
    ensure_period_not_finalized(db, owner.business_id, payload.date)

    rows = [
        {
            "business_id": owner.business_id,
            "employee_id": mark.employee_id,
            "date": payload.date,
            "status": mark.status,
            "leave_is_paid": mark.leave_is_paid,
            "ot_hours": mark.ot_hours,
            "note": mark.note,
        }
        for mark in payload.marks
    ]

    statement = insert(Attendance).values(rows)
    statement = statement.on_conflict_do_update(
        constraint="uq_attendance_employee_date",
        set_={
            "status": statement.excluded.status,
            "leave_is_paid": statement.excluded.leave_is_paid,
            "ot_hours": statement.excluded.ot_hours,
            "note": statement.excluded.note,
        },
    )
    db.execute(statement)

    record_audit(
        db,
        owner.business_id,
        owner.id,
        "upsert",
        "attendance",
        None,
        {"date": str(payload.date), "employee_ids": [mark.employee_id for mark in payload.marks]},
    )
    db.commit()

    employee_ids = [mark.employee_id for mark in payload.marks]
    return (
        db.query(Attendance)
        .filter(
            Attendance.business_id == owner.business_id,
            Attendance.date == payload.date,
            Attendance.employee_id.in_(employee_ids),
        )
        .order_by(Attendance.employee_id)
        .all()
    )
