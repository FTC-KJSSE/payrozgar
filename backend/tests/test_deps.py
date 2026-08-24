from fastapi import APIRouter

from app.core.deps import CurrentUser, OwnerUser
from app.core.security import create_access_token, create_refresh_token
from app.db.models import Business, UserAccount
from app.main import app

probe = APIRouter()


@probe.get("/_probe/any")
def any_user(user: CurrentUser) -> dict:
    return {"business_id": user.business_id, "role": user.role}


@probe.get("/_probe/owner")
def owner_only(user: OwnerUser) -> dict:
    return {"ok": True}


app.include_router(probe)


def seed_user(db, role: str, phone: str) -> UserAccount:
    business = Business(name="Shop", category="grocery", phone=phone)
    db.add(business)
    db.flush()
    user = UserAccount(
        business_id=business.id,
        phone=phone,
        password_hash="x",
        role=role,
        is_active=True,
    )
    db.add(user)
    db.flush()
    return user


def auth(user: UserAccount) -> dict:
    token = create_access_token(user.id, user.business_id, user.role)
    return {"Authorization": f"Bearer {token}"}


def test_request_without_a_token_is_rejected(client):
    response = client.get("/_probe/any")
    assert response.status_code == 401
    assert response.json()["code"] == "unauthorized"


def test_refresh_token_cannot_be_used_as_an_access_token(client, db):
    user = seed_user(db, "owner", "9800000001")
    token = create_refresh_token(user.id)
    response = client.get("/_probe/any", headers={"Authorization": f"Bearer {token}"})
    assert response.status_code == 401
    assert response.json()["code"] == "invalid_token"


def test_business_id_is_returned_for_a_valid_token(client, db):
    user = seed_user(db, "owner", "9800000002")
    response = client.get("/_probe/any", headers=auth(user))
    assert response.status_code == 200
    assert response.json()["business_id"] == user.business_id


def test_business_id_comes_from_the_db_row_not_the_token_claim(client, db):
    """A validly-signed token that lies about tenancy must not grant that tenancy."""
    user = seed_user(db, "owner", "9900000101")
    forged = create_access_token(user.id, 999, "owner")   # claims business 999
    response = client.get("/_probe/any", headers={"Authorization": f"Bearer {forged}"})
    assert response.status_code == 200
    assert response.json()["business_id"] == user.business_id
    assert response.json()["business_id"] != 999


def test_role_comes_from_the_db_row_not_the_token_claim(client, db):
    """An employee's validly-signed token claiming owner must still be refused."""
    user = seed_user(db, "employee", "9900000102")
    forged = create_access_token(user.id, user.business_id, "owner")   # claims owner
    response = client.get("/_probe/owner", headers={"Authorization": f"Bearer {forged}"})
    assert response.status_code == 403
    assert response.json()["code"] == "forbidden"


def test_token_with_a_non_numeric_sub_is_rejected_cleanly(client, db):
    """Must be a 401 in the standard error shape, never an unhandled 500."""
    import jwt
    from app.core.config import settings
    from datetime import datetime, timedelta, timezone
    bad = jwt.encode(
        {"sub": "not-a-number", "type": "access",
         "exp": datetime.now(timezone.utc) + timedelta(minutes=5)},
        settings.jwt_secret, algorithm="HS256",
    )
    response = client.get("/_probe/any", headers={"Authorization": f"Bearer {bad}"})
    assert response.status_code == 401
    assert response.json()["code"] == "invalid_token"


def test_deactivated_account_is_rejected(client, db):
    user = seed_user(db, "employee", "9800000003")
    user.is_active = False
    db.flush()
    response = client.get("/_probe/any", headers=auth(user))
    assert response.status_code == 401
    assert response.json()["code"] == "account_disabled"


def test_employee_cannot_reach_an_owner_endpoint(client, db):
    user = seed_user(db, "employee", "9800000004")
    response = client.get("/_probe/owner", headers=auth(user))
    assert response.status_code == 403
    assert response.json()["code"] == "forbidden"


def test_owner_can_reach_an_owner_endpoint(client, db):
    user = seed_user(db, "owner", "9800000005")
    assert client.get("/_probe/owner", headers=auth(user)).status_code == 200
