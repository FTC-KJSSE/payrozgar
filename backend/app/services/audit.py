from pydantic_core import to_jsonable_python
from sqlalchemy.orm import Session

from app.db.models import AuditLog


def record_audit(
    db: Session,
    business_id: int,
    actor_user_id: int | None,
    action: str,
    entity: str,
    entity_id: int | None,
    detail: dict | None = None,
) -> None:
    """Write an audit row. Always called inside the caller's transaction so the
    audit trail cannot survive a rolled-back change, or vice versa.

    `detail` is coerced to JSON-native types: callers pass model attributes
    straight through, and a date or Decimal among them (joining_date,
    ot_multiplier) would otherwise fail at INSERT as an unhandled 500."""
    db.add(
        AuditLog(
            business_id=business_id,
            actor_user_id=actor_user_id,
            action=action,
            entity=entity,
            entity_id=entity_id,
            detail=to_jsonable_python(detail or {}),
        )
    )
