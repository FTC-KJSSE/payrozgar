from decimal import Decimal

def register(client, phone):
    return client.post(
        "/auth/register-business",
        json={
            "business_name": "Shop",
            "category": "grocery",
            "owner_phone": phone,
            "password": "secret123",
        },
    ).json()


def headers(tokens):
    return {"Authorization": f"Bearer {tokens['access_token']}"}


def new_employee(client, tokens, name="Ravi", salary=1_500_000):
    return client.post(
        "/employees",
        headers=headers(tokens),
        json={
            "name": name,
            "joining_date": "2026-01-01",
            "salary_type": "monthly",
            "salary_amount_paise": salary,
            "ot_mode": "flat",
            "ot_rate_paise": 8_000,
        },
    ).json()["id"]


def test_draft_is_computed_and_not_stored(client, db):
    from app.db.models import PayrollRun

    tokens = register(client, "9840000001")
    new_employee(client, tokens)

    period = client.get("/payroll/2026/3", headers=headers(tokens)).json()
    assert period["status"] == "draft"
    assert period["total_net_paise"] == 1_500_000
    assert period["items"][0]["item_id"] is None
    assert db.query(PayrollRun).count() == 0


def test_draft_reflects_attendance_and_adjustments(client):
    tokens = register(client, "9840000002")
    employee = new_employee(client, tokens)
    client.put(
        "/attendance",
        headers=headers(tokens),
        json={
            "date": "2026-03-02",
            "marks": [{"employee_id": employee, "status": "absent"}],
        },
    )
    client.post(
        "/adjustments",
        headers=headers(tokens),
        json={
            "employee_id": employee,
            "kind": "advance",
            "amount_paise": 200_000,
            "date": "2026-03-10",
        },
    )
    period = client.get("/payroll/2026/3", headers=headers(tokens)).json()
    line = period["items"][0]
    assert line["absent_days"] == 1
    assert line["advances_paise"] == 200_000
    assert line["net_paise"] == 1_500_000 - 48_387 - 200_000


def test_correcting_attendance_changes_the_draft(client):
    """The stale-draft bug class the design avoids by not storing drafts."""
    tokens = register(client, "9840000003")
    employee = new_employee(client, tokens)
    client.put(
        "/attendance",
        headers=headers(tokens),
        json={"date": "2026-03-02", "marks": [{"employee_id": employee, "status": "absent"}]},
    )
    before = client.get("/payroll/2026/3", headers=headers(tokens)).json()

    client.put(
        "/attendance",
        headers=headers(tokens),
        json={"date": "2026-03-02", "marks": [{"employee_id": employee, "status": "present"}]},
    )
    after = client.get("/payroll/2026/3", headers=headers(tokens)).json()

    assert before["total_net_paise"] != after["total_net_paise"]
    assert after["total_net_paise"] == 1_500_000


def test_finalize_stores_a_snapshot(client, db):
    from app.db.models import PayrollItem, PayrollRun

    tokens = register(client, "9840000004")
    new_employee(client, tokens)
    response = client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    assert response.status_code == 200
    assert response.json()["status"] == "finalized"
    assert db.query(PayrollRun).count() == 1
    assert db.query(PayrollItem).count() == 1


def test_finalizing_twice_is_rejected(client):
    tokens = register(client, "9840000005")
    new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))
    second = client.post("/payroll/2026/3/finalize", headers=headers(tokens))
    assert second.status_code == 409
    assert second.json()["code"] == "already_finalized"


def test_finalize_race_on_duplicate_period_returns_409_not_500(client, monkeypatch):
    """If two finalize requests interleave (a double-tapped button on a slow
    connection), both can pass the pre-check and reach the INSERT. The
    UNIQUE constraint on (business, year, month) is the backstop, and the
    loser must get a clean 409, not an unhandled IntegrityError -> 500.

    Forces the race deterministically by patching the pre-check helper
    (`_existing_run`) to always report "no run yet", so the first finalize
    for this period reaches the INSERT with a row that already exists -
    exactly what a second, concurrent request would see.
    """
    import app.api.payroll as payroll_module

    tokens = register(client, "9840000017")
    new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    monkeypatch.setattr(payroll_module, "_existing_run", lambda db, business_id, year, month: None)
    response = client.post("/payroll/2026/3/finalize", headers=headers(tokens))
    assert response.status_code == 409
    assert response.json()["code"] == "already_finalized"


