from datetime import datetime, timedelta, timezone

import jwt
import pytest

from app.core.config import settings
from app.core.security import (
    TokenError,
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    verify_password,
)


def test_password_round_trip():
    hashed = hash_password("hunter2")
    assert hashed != "hunter2"
    assert verify_password("hunter2", hashed)
    assert not verify_password("wrong", hashed)


def test_same_password_hashes_differently_each_time():
    """Argon2 salts every hash; identical passwords must not share a digest."""
    assert hash_password("hunter2") != hash_password("hunter2")


def test_access_token_carries_identity_and_tenancy():
    token = create_access_token(user_id=7, business_id=3, role="owner")
    claims = decode_token(token)
    assert claims["sub"] == "7"
    assert claims["business_id"] == 3
    assert claims["role"] == "owner"
    assert claims["type"] == "access"


def test_refresh_token_is_typed_and_carries_no_tenancy():
    """A refresh token must not be usable as an access token."""
    claims = decode_token(create_refresh_token(user_id=7))
    assert claims["type"] == "refresh"
    assert "business_id" not in claims


def test_expired_token_is_rejected():
    expired = jwt.encode(
        {
            "sub": "7",
            "type": "access",
            "exp": datetime.now(timezone.utc) - timedelta(minutes=1),
        },
        settings.jwt_secret,
        algorithm="HS256",
    )
    with pytest.raises(TokenError):
        decode_token(expired)


def test_token_signed_with_another_secret_is_rejected():
    forged = jwt.encode({"sub": "7", "type": "access"}, "not-our-secret", algorithm="HS256")
    with pytest.raises(TokenError):
        decode_token(forged)


def test_malformed_stored_hash_returns_false_and_does_not_raise():
    """A corrupt password_hash column must produce a clean False (-> 401),
    never an uncaught exception (-> 500) from the login path."""
    for bad in ("not-a-hash", "", "$argon2id$truncated"):
        assert verify_password("hunter2", bad) is False
