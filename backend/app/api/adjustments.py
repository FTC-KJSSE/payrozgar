from fastapi import APIRouter, status

from app.api.attendance import month_bounds
from app.api.employees import get_owned_employee
from app.api.payroll import ensure_period_not_finalized
from app.core.deps import DbSession, OwnerUser
from app.core.errors import AppError
from app.db.models import Adjustment
from app.schemas.adjustment import AdjustmentCreate, AdjustmentOut
from app.services.audit import record_audit

router = APIRouter(prefix="/adjustments", tags=["adjustments"])


@router.get("", response_model=list[AdjustmentOut])
def list_adjustments(
    owner: OwnerUser,
    db: DbSession,
    month: str | None = None,
    employee_id: int | None = None,
) -> list[Adjustment]:
    query = db.query(Adjustment).filter_by(business_id=owner.business_id)
    if month is not None:
        first, last = month_bounds(month)
        query = query.filter(Adjustment.date >= first, Adjustment.date <= last)
    if employee_id is not None:
        query = query.filter(Adjustment.employee_id == employee_id)
    return query.order_by(Adjustment.date.desc(), Adjustment.id.desc()).all()


@router.post("", response_model=AdjustmentOut, status_code=status.HTTP_201_CREATED)
def create_adjustment(
    payload: AdjustmentCreate, owner: OwnerUser, db: DbSession
) -> Adjustment:
    get_owned_employee(db, owner.business_id, payload.employee_id)
    ensure_period_not_finalized(db, owner.business_id, payload.date)

    adjustment = Adjustment(
        business_id=owner.business_id, created_by=owner.id, **payload.model_dump()
    )
    db.add(adjustment)
    db.flush()
    record_audit(
        db, owner.business_id, owner.id, "create", "adjustment", adjustment.id,
        {"kind": adjustment.kind, "amount_paise": adjustment.amount_paise},
    )
    db.commit()
    db.refresh(adjustment)
    return adjustment


@router.delete("/{adjustment_id}")
def delete_adjustment(adjustment_id: int, owner: OwnerUser, db: DbSession) -> dict:
    adjustment = (
        db.query(Adjustment)
        .filter_by(id=adjustment_id, business_id=owner.business_id)
        .first()
    )
    if adjustment is None:
        raise AppError("not_found", "Adjustment not found.", status=404)
    # Same lie as creating one: the payslip is already frozen, so the deletion
    # would report success and change nothing the owner is about to pay out.
    ensure_period_not_finalized(db, owner.business_id, adjustment.date)

    record_audit(
        db, owner.business_id, owner.id, "delete", "adjustment", adjustment.id,
        {"kind": adjustment.kind, "amount_paise": adjustment.amount_paise},
    )
    db.delete(adjustment)
    db.commit()
    return {"status": "deleted"}