def test_a_finalized_payslip_survives_a_later_salary_change(client):
    """The whole reason snapshots store values instead of references."""
    tokens = register(client, "9840000006")
    employee = new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    client.patch(
        f"/employees/{employee}",
        headers=headers(tokens),
        json={"salary_amount_paise": 3_000_000},
    )
    period = client.get("/payroll/2026/3", headers=headers(tokens)).json()
    assert period["items"][0]["net_paise"] == 1_500_000


def test_a_finalized_payslip_survives_a_later_attendance_change(client, db):
    """Same property as the salary test, but for attendance: the mark is now
    refused outright (it would have changed nothing), and the snapshot keeps
    the value it was finalized with. `client` and `db` share one session bound
    to one connection/transaction in this test setup (see conftest.py), so a
    truly separate connection can't see uncommitted writes here at all.
    Instead we force a real re-read: expire every cached object so
    SQLAlchemy's identity map can't hand back a stale in-memory instance, and
    the assertion has to hit the database."""
    from app.db.models import PayrollItem

    tokens = register(client, "9840000018")
    employee = new_employee(client, tokens)
    client.put(
        "/attendance",
        headers=headers(tokens),
        json={"date": "2026-03-02", "marks": [{"employee_id": employee, "status": "absent"}]},
    )
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    late = client.put(
        "/attendance",
        headers=headers(tokens),
        json={"date": "2026-03-02", "marks": [{"employee_id": employee, "status": "present"}]},
    )
    assert late.status_code == 409
    assert late.json()["code"] == "period_finalized"

    db.expire_all()
    item = db.query(PayrollItem).filter_by(employee_id=employee).one()
    assert item.absent_days == 1
    assert item.net_paise == 1_500_000 - 48_387


def test_reopen_removes_the_snapshot_and_returns_to_draft(client, db):
    from app.db.models import PayrollItem, PayrollRun

    tokens = register(client, "9840000007")
    new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))
    response = client.post("/payroll/2026/3/reopen", headers=headers(tokens))

    assert response.status_code == 200
    assert db.query(PayrollRun).count() == 0
    assert db.query(PayrollItem).count() == 0
    assert client.get("/payroll/2026/3", headers=headers(tokens)).json()["status"] == "draft"


def test_reopening_a_draft_period_is_rejected(client):
    tokens = register(client, "9840000008")
    new_employee(client, tokens)
    response = client.post("/payroll/2026/3/reopen", headers=headers(tokens))
    assert response.status_code == 409
    assert response.json()["code"] == "not_finalized"


def test_marking_paid_records_date_method_and_reference(client):
    tokens = register(client, "9840000009")
    new_employee(client, tokens)
    period = client.post("/payroll/2026/3/finalize", headers=headers(tokens)).json()
    item_id = period["items"][0]["item_id"]

    response = client.post(
        f"/payroll/items/{item_id}/pay",
        headers=headers(tokens),
        json={"paid_on": "2026-04-01", "method": "cash", "reference": "slip-12"},
    )
    assert response.status_code == 200

    updated = client.get("/payroll/2026/3", headers=headers(tokens)).json()
    line = updated["items"][0]
    assert line["payment_status"] == "paid"
    assert line["paid_on"] == "2026-04-01"
    assert line["method"] == "cash"
    assert updated["fully_paid"] is True


