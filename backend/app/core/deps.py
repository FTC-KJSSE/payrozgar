from typing import Annotated

from fastapi import Depends
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from app.core.errors import AppError
from app.core.security import TokenError, decode_token
from app.db.models import UserAccount
from app.db.session import get_db

bearer = HTTPBearer(auto_error=False)

DbSession = Annotated[Session, Depends(get_db)]


def get_current_user(
    db: DbSession,
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)] = None,
) -> UserAccount:
    if credentials is None:
        raise AppError("unauthorized", "Sign in to continue.", status=401)
    try:
        claims = decode_token(credentials.credentials)
    except TokenError:
        raise AppError("invalid_token", "Your session has expired.", status=401)

    if claims.get("type") != "access":
        raise AppError("invalid_token", "Your session has expired.", status=401)

    try:
        user_id = int(claims["sub"])
    except (KeyError, ValueError, TypeError):
        raise AppError("invalid_token", "Your session has expired.", status=401)

    user = db.get(UserAccount, user_id)
    if user is None or not user.is_active:
        raise AppError("account_disabled", "This account is no longer active.", status=401)

    # Tenancy is taken from the verified token and never from the request.
    return user


CurrentUser = Annotated[UserAccount, Depends(get_current_user)]


def require_owner(user: CurrentUser) -> UserAccount:
    if user.role != "owner":
        raise AppError("forbidden", "Only the owner can do this.", status=403)
    return user


OwnerUser = Annotated[UserAccount, Depends(require_owner)]
