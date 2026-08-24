from datetime import date
from decimal import Decimal

from fastapi import APIRouter
from sqlalchemy import func

from app.core.deps import DbSession, OwnerUser
from app.db.models import Attendance, Business, Employee, PayrollRun
from app.schemas.business import (
    BusinessOut,
    BusinessUpdate,
    DashboardOut,
    FinalizedPeriodOut,
)
from app.services.audit import record_audit
from app.services.payroll_service import build_period

router = APIRouter(tags=["business"])


@router.get("/business", response_model=BusinessOut)
def get_business(owner: OwnerUser, db: DbSession) -> Business:
    return db.get(Business, owner.business_id)


@router.patch("/business", response_model=BusinessOut)
def update_business(payload: BusinessUpdate, owner: OwnerUser, db: DbSession) -> Business:
    business = db.get(Business, owner.business_id)
    changes: dict[str, list] = {}
    for field, value in payload.model_dump(exclude_unset=True).items():
        before = getattr(business, field)
        if before != value:
            changes[field] = [before, value]
            setattr(business, field, value)
    if changes:
        record_audit(
            db, owner.business_id, owner.id, "update", "business", business.id, changes
        )
    db.commit()
    db.refresh(business)
    return business


@router.get("/dashboard", response_model=DashboardOut)
def dashboard(owner: OwnerUser, db: DbSession) -> DashboardOut:
    today = date.today()
    year, month = today.year, today.month
    business = db.get(Business, owner.business_id)

    active_employees = (
        db.query(func.count(Employee.id))
        .filter_by(business_id=owner.business_id, is_active=True)
        .scalar()
    )

    run = (
        db.query(PayrollRun)
        .filter_by(business_id=owner.business_id, period_year=year, period_month=month)
        .first()
    )

    if run is not None:
        total_payable = sum(i.net_paise for i in run.items)
        payroll_status = "finalized"
    else:
        total_payable = sum(s.net_paise for _, s in build_period(db, business, year, month))
        payroll_status = "draft"

    # Payment tracking belongs to the latest finalized period, not this one: a
    # period cannot be finalized until it has ended, so the current month is
    # always a draft and would report nothing to chase.
    last_run = (
        db.query(PayrollRun)
        .filter_by(business_id=owner.business_id)
        .order_by(PayrollRun.period_year.desc(), PayrollRun.period_month.desc())
        .first()
    )
    last_finalized = None
    if last_run is not None:
        unpaid = [i for i in last_run.items if i.payment_status != "paid"]
        last_finalized = FinalizedPeriodOut(
            period_year=last_run.period_year,
            period_month=last_run.period_month,
            total_payable_paise=sum(i.net_paise for i in last_run.items),
            unpaid_count=len(unpaid),
            unpaid_total_paise=sum(i.net_paise for i in unpaid),
        )

    marked_today = (
        db.query(func.count(Attendance.id))
        .filter_by(business_id=owner.business_id, date=today)
        .scalar()
    )

    month_ot = (
        db.query(func.coalesce(func.sum(Attendance.ot_hours), 0))
        .filter(
            Attendance.business_id == owner.business_id,
            Attendance.date >= date(year, month, 1),
            Attendance.date <= today,
        )
        .scalar()
    )

    return DashboardOut(
        period_year=year,
        period_month=month,
        payroll_status=payroll_status,
        active_employees=active_employees,
        total_payable_paise=total_payable,
        marked_today=marked_today,
        month_ot_hours=Decimal(month_ot),
        last_finalized=last_finalized,
    )