def test_fully_paid_is_false_until_every_item_is_paid(client):
    tokens = register(client, "9840000010")
    new_employee(client, tokens, name="A")
    new_employee(client, tokens, name="B")
    period = client.post("/payroll/2026/3/finalize", headers=headers(tokens)).json()

    client.post(
        f"/payroll/items/{period['items'][0]['item_id']}/pay",
        headers=headers(tokens),
        json={"paid_on": "2026-04-01"},
    )
    updated = client.get("/payroll/2026/3", headers=headers(tokens)).json()
    assert updated["fully_paid"] is False


def test_cannot_pay_another_businesses_payroll_item(client):
    alice = register(client, "9840000011")
    bob = register(client, "9840000012")
    new_employee(client, alice)
    period = client.post("/payroll/2026/3/finalize", headers=headers(alice)).json()
    item_id = period["items"][0]["item_id"]

    response = client.post(
        f"/payroll/items/{item_id}/pay",
        headers=headers(bob),
        json={"paid_on": "2026-04-01"},
    )
    assert response.status_code == 404


def test_cannot_read_another_businesses_payroll(client):
    alice = register(client, "9840000019")
    bob = register(client, "9840000020")
    new_employee(client, alice, name="Alice's Employee")
    client.post("/payroll/2026/3/finalize", headers=headers(alice))
    new_employee(client, bob, name="Bob's Employee")

    period = client.get("/payroll/2026/3", headers=headers(bob)).json()
    assert period["status"] == "draft"
    assert [line["employee_name"] for line in period["items"]] == ["Bob's Employee"]


def test_cannot_reopen_another_businesses_payroll(client):
    alice = register(client, "9840000024")
    bob = register(client, "9840000025")
    new_employee(client, alice)
    client.post("/payroll/2026/3/finalize", headers=headers(alice))

    response = client.post("/payroll/2026/3/reopen", headers=headers(bob))
    assert response.status_code == 409
    assert response.json()["code"] == "not_finalized"


def test_employee_cannot_read_payroll(client):
    tokens = register(client, "9840000026")
    employee = new_employee(client, tokens)
    client.post(
        f"/employees/{employee}/account",
        headers=headers(tokens),
        json={"phone": "9840000027", "password": "staffpass"},
    )
    staff = client.post(
        "/auth/login", json={"phone": "9840000027", "password": "staffpass"}
    ).json()

    assert client.get("/payroll/2026/3", headers=headers(staff)).status_code == 403


def test_employee_cannot_reopen_payroll(client):
    tokens = register(client, "9840000028")
    employee = new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))
    client.post(
        f"/employees/{employee}/account",
        headers=headers(tokens),
        json={"phone": "9840000029", "password": "staffpass"},
    )
    staff = client.post(
        "/auth/login", json={"phone": "9840000029", "password": "staffpass"}
    ).json()

    assert client.post("/payroll/2026/3/reopen", headers=headers(staff)).status_code == 403


def test_employee_cannot_mark_paid(client):
    tokens = register(client, "9840000030")
    employee = new_employee(client, tokens)
    period = client.post("/payroll/2026/3/finalize", headers=headers(tokens)).json()
    item_id = period["items"][0]["item_id"]
    client.post(
        f"/employees/{employee}/account",
        headers=headers(tokens),
        json={"phone": "9840000031", "password": "staffpass"},
    )
    staff = client.post(
        "/auth/login", json={"phone": "9840000031", "password": "staffpass"}
    ).json()

    response = client.post(
        f"/payroll/items/{item_id}/pay",
        headers=headers(staff),
        json={"paid_on": "2026-04-01"},
    )
    assert response.status_code == 403


def test_reopening_a_period_with_payments_is_rejected(client, db):
    from app.db.models import PayrollItem, PayrollRun

    tokens = register(client, "9840000032")
    new_employee(client, tokens)
    period = client.post("/payroll/2026/3/finalize", headers=headers(tokens)).json()
    item_id = period["items"][0]["item_id"]
    client.post(
        f"/payroll/items/{item_id}/pay",
        headers=headers(tokens),
        json={"paid_on": "2026-04-01"},
    )

    response = client.post("/payroll/2026/3/reopen", headers=headers(tokens))
    assert response.status_code == 409
    assert response.json()["code"] == "has_payments"
    # nothing was destroyed
    assert db.query(PayrollRun).count() == 1
    assert db.query(PayrollItem).count() == 1


