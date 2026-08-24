"""Probe for the conftest transaction-isolation fix (defect D).

`register_business` calls db.rollback() in its IntegrityError handler. The
probe forces that path, then commits again on the same session and checks
that nothing escaped the fixture's transaction into the real test database.
"""
from sqlalchemy import text

import app.api.auth as auth_module
from app.db.models import UserAccount
from tests.conftest import engine

ESCAPE_PHONE = "9700000001"
PROBE_PHONE = "9700000002"


def _register(client, phone):
    return client.post(
        "/auth/register-business",
        json={
            "business_name": "Probe",
            "category": "grocery",
            "owner_phone": phone,
            "password": "secret123",
        },
    )


def _rows_outside(phone):
    """Read on a SEPARATE connection: only committed-and-escaped rows show up."""
    with engine.connect() as outside:
        return outside.execute(
            text("select count(*) from user_account where phone = :p"), {"p": phone}
        ).scalar()


def test_in_request_rollback_leaves_the_outer_transaction_alive(client, db, monkeypatch):
    _register(client, ESCAPE_PHONE)
    monkeypatch.setattr(auth_module, "_phone_taken", lambda db, phone: False)
    assert _register(client, ESCAPE_PHONE).status_code == 409  # hits db.rollback()

    # The outer transaction must still be alive: rows written before the
    # in-request rollback are still visible on this session.
    assert db.query(UserAccount).filter_by(phone=ESCAPE_PHONE).count() == 1

    # And a later commit on the same session must NOT escape the fixture.
    assert _register(client, PROBE_PHONE).status_code == 201
    assert _rows_outside(PROBE_PHONE) == 0, "probe-escape persisted"


def test_nothing_persisted_from_the_previous_test(client):
    assert _rows_outside(ESCAPE_PHONE) == 0
    assert _rows_outside(PROBE_PHONE) == 0
    # Freshly registerable => the previous test's rows really are gone.
    assert _register(client, ESCAPE_PHONE).status_code == 201
