from datetime import datetime, timedelta, timezone

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerifyMismatchError, VerificationError

from app.core.config import settings

_hasher = PasswordHasher()
ALGORITHM = "HS256"


class TokenError(Exception):
    """Raised for any token that is malformed, expired or wrongly signed."""


def hash_password(plain: str) -> str:
    return _hasher.hash(plain)


def verify_password(plain: str, hashed: str) -> bool:
    try:
        return _hasher.verify(hashed, plain)
    except (VerifyMismatchError, VerificationError, InvalidHashError):
        return False


def _encode(claims: dict, expires: timedelta) -> str:
    payload = claims | {"exp": datetime.now(timezone.utc) + expires}
    return jwt.encode(payload, settings.jwt_secret, algorithm=ALGORITHM)


# business_id and role are included for the client's convenience only.
# Server-side code MUST re-read them from the database via get_current_user —
# never trust these claims for authorization.
def create_access_token(user_id: int, business_id: int, role: str) -> str:
    return _encode(
        {"sub": str(user_id), "business_id": business_id, "role": role, "type": "access"},
        timedelta(minutes=settings.access_token_minutes),
    )


def create_refresh_token(user_id: int) -> str:
    return _encode(
        {"sub": str(user_id), "type": "refresh"},
        timedelta(days=settings.refresh_token_days),
    )


def decode_token(token: str) -> dict:
    try:
        return jwt.decode(token, settings.jwt_secret, algorithms=[ALGORITHM])
    except jwt.PyJWTError as exc:
        raise TokenError(str(exc)) from exc