def test_finalize_rejects_amounts_that_overflow_int32(client):
    tokens = register(client, "9840000033")
    employee = new_employee(client, tokens)
    for _ in range(2):
        client.post(
            "/adjustments",
            headers=headers(tokens),
            json={
                "employee_id": employee,
                "kind": "advance",
                "amount_paise": 2_147_483_647,
                "date": "2026-03-10",
            },
        )

    response = client.post("/payroll/2026/3/finalize", headers=headers(tokens))
    assert response.status_code == 422
    assert "Ravi" in response.json()["message"]


def test_finalize_with_overflowing_amount_does_not_persist_anything(client, db):
    """A rejected finalize must not leave a half-written run behind."""
    from app.db.models import PayrollItem, PayrollRun

    tokens = register(client, "9840000034")
    employee = new_employee(client, tokens)
    for _ in range(2):
        client.post(
            "/adjustments",
            headers=headers(tokens),
            json={
                "employee_id": employee,
                "kind": "advance",
                "amount_paise": 2_147_483_647,
                "date": "2026-03-10",
            },
        )
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    assert db.query(PayrollRun).count() == 0
    assert db.query(PayrollItem).count() == 0


def test_finalized_payslip_keeps_original_name_after_employee_is_renamed(client, db):
    """Same immutability property as salary/attendance, applied to the name."""
    from app.db.models import PayrollItem

    tokens = register(client, "9840000035")
    employee = new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    client.patch(
        f"/employees/{employee}",
        headers=headers(tokens),
        json={"name": "Renamed Later"},
    )

    db.expire_all()
    item = db.query(PayrollItem).filter_by(employee_id=employee).one()
    assert item.employee_name == "Ravi"

    period = client.get("/payroll/2026/3", headers=headers(tokens)).json()
    assert period["items"][0]["employee_name"] == "Ravi"


def test_repaying_an_already_paid_item_is_rejected(client):
    tokens = register(client, "9840000036")
    new_employee(client, tokens)
    period = client.post("/payroll/2026/3/finalize", headers=headers(tokens)).json()
    item_id = period["items"][0]["item_id"]

    first = client.post(
        f"/payroll/items/{item_id}/pay",
        headers=headers(tokens),
        json={"paid_on": "2026-04-01", "method": "cash", "reference": "slip-1"},
    )
    assert first.status_code == 200

    second = client.post(
        f"/payroll/items/{item_id}/pay",
        headers=headers(tokens),
        json={"paid_on": "2026-04-15", "method": "upi", "reference": "slip-2"},
    )
    assert second.status_code == 409
    assert second.json()["code"] == "already_paid"

    unchanged = client.get("/payroll/2026/3", headers=headers(tokens)).json()
    line = unchanged["items"][0]
    assert line["paid_on"] == "2026-04-01"
    assert line["method"] == "cash"
    assert line["reference"] == "slip-1"


def test_paid_on_cannot_be_before_the_period(client):
    tokens = register(client, "9840000037")
    new_employee(client, tokens)
    period = client.post("/payroll/2026/3/finalize", headers=headers(tokens)).json()
    item_id = period["items"][0]["item_id"]

    response = client.post(
        f"/payroll/items/{item_id}/pay",
        headers=headers(tokens),
        json={"paid_on": "1900-01-01"},
    )
    assert response.status_code == 422


def test_paid_on_cannot_be_in_the_future(client):
    tokens = register(client, "9840000038")
    new_employee(client, tokens)
    period = client.post("/payroll/2026/3/finalize", headers=headers(tokens)).json()
    item_id = period["items"][0]["item_id"]

    response = client.post(
        f"/payroll/items/{item_id}/pay",
        headers=headers(tokens),
        json={"paid_on": "2099-01-01"},
    )
    assert response.status_code == 422


