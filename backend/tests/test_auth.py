def register(client, phone="9800001111", password="secret123"):
    return client.post(
        "/auth/register-business",
        json={
            "business_name": "Sharma Kirana",
            "category": "grocery",
            "owner_phone": phone,
            "password": password,
        },
    )


def test_register_creates_business_and_returns_tokens(client):
    response = register(client)
    assert response.status_code == 201
    body = response.json()
    assert body["role"] == "owner"
    assert body["access_token"] and body["refresh_token"]


def test_duplicate_phone_is_rejected(client):
    register(client, phone="9800002222")
    response = register(client, phone="9800002222")
    assert response.status_code == 409
    assert response.json()["code"] == "phone_taken"


def test_login_succeeds_with_correct_password(client):
    register(client, phone="9800003333", password="secret123")
    response = client.post(
        "/auth/login", json={"phone": "9800003333", "password": "secret123"}
    )
    assert response.status_code == 200
    assert response.json()["role"] == "owner"


def test_login_fails_with_wrong_password(client):
    register(client, phone="9800004444", password="secret123")
    response = client.post(
        "/auth/login", json={"phone": "9800004444", "password": "nope"}
    )
    assert response.status_code == 401
    assert response.json()["code"] == "bad_credentials"


def test_unknown_phone_returns_the_same_error_as_a_wrong_password(client):
    """Do not let the error reveal which phone numbers are registered."""
    response = client.post(
        "/auth/login", json={"phone": "9999999999", "password": "whatever"}
    )
    assert response.status_code == 401
    assert response.json()["code"] == "bad_credentials"


def test_account_locks_after_five_failed_attempts(client):
    register(client, phone="9800005555", password="secret123")
    for _ in range(5):
        client.post("/auth/login", json={"phone": "9800005555", "password": "nope"})
    response = client.post(
        "/auth/login", json={"phone": "9800005555", "password": "secret123"}
    )
    assert response.status_code == 429
    assert response.json()["code"] == "too_many_attempts"


def test_successful_login_resets_the_failure_counter(client, db):
    from app.db.models import UserAccount

    register(client, phone="9800006666", password="secret123")
    for _ in range(3):
        client.post("/auth/login", json={"phone": "9800006666", "password": "nope"})
    client.post("/auth/login", json={"phone": "9800006666", "password": "secret123"})
    user = db.query(UserAccount).filter_by(phone="9800006666").one()
    assert user.failed_attempts == 0


def test_refresh_returns_a_new_access_token(client):
    tokens = register(client, phone="9800007777").json()
    response = client.post(
        "/auth/refresh", json={"refresh_token": tokens["refresh_token"]}
    )
    assert response.status_code == 200
    assert response.json()["access_token"]


def test_refresh_is_refused_for_a_deactivated_account(client, db):
    from app.db.models import UserAccount

    tokens = register(client, phone="9800008888").json()
    user = db.query(UserAccount).filter_by(phone="9800008888").one()
    user.is_active = False
    db.flush()
    response = client.post(
        "/auth/refresh", json={"refresh_token": tokens["refresh_token"]}
    )
    assert response.status_code == 401


def test_an_access_token_cannot_be_used_to_refresh(client):
    tokens = register(client, phone="9800009999").json()
    response = client.post(
        "/auth/refresh", json={"refresh_token": tokens["access_token"]}
    )
    assert response.status_code == 401


def test_unknown_phone_still_performs_a_password_verification(client, monkeypatch):
    """Guards the enumeration fix: both paths must pay the Argon2 cost.
    A timing assertion would be flaky, so count the verify calls instead."""
    calls = []
    import app.api.auth as auth_module

    real = auth_module.verify_password
    monkeypatch.setattr(
        auth_module,
        "verify_password",
        lambda pw, h: calls.append(h) or real(pw, h),
    )
    response = client.post(
        "/auth/login", json={"phone": "9999999999", "password": "whatever"}
    )
    assert response.status_code == 401
    assert len(calls) == 1, "unknown-phone path must still verify against the dummy hash"


def test_validation_errors_use_the_project_error_shape(client):
    """Every error the API returns must be parseable by one client-side path."""
    response = client.post(
        "/auth/register-business",
        json={
            "business_name": "X",
            "category": "g",
            "owner_phone": "98",
            "password": "1",
        },
    )
    assert response.status_code == 422
    body = response.json()
    assert set(body) == {"code", "message", "detail"}
    assert body["code"] == "validation_error"
    assert body["detail"]["fields"]


