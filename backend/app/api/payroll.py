from dataclasses import asdict, fields as dataclass_fields
from calendar import monthrange
from datetime import date

from fastapi import APIRouter
from sqlalchemy.exc import IntegrityError

from app.core.deps import DbSession, OwnerUser
from app.core.errors import AppError
from app.db.models import Business, Employee, PayrollItem, PayrollRun
from app.schemas.employee import INT32_MAX
from app.schemas.payroll import MarkPaid, PayrollLineOut, PayrollPeriodOut
from app.services.audit import record_audit
from app.services.payroll_service import build_period

router = APIRouter(tags=["payroll"])

INT32_MIN = -INT32_MAX - 1


def _check_period(year: int, month: int) -> None:
    if not 1 <= month <= 12 or not 2000 <= year <= 2100:
        raise AppError("bad_period", "That is not a valid payroll period.", status=400)


def _check_snapshot_fits_int32(employee: Employee, snapshot) -> None:
    """`payroll_item`'s *_paise columns are Postgres INTEGER. Individual
    salary/adjustment amounts are already capped at INT32_MAX by their input
    schemas, but this snapshot's fields are sums (advances, deductions,
    additions) and products (ot_amount_paise, base_paise for daily staff) of
    those capped inputs, so two or more of them can still add up past the
    column's range. Checked here, right before the values become permanent,
    so the error names the employee and the owner can go fix the offending
    adjustment - not at draft time, where blocking the read would leave no
    in-app way to find and remove it."""
    for field in dataclass_fields(snapshot):
        if field.type is not int:
            continue
        value = getattr(snapshot, field.name)
        if not INT32_MIN <= value <= INT32_MAX:
            raise AppError(
                "amount_out_of_range",
                f"{employee.name}'s payroll for this period is out of range "
                f"({field.name}). Check their adjustments for this month.",
                status=422,
            )


def ensure_period_not_finalized(db, business_id: int, day: date) -> None:
    """Reject a write into a period whose payslips are already frozen.

    Accepting it would return 201/200 and change nothing: the snapshot is
    taken at finalize time, so the row would sit in the database affecting
    no payslip while the owner believes the advance was recorded."""
    if _existing_run(db, business_id, day.year, day.month) is not None:
        raise AppError(
            "period_finalized",
            f"Payroll for {day.year}-{day.month:02d} is finalized. "
            "Reopen the period before changing it.",
            status=409,
        )


def _existing_run(db, business_id: int, year: int, month: int) -> PayrollRun | None:
    return (
        db.query(PayrollRun)
        .filter_by(business_id=business_id, period_year=year, period_month=month)
        .first()
    )


def _line_from_item(item: PayrollItem) -> PayrollLineOut:
    return PayrollLineOut(
        item_id=item.id,
        employee_id=item.employee_id,
        employee_name=item.employee_name,
        period_year=item.run.period_year,
        period_month=item.run.period_month,
        base_paise=item.base_paise,
        present_days=item.present_days,
        absent_days=item.absent_days,
        half_days=item.half_days,
        paid_leave_days=item.paid_leave_days,
        unpaid_leave_days=item.unpaid_leave_days,
        day_rate_paise=item.day_rate_paise,
        ot_hours=item.ot_hours,
        ot_rate_paise=item.ot_rate_paise,
        ot_amount_paise=item.ot_amount_paise,
        additions_paise=item.additions_paise,
        advances_paise=item.advances_paise,
        deductions_paise=item.deductions_paise,
        net_paise=item.net_paise,
        payment_status=item.payment_status,
        paid_on=item.paid_on,
        method=item.method,
        reference=item.reference,
    )


def _finalized_response(run: PayrollRun) -> PayrollPeriodOut:
    # run.items is ordered by employee_name in the relationship, matching the
    # draft's SQL ORDER BY: one Postgres collation, one order in both views.
    lines = [_line_from_item(item) for item in run.items]
    return PayrollPeriodOut(
        year=run.period_year,
        month=run.period_month,
        status="finalized",
        fully_paid=bool(lines) and all(l.payment_status == "paid" for l in lines),
        total_net_paise=sum(l.net_paise for l in lines),
        items=lines,
    )


def _draft_response(db, business: Business, year: int, month: int) -> PayrollPeriodOut:
    lines = [
        PayrollLineOut(
            item_id=None,
            employee_id=employee.id,
            employee_name=employee.name,
            **asdict(snapshot),
        )
        for employee, snapshot in build_period(db, business, year, month)
    ]
    return PayrollPeriodOut(
        year=year,
        month=month,
        status="draft",
        fully_paid=False,
        total_net_paise=sum(l.net_paise for l in lines),
        items=lines,
    )