def test_finalize_and_reopen_are_audited(client, db):
    from app.db.models import AuditLog

    tokens = register(client, "9840000013")
    new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))
    client.post("/payroll/2026/3/reopen", headers=headers(tokens))

    actions = {a.action for a in db.query(AuditLog).filter_by(entity="payroll_run").all()}
    assert actions == {"finalize", "reopen"}


def test_employee_cannot_finalize_payroll(client):
    tokens = register(client, "9840000014")
    employee = new_employee(client, tokens)
    client.post(
        f"/employees/{employee}/account",
        headers=headers(tokens),
        json={"phone": "9840000015", "password": "staffpass"},
    )
    staff = client.post(
        "/auth/login", json={"phone": "9840000015", "password": "staffpass"}
    ).json()

    assert client.post("/payroll/2026/3/finalize", headers=headers(staff)).status_code == 403


def test_month_must_be_valid(client):
    tokens = register(client, "9840000016")
    assert client.get("/payroll/2026/13", headers=headers(tokens)).status_code == 400


def test_finalize_with_no_employees_is_rejected(client):
    tokens = register(client, "9840000021")
    response = client.post("/payroll/2026/3/finalize", headers=headers(tokens))
    assert response.status_code == 400


def test_reopen_of_nonexistent_period_is_rejected(client):
    tokens = register(client, "9840000022")
    response = client.post("/payroll/2026/3/reopen", headers=headers(tokens))
    assert response.status_code == 409


def test_pay_nonexistent_item_returns_404(client):
    tokens = register(client, "9840000023")
    response = client.post(
        "/payroll/items/999999/pay",
        headers=headers(tokens),
        json={"paid_on": "2026-04-01"},
    )
    assert response.status_code == 404


def test_a_period_that_has_not_ended_cannot_be_finalized(client):
    """Finalizing the current month freezes a full month's pay for every
    monthly employee: the absences not yet marked can never reach the
    snapshot, and reopen is refused once a payment is recorded."""
    from datetime import date

    tokens = register(client, "9841000001")
    new_employee(client, tokens)
    today = date.today()

    response = client.post(
        f"/payroll/{today.year}/{today.month}/finalize", headers=headers(tokens)
    )
    assert response.status_code == 409
    assert response.json()["code"] == "period_not_ended"
    assert set(response.json()) == {"code", "message", "detail"}


def test_a_future_period_cannot_be_finalized(client):
    tokens = register(client, "9841000002")
    new_employee(client, tokens)
    response = client.post("/payroll/2099/12/finalize", headers=headers(tokens))
    assert response.status_code == 409
    assert response.json()["code"] == "period_not_ended"


def test_a_finished_period_can_still_be_finalized(client):
    tokens = register(client, "9841000003")
    new_employee(client, tokens)
    assert client.post(
        "/payroll/2026/3/finalize", headers=headers(tokens)
    ).status_code == 200


def test_an_adjustment_dated_inside_a_finalized_period_is_refused(client, db):
    """A 201 here is a lie: the payslip is frozen, so the advance the owner
    just recorded affects nothing."""
    from app.db.models import Adjustment

    tokens = register(client, "9841000004")
    employee = new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    response = client.post(
        "/adjustments",
        headers=headers(tokens),
        json={
            "employee_id": employee,
            "kind": "advance",
            "amount_paise": 50_000,
            "date": "2026-03-10",
        },
    )
    assert response.status_code == 409
    assert response.json()["code"] == "period_finalized"
    assert "2026-03" in response.json()["message"]
    assert db.query(Adjustment).count() == 0


def test_an_adjustment_in_an_open_period_is_still_accepted(client):
    tokens = register(client, "9841000005")
    employee = new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    assert client.post(
        "/adjustments",
        headers=headers(tokens),
        json={
            "employee_id": employee,
            "kind": "advance",
            "amount_paise": 50_000,
            "date": "2026-04-10",
        },
    ).status_code == 201


