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


def new_employee(client, tokens):
    return client.post(
        "/employees",
        headers=headers(tokens),
        json={
            "name": "Ravi",
            "joining_date": "2026-01-01",
            "salary_type": "monthly",
            "salary_amount_paise": 1_500_000,
            "ot_mode": "flat",
            "ot_rate_paise": 8_000,
        },
    ).json()["id"]


def add(client, tokens, employee, kind="advance", amount=200_000, day="2026-03-10"):
    return client.post(
        "/adjustments",
        headers=headers(tokens),
        json={
            "employee_id": employee,
            "kind": kind,
            "amount_paise": amount,
            "date": day,
            "reason": "festival advance",
        },
    )


def test_owner_records_an_advance(client):
    tokens = register(client, "9830000001")
    employee = new_employee(client, tokens)
    response = add(client, tokens, employee)
    assert response.status_code == 201
    assert response.json()["amount_paise"] == 200_000


def test_amount_must_be_positive(client):
    """Sign is carried by `kind`; a negative amount would double-negate."""
    tokens = register(client, "9830000002")
    employee = new_employee(client, tokens)
    assert add(client, tokens, employee, amount=-1).status_code == 422
    assert add(client, tokens, employee, amount=0).status_code == 422


def test_adjustments_filter_by_month(client):
    tokens = register(client, "9830000003")
    employee = new_employee(client, tokens)
    add(client, tokens, employee, day="2026-03-10")
    add(client, tokens, employee, day="2026-04-10")

    rows = client.get("/adjustments?month=2026-03", headers=headers(tokens)).json()
    assert len(rows) == 1


def test_cannot_record_an_adjustment_for_another_businesses_employee(client):
    alice = register(client, "9830000004")
    bob = register(client, "9830000005")
    employee = new_employee(client, alice)
    assert add(client, bob, employee).status_code == 404


def test_cannot_delete_another_businesses_adjustment(client):
    alice = register(client, "9830000006")
    bob = register(client, "9830000007")
    employee = new_employee(client, alice)
    adjustment_id = add(client, alice, employee).json()["id"]

    assert client.delete(
        f"/adjustments/{adjustment_id}", headers=headers(bob)
    ).status_code == 404


def test_deleting_an_adjustment_is_audited(client, db):
    from app.db.models import AuditLog

    tokens = register(client, "9830000008")
    employee = new_employee(client, tokens)
    adjustment_id = add(client, tokens, employee).json()["id"]
    client.delete(f"/adjustments/{adjustment_id}", headers=headers(tokens))

    entries = db.query(AuditLog).filter_by(entity="adjustment", action="delete").all()
    assert len(entries) == 1
    assert entries[0].detail["amount_paise"] == 200_000


def test_cannot_list_another_businesses_adjustments(client):
    """Cross-tenant regression: bob must not see alice's adjustments, even
    when bob's own business has adjustments of its own. Bob's token is
    minted through his own register-business call, independently of
    alice's objects."""
    alice = register(client, "9830000009")
    bob = register(client, "9830000010")

    alice_employee = new_employee(client, alice)
    add(client, alice, alice_employee, amount=200_000)

    bob_employee = new_employee(client, bob)
    add(client, bob, bob_employee, amount=300_000)

    rows = client.get("/adjustments", headers=headers(bob)).json()
    assert len(rows) == 1
    assert rows[0]["amount_paise"] == 300_000


def test_kind_must_be_one_of_the_three_literals(client):
    tokens = register(client, "9830000011")
    employee = new_employee(client, tokens)
    assert add(client, tokens, employee, kind="bonus").status_code == 422


def test_amount_cannot_overflow_the_integer_column(client):
    tokens = register(client, "9830000012")
    employee = new_employee(client, tokens)
    assert add(client, tokens, employee, amount=99_999_999_999).status_code == 422


def test_bad_month_returns_app_error_shape(client):
    tokens = register(client, "9830000013")
    response = client.get("/adjustments?month=not-a-month", headers=headers(tokens))
    assert response.status_code == 400
    body = response.json()
    assert set(body.keys()) >= {"code", "message", "detail"}


def test_deleting_a_nonexistent_adjustment_is_404(client):
    tokens = register(client, "9830000014")
    response = client.delete("/adjustments/999999", headers=headers(tokens))
    assert response.status_code == 404