@router.get("/payroll/{year}/{month}", response_model=PayrollPeriodOut)
def get_payroll(year: int, month: int, owner: OwnerUser, db: DbSession) -> PayrollPeriodOut:
    _check_period(year, month)
    run = _existing_run(db, owner.business_id, year, month)
    if run is not None:
        return _finalized_response(run)
    business = db.get(Business, owner.business_id)
    return _draft_response(db, business, year, month)


@router.post("/payroll/{year}/{month}/finalize", response_model=PayrollPeriodOut)
def finalize_payroll(
    year: int, month: int, owner: OwnerUser, db: DbSession
) -> PayrollPeriodOut:
    _check_period(year, month)
    if date(year, month, monthrange(year, month)[1]) >= date.today():
        # Finalizing the current month freezes a full month's pay for every
        # monthly employee: the absences not yet marked can never reach the
        # snapshot, and once a payment is recorded reopen is refused.
        raise AppError(
            "period_not_ended",
            "This payroll period has not ended yet.",
            status=409,
        )
    if _existing_run(db, owner.business_id, year, month) is not None:
        raise AppError(
            "already_finalized", "This period is already finalized.", status=409
        )

    business = db.get(Business, owner.business_id)
    computed = build_period(db, business, year, month)
    if not computed:
        raise AppError("no_employees", "There is nobody to pay this month.", status=400)

    for employee, snapshot in computed:
        _check_snapshot_fits_int32(employee, snapshot)

    run = PayrollRun(
        business_id=owner.business_id,
        period_year=year,
        period_month=month,
        status="finalized",
        finalized_by=owner.id,
    )
    db.add(run)

    try:
        db.flush()
    except IntegrityError:
        # Backstop for a concurrent finalize (double-tapped button on a slow
        # connection) that slipped past the pre-check above: the UNIQUE
        # constraint on (business, year, month) is the source of truth.
        db.rollback()
        raise AppError(
            "already_finalized", "This period is already finalized.", status=409
        )

    for employee, snapshot in computed:
        db.add(
            PayrollItem(
                run_id=run.id,
                employee_id=employee.id,
                employee_name=employee.name,
                **asdict(snapshot),
            )
        )

    record_audit(
        db, owner.business_id, owner.id, "finalize", "payroll_run", run.id,
        {"year": year, "month": month, "employees": len(computed)},
    )
    db.commit()
    db.refresh(run)
    return _finalized_response(run)


@router.post("/payroll/{year}/{month}/reopen", response_model=PayrollPeriodOut)
def reopen_payroll(
    year: int, month: int, owner: OwnerUser, db: DbSession
) -> PayrollPeriodOut:
    _check_period(year, month)
    run = _existing_run(db, owner.business_id, year, month)
    if run is None:
        raise AppError("not_finalized", "This period is not finalized.", status=409)
    if any(item.payment_status == "paid" for item in run.items):
        raise AppError(
            "has_payments",
            "This period has recorded payments and cannot be reopened.",
            status=409,
        )

    record_audit(
        db, owner.business_id, owner.id, "reopen", "payroll_run", run.id,
        {"year": year, "month": month},
    )
    db.delete(run)          # cascades to payroll_item
    db.commit()

    business = db.get(Business, owner.business_id)
    return _draft_response(db, business, year, month)


@router.post("/payroll/items/{item_id}/pay", response_model=PayrollLineOut)
def mark_paid(
    item_id: int, payload: MarkPaid, owner: OwnerUser, db: DbSession
) -> PayrollLineOut:
    item = (
        db.query(PayrollItem)
        .join(PayrollRun, PayrollItem.run_id == PayrollRun.id)
        .filter(PayrollItem.id == item_id, PayrollRun.business_id == owner.business_id)
        .first()
    )
    if item is None:
        raise AppError("not_found", "Payroll entry not found.", status=404)
    if item.payment_status == "paid":
        raise AppError(
            "already_paid", "This payroll entry is already marked paid.", status=409
        )

    period_start = date(item.run.period_year, item.run.period_month, 1)
    if payload.paid_on < period_start:
        raise AppError(
            "bad_paid_on", "Payment date cannot be before the payroll period.", status=422
        )
    if payload.paid_on > date.today():
        raise AppError("bad_paid_on", "Payment date cannot be in the future.", status=422)

    item.payment_status = "paid"
    item.paid_on = payload.paid_on
    item.method = payload.method
    item.reference = payload.reference

    record_audit(
        db, owner.business_id, owner.id, "pay", "payroll_item", item.id,
        {"net_paise": item.net_paise, "method": payload.method},
    )
    db.commit()
    db.refresh(item)
    return _line_from_item(item)