def test_attendance_inside_a_finalized_period_is_refused_and_writes_nothing(client, db):
    from app.db.models import Attendance

    tokens = register(client, "9841000006")
    employee = new_employee(client, tokens)
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    response = client.put(
        "/attendance",
        headers=headers(tokens),
        json={"date": "2026-03-04", "marks": [{"employee_id": employee, "status": "absent"}]},
    )
    assert response.status_code == 409
    assert response.json()["code"] == "period_finalized"
    assert db.query(Attendance).count() == 0


def test_draft_and_finalized_lines_are_in_the_same_order(client):
    """Mixed case: a Python sort puts 'Zeta' before 'bina', Postgres does not.
    The owner reviews one order and hands out cash against the other."""
    tokens = register(client, "9841000007")
    for name in ("Zeta", "bina", "Amit", "chandra"):
        new_employee(client, tokens, name)

    draft = client.get("/payroll/2026/3", headers=headers(tokens)).json()
    finalized = client.post("/payroll/2026/3/finalize", headers=headers(tokens)).json()
    order = [line["employee_name"] for line in draft["items"]]

    assert order == [line["employee_name"] for line in finalized["items"]]
    assert order == [
        line["employee_name"]
        for line in client.get("/payroll/2026/3", headers=headers(tokens)).json()["items"]
    ]


def test_the_int32_guard_actually_visits_every_money_field():
    """`field.type is not int` compares against the type object, so adding
    `from __future__ import annotations` to app/services/payroll.py would turn
    every annotation into the string "int" and silently disable all 13 range
    checks - returning finalize to a 500 at insert."""
    import dataclasses

    from app.api.payroll import _check_snapshot_fits_int32
    from app.core.errors import AppError
    from app.db.models import Employee
    from app.schemas.employee import INT32_MAX
    from app.services.payroll import PayrollSnapshot

    zero = PayrollSnapshot(
        **{
            f.name: (Decimal("0") if f.name == "ot_hours" else 0)
            for f in dataclasses.fields(PayrollSnapshot)
        }
    )
    employee = Employee(name="Ravi")
    _check_snapshot_fits_int32(employee, zero)  # in range: no error

    caught = []
    for field in dataclasses.fields(PayrollSnapshot):
        if field.name == "ot_hours":
            continue
        overflowed = dataclasses.replace(zero, **{field.name: INT32_MAX + 1})
        try:
            _check_snapshot_fits_int32(employee, overflowed)
        except AppError as error:
            assert error.code == "amount_out_of_range"
            assert field.name in error.message
            caught.append(field.name)

    assert len(caught) == 13, f"guard skipped {13 - len(caught)} money fields: {caught}"


def test_deleting_an_adjustment_inside_a_finalized_period_is_refused(client, db):
    """Same lie as creating one: the payslip is frozen, so the removal the
    owner just confirmed changes nothing they are about to pay out."""
    from app.db.models import Adjustment

    tokens = register(client, "9841000008")
    employee = new_employee(client, tokens)
    adjustment = client.post(
        "/adjustments",
        headers=headers(tokens),
        json={
            "employee_id": employee,
            "kind": "advance",
            "amount_paise": 50_000,
            "date": "2026-03-10",
        },
    ).json()["id"]
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    response = client.delete(f"/adjustments/{adjustment}", headers=headers(tokens))
    assert response.status_code == 409
    assert response.json()["code"] == "period_finalized"
    assert db.query(Adjustment).count() == 1


def test_draft_lines_carry_no_period_label(client):
    """The draft's own year/month is the label; a draft line belongs to no run."""
    from datetime import date

    tokens = register(client, "9880000060")
    new_employee(client, tokens, "A")
    today = date.today()
    body = client.get(f"/payroll/{today.year}/{today.month}", headers=headers(tokens)).json()
    assert body["items"][0]["period_year"] is None
    assert body["items"][0]["period_month"] is None