def test_registration_race_on_duplicate_phone_returns_409_not_500(client, monkeypatch):
    """If two registrations interleave, the DB's UNIQUE constraint is the backstop.
    The loser must get a clean 409, not an unhandled IntegrityError.

    Forces the race deterministically by patching the pre-check helper
    (`_phone_taken`) to always report "free", so the first registration for
    this phone reaches the INSERT with a row that already exists — exactly
    what a second, concurrent request would see.
    """
    import app.api.auth as auth_module

    register(client, phone="9812345678")
    monkeypatch.setattr(auth_module, "_phone_taken", lambda db, phone: False)
    response = register(client, phone="9812345678")
    assert response.status_code == 409
    assert response.json()["code"] == "phone_taken"


def _verify_calls(monkeypatch):
    """Count Argon2 verifications per request: the enumeration guard is about
    every path paying the same cost, and a timing assertion would be flaky."""
    calls = []
    import app.api.auth as auth_module

    real = auth_module.verify_password
    monkeypatch.setattr(
        auth_module, "verify_password", lambda pw, h: calls.append(h) or real(pw, h)
    )
    return calls


def _lock_out(client, phone):
    for _ in range(5):
        client.post("/auth/login", json={"phone": phone, "password": "nope"})


def test_a_locked_account_looks_like_a_wrong_password_to_a_guesser(client, monkeypatch):
    """A 429 for someone who does not know the password proves the number is
    registered - five junk guesses is all it costs."""
    register(client, phone="9820000001", password="secret123")
    _lock_out(client, "9820000001")

    calls = _verify_calls(monkeypatch)
    response = client.post(
        "/auth/login", json={"phone": "9820000001", "password": "still-wrong"}
    )
    assert response.status_code == 401
    assert response.json()["code"] == "bad_credentials"
    assert len(calls) == 1, "the locked path must still pay the Argon2 cost"


def test_a_locked_out_owner_who_knows_their_password_is_told_why(client):
    register(client, phone="9820000002", password="secret123")
    _lock_out(client, "9820000002")
    response = client.post(
        "/auth/login", json={"phone": "9820000002", "password": "secret123"}
    )
    assert response.status_code == 429
    assert response.json()["code"] == "too_many_attempts"


def test_a_deactivated_account_is_not_identifiable_without_the_password(client, db, monkeypatch):
    """account_disabled on a wrong password identifies the number in a single
    request, by error code and by a 20x timing tell."""
    from app.db.models import UserAccount

    register(client, phone="9820000003", password="secret123")
    db.query(UserAccount).filter_by(phone="9820000003").one().is_active = False
    db.flush()

    calls = _verify_calls(monkeypatch)
    response = client.post(
        "/auth/login", json={"phone": "9820000003", "password": "wrong"}
    )
    assert response.status_code == 401
    assert response.json()["code"] == "bad_credentials"
    assert len(calls) == 1, "the disabled path must still pay the Argon2 cost"


def test_a_deactivated_account_is_told_why_once_the_password_verifies(client, db):
    from app.db.models import UserAccount

    register(client, phone="9820000004", password="secret123")
    db.query(UserAccount).filter_by(phone="9820000004").one().is_active = False
    db.flush()
    response = client.post(
        "/auth/login", json={"phone": "9820000004", "password": "secret123"}
    )
    assert response.status_code == 401
    assert response.json()["code"] == "account_disabled"


def test_guessing_against_a_locked_account_does_not_extend_the_lockout(client, db):
    """The counter must behave exactly as before: the lockout window is set
    once, not pushed back by every further guess."""
    from app.db.models import UserAccount

    register(client, phone="9820000005", password="secret123")
    _lock_out(client, "9820000005")
    user = db.query(UserAccount).filter_by(phone="9820000005").one()
    locked_until, attempts = user.locked_until, user.failed_attempts

    client.post("/auth/login", json={"phone": "9820000005", "password": "nope"})
    db.expire_all()
    user = db.query(UserAccount).filter_by(phone="9820000005").one()
    assert user.locked_until == locked_until
    assert user.failed_attempts == attempts


def test_refresh_with_a_non_numeric_subject_is_a_401_not_a_500(client):
    """deps.get_current_user guards this; auth.refresh must agree."""
    from app.core.security import create_refresh_token

    token = create_refresh_token("not-a-number")
    response = client.post("/auth/refresh", json={"refresh_token": token})
    assert response.status_code == 401
    assert response.json()["code"] == "invalid_token"
