from fastapi import APIRouter, status
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.api.auth import _phone_taken
from app.core.deps import DbSession, OwnerUser
from app.core.errors import AppError
from app.core.security import hash_password
from app.db.models import Employee, UserAccount
from app.schemas.employee import (
    AccountCreate,
    EmployeeCreate,
    EmployeeOut,
    EmployeeUpdate,
    PasswordReset,
)
from app.services.audit import record_audit

router = APIRouter(prefix="/employees", tags=["employees"])


def get_owned_employee(db: Session, business_id: int, employee_id: int) -> Employee:
    """Fetch an employee within the caller's business.

    A row belonging to another business is reported as 404, not 403: a
    different status would confirm that the id exists elsewhere.
    """
    employee = (
        db.query(Employee).filter_by(id=employee_id, business_id=business_id).first()
    )
    if employee is None:
        raise AppError("not_found", "Employee not found.", status=404)
    return employee


def _to_out(db: Session, employee: Employee) -> EmployeeOut:
    has_login = (
        db.query(UserAccount).filter_by(employee_id=employee.id).first() is not None
    )
    return EmployeeOut.model_validate(employee, from_attributes=True).model_copy(
        update={"has_login": has_login}
    )


@router.get("", response_model=list[EmployeeOut])
def list_employees(
    owner: OwnerUser, db: DbSession, include_inactive: bool = False
) -> list[EmployeeOut]:
    query = db.query(Employee).filter_by(business_id=owner.business_id)
    if not include_inactive:
        query = query.filter_by(is_active=True)
    return [_to_out(db, e) for e in query.order_by(Employee.name).all()]


@router.post("", response_model=EmployeeOut, status_code=status.HTTP_201_CREATED)
def create_employee(payload: EmployeeCreate, owner: OwnerUser, db: DbSession) -> EmployeeOut:
    employee = Employee(business_id=owner.business_id, **payload.model_dump())
    db.add(employee)
    db.flush()
    record_audit(
        db, owner.business_id, owner.id, "create", "employee", employee.id,
        {"name": employee.name},
    )
    db.commit()
    db.refresh(employee)
    return _to_out(db, employee)


@router.get("/{employee_id}", response_model=EmployeeOut)
def get_employee(employee_id: int, owner: OwnerUser, db: DbSession) -> EmployeeOut:
    return _to_out(db, get_owned_employee(db, owner.business_id, employee_id))


@router.patch("/{employee_id}", response_model=EmployeeOut)
def update_employee(
    employee_id: int, payload: EmployeeUpdate, owner: OwnerUser, db: DbSession
) -> EmployeeOut:
    employee = get_owned_employee(db, owner.business_id, employee_id)
    updates = payload.model_dump(exclude_unset=True)

    # Validate the MERGED result (existing fields + this payload) before any
    # attribute is touched: a payload legitimately omits unchanged fields, so
    # checking the payload alone would miss e.g. ot_mode->"flat" leaving a
    # pre-existing ot_rate_paise of 0 untouched and unvalidated.
    # "monthly" and "daily" read the same amount completely differently, so a
    # type flip that keeps the old amount is a 100x-class error reported as a
    # success. Same shape as the ot guard below, and checked before any write.
    if "salary_type" in updates and "salary_amount_paise" not in updates:
        raise AppError(
            "salary_amount_required",
            "Changing the salary type also needs the new salary amount.",
            status=422,
        )

    merged_ot_mode = updates.get("ot_mode", employee.ot_mode)
    merged_ot_rate = updates.get("ot_rate_paise", employee.ot_rate_paise)
    if merged_ot_mode == "flat" and merged_ot_rate <= 0:
        raise AppError(
            "invalid_ot_config",
            "A flat overtime rate must be greater than zero.",
            status=422,
        )

    changes: dict[str, list] = {}
    for field, value in updates.items():
        before = getattr(employee, field)
        if before != value:
            changes[field] = [before, value]
            setattr(employee, field, value)

    if changes:
        record_audit(
            db, owner.business_id, owner.id, "update", "employee", employee.id, changes
        )
    db.commit()
    db.refresh(employee)
    return _to_out(db, employee)


@router.post("/{employee_id}/deactivate", response_model=EmployeeOut)
def deactivate_employee(employee_id: int, owner: OwnerUser, db: DbSession) -> EmployeeOut:
    from datetime import date as date_cls

    employee = get_owned_employee(db, owner.business_id, employee_id)
    employee.is_active = False
    employee.deactivated_at = date_cls.today()

    account = db.query(UserAccount).filter_by(employee_id=employee.id).first()
    if account is not None:
        account.is_active = False

    record_audit(
        db, owner.business_id, owner.id, "deactivate", "employee", employee.id, {}
    )
    db.commit()
    db.refresh(employee)
    return _to_out(db, employee)


@router.post("/{employee_id}/reactivate", response_model=EmployeeOut)
def reactivate_employee(employee_id: int, owner: OwnerUser, db: DbSession) -> EmployeeOut:
    """Undo a misclicked deactivate. Without this there is no way back: there
    is no delete, and re-creating the login 409s on `account_exists`."""
    employee = get_owned_employee(db, owner.business_id, employee_id)
    employee.is_active = True
    employee.deactivated_at = None

    account = db.query(UserAccount).filter_by(employee_id=employee.id).first()
    if account is not None:
        account.is_active = True

    record_audit(
        db, owner.business_id, owner.id, "reactivate", "employee", employee.id, {}
    )
    db.commit()
    db.refresh(employee)
    return _to_out(db, employee)


@router.post("/{employee_id}/account", status_code=status.HTTP_201_CREATED)
def create_employee_account(
    employee_id: int, payload: AccountCreate, owner: OwnerUser, db: DbSession
) -> dict:
    employee = get_owned_employee(db, owner.business_id, employee_id)

    if db.query(UserAccount).filter_by(employee_id=employee.id).first() is not None:
        raise AppError("account_exists", "This employee already has a login.", status=409)
    if _phone_taken(db, payload.phone):
        raise AppError("phone_taken", "This phone number is already registered.", status=409)

    account = UserAccount(
        business_id=owner.business_id,
        phone=payload.phone,
        password_hash=hash_password(payload.password),
        role="employee",
        employee_id=employee.id,
    )
    db.add(account)
    record_audit(
        db, owner.business_id, owner.id, "create_login", "employee", employee.id, {}
    )
    try:
        db.commit()
    except IntegrityError:
        # Backstop for a concurrent account creation (or a race with
        # register-business) that slipped past the pre-check above: the
        # UNIQUE constraint on user_account.phone is the source of truth.
        db.rollback()
        raise AppError("phone_taken", "This phone number is already registered.", status=409)
    return {"status": "created"}


@router.post("/{employee_id}/account/reset-password")
def reset_employee_password(
    employee_id: int, payload: PasswordReset, owner: OwnerUser, db: DbSession
) -> dict:
    employee = get_owned_employee(db, owner.business_id, employee_id)
    account = db.query(UserAccount).filter_by(employee_id=employee.id).first()
    if account is None:
        raise AppError("no_account", "This employee has no login yet.", status=404)

    account.password_hash = hash_password(payload.password)
    account.failed_attempts = 0
    account.locked_until = None
    record_audit(
        db, owner.business_id, owner.id, "reset_password", "employee", employee.id, {}
    )
    db.commit()
    return {"status": "updated"}
