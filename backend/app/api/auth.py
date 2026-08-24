from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, status
from sqlalchemy.exc import IntegrityError

from app.core.deps import DbSession
from app.core.errors import AppError
from app.core.security import (
    TokenError,
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    verify_password,
)
from app.db.models import Business, UserAccount
from app.schemas.auth import LoginRequest, RefreshRequest, RegisterBusiness, TokenPair

router = APIRouter(prefix="/auth", tags=["auth"])

MAX_ATTEMPTS = 5
LOCKOUT = timedelta(minutes=15)

BAD_CREDENTIALS = AppError(
    "bad_credentials", "Phone number or password is incorrect.", status=401
)

# A fixed hash used to equalise the cost of the unknown-phone path. Without it,
# an unknown phone returns ~11x faster than a wrong password, which enumerates
# every registered number. Argon2's cost depends on the hash's embedded
# parameters, not the candidate password, so this costs the same as a real verify.
_DUMMY_HASH = hash_password("payrozgar-dummy-password")


def _phone_taken(db: DbSession, phone: str) -> bool:
    return db.query(UserAccount).filter_by(phone=phone).first() is not None


def _tokens(user: UserAccount) -> TokenPair:
    return TokenPair(
        access_token=create_access_token(user.id, user.business_id, user.role),
        refresh_token=create_refresh_token(user.id),
        role=user.role,
    )


@router.post("/register-business", response_model=TokenPair, status_code=status.HTTP_201_CREATED)
def register_business(payload: RegisterBusiness, db: DbSession) -> TokenPair:
    if _phone_taken(db, payload.owner_phone):
        raise AppError(
            "phone_taken", "This phone number is already registered.", status=409
        )

    business = Business(
        name=payload.business_name,
        category=payload.category,
        phone=payload.owner_phone,
        address=payload.address,
    )
    db.add(business)
    db.flush()

    owner = UserAccount(
        business_id=business.id,
        phone=payload.owner_phone,
        password_hash=hash_password(payload.password),
        role="owner",
    )
    db.add(owner)
    try:
        db.commit()
    except IntegrityError:
        # Backstop for a concurrent registration that raced past the pre-check
        # above: the UNIQUE constraint on user_account.phone is the source of
        # truth, this just turns the loser's 500 into the same 409.
        db.rollback()
        raise AppError(
            "phone_taken", "This phone number is already registered.", status=409
        )
    db.refresh(owner)
    return _tokens(owner)


@router.post("/login", response_model=TokenPair)
def login(payload: LoginRequest, db: DbSession) -> TokenPair:
    user = db.query(UserAccount).filter_by(phone=payload.phone).first()
    if user is None:
        # Same error, same cost, as a wrong password: never reveal which
        # phones exist, in the response body or in the response time.
        verify_password(payload.password, _DUMMY_HASH)
        raise BAD_CREDENTIALS

    now = datetime.now(timezone.utc)
    locked = user.locked_until is not None and user.locked_until > now

    # Verify FIRST, branch after. Answering "locked" or "disabled" before
    # paying the Argon2 cost identifies a registered number by error code and
    # by a ~20x timing tell - five junk passwords then a 429 on the sixth is
    # all it takes. Someone who does not know the password only ever gets
    # bad_credentials, at the same cost as an unknown phone.
    if not verify_password(payload.password, user.password_hash):
        if not locked:
            user.failed_attempts += 1
            if user.failed_attempts >= MAX_ATTEMPTS:
                user.locked_until = now + LOCKOUT
        db.commit()
        raise BAD_CREDENTIALS

    if locked:
        raise AppError(
            "too_many_attempts",
            "Too many failed attempts. Try again in a few minutes.",
            status=429,
        )

    if not user.is_active:
        raise AppError("account_disabled", "This account is no longer active.", status=401)

    user.failed_attempts = 0
    user.locked_until = None
    db.commit()
    return _tokens(user)


@router.post("/refresh", response_model=TokenPair)
def refresh(payload: RefreshRequest, db: DbSession) -> TokenPair:
    try:
        claims = decode_token(payload.refresh_token)
    except TokenError:
        raise AppError("invalid_token", "Please sign in again.", status=401)

    if claims.get("type") != "refresh":
        raise AppError("invalid_token", "Please sign in again.", status=401)

    try:
        user_id = int(claims["sub"])
    except (KeyError, ValueError, TypeError):
        raise AppError("invalid_token", "Please sign in again.", status=401)

    user = db.get(UserAccount, user_id)
    # is_active is checked here rather than kept in a revocation table: a
    # deactivated employee loses access within one access-token lifetime.
    if user is None or not user.is_active:
        raise AppError("account_disabled", "This account is no longer active.", status=401)

    return _tokens(user)
