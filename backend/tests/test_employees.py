from datetime import date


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


def new_employee(client, tokens, name="Ravi"):
    return client.post(
        "/employees",
        headers=headers(tokens),
        json={
            "name": name,
            "joining_date": "2026-01-01",
            "salary_type": "monthly",
            "salary_amount_paise": 1_500_000,
            "ot_mode": "flat",
            "ot_rate_paise": 8_000,
        },
    )


def test_owner_creates_and_lists_employees(client):
    tokens = register(client, "9810000001")
    assert new_employee(client, tokens).status_code == 201
    listing = client.get("/employees", headers=headers(tokens))
    assert listing.status_code == 200
    assert [e["name"] for e in listing.json()] == ["Ravi"]


def test_flat_ot_mode_requires_a_rate(client):
    tokens = register(client, "9810000002")
    response = client.post(
        "/employees",
        headers=headers(tokens),
        json={
            "name": "Ravi",
            "joining_date": "2026-01-01",
            "salary_type": "monthly",
            "salary_amount_paise": 1_500_000,
            "ot_mode": "flat",
            "ot_rate_paise": 0,
        },
    )
    assert response.status_code == 422


def test_employee_is_deactivated_not_deleted(client):
    """FR-02: history must survive, so there is no hard delete."""
    tokens = register(client, "9810000003")
    employee_id = new_employee(client, tokens).json()["id"]
    assert client.post(
        f"/employees/{employee_id}/deactivate", headers=headers(tokens)
    ).status_code == 200

    detail = client.get(f"/employees/{employee_id}", headers=headers(tokens)).json()
    assert detail["is_active"] is False

    active_only = client.get("/employees", headers=headers(tokens)).json()
    assert active_only == []

    with_inactive = client.get(
        "/employees?include_inactive=true", headers=headers(tokens)
    ).json()
    assert len(with_inactive) == 1


def test_one_business_cannot_read_another_businesses_employee(client):
    """Acceptance criterion: cross-tenant reads are impossible."""
    alice = register(client, "9810000004")
    bob = register(client, "9810000005")
    employee_id = new_employee(client, alice, name="Alice staff").json()["id"]

    response = client.get(f"/employees/{employee_id}", headers=headers(bob))
    assert response.status_code == 404
    assert response.json()["code"] == "not_found"


def test_one_business_cannot_edit_another_businesses_employee(client):
    alice = register(client, "9810000006")
    bob = register(client, "9810000007")
    employee_id = new_employee(client, alice).json()["id"]

    response = client.patch(
        f"/employees/{employee_id}",
        headers=headers(bob),
        json={"salary_amount_paise": 1},
    )
    assert response.status_code == 404


def test_owner_creates_an_employee_login_and_that_employee_can_sign_in(client):
    tokens = register(client, "9810000008")
    employee_id = new_employee(client, tokens).json()["id"]

    created = client.post(
        f"/employees/{employee_id}/account",
        headers=headers(tokens),
        json={"phone": "9810000009", "password": "staffpass"},
    )
    assert created.status_code == 201

    login = client.post(
        "/auth/login", json={"phone": "9810000009", "password": "staffpass"}
    )
    assert login.status_code == 200
    assert login.json()["role"] == "employee"


def test_employee_cannot_create_employees(client):
    tokens = register(client, "9810000010")
    employee_id = new_employee(client, tokens).json()["id"]
    client.post(
        f"/employees/{employee_id}/account",
        headers=headers(tokens),
        json={"phone": "9810000011", "password": "staffpass"},
    )
    staff = client.post(
        "/auth/login", json={"phone": "9810000011", "password": "staffpass"}
    ).json()

    assert new_employee(client, staff, name="Sneaky").status_code == 403


def test_owner_resets_an_employee_password(client):
    tokens = register(client, "9810000012")
    employee_id = new_employee(client, tokens).json()["id"]
    client.post(
        f"/employees/{employee_id}/account",
        headers=headers(tokens),
        json={"phone": "9810000013", "password": "staffpass"},
    )

    assert client.post(
        f"/employees/{employee_id}/account/reset-password",
        headers=headers(tokens),
        json={"password": "newpass123"},
    ).status_code == 200

    assert client.post(
        "/auth/login", json={"phone": "9810000013", "password": "newpass123"}
    ).status_code == 200


def test_deactivating_an_employee_disables_their_login(client, db):
    from app.db.models import UserAccount

    tokens = register(client, "9810000014")
    employee_id = new_employee(client, tokens).json()["id"]
    client.post(
        f"/employees/{employee_id}/account",
        headers=headers(tokens),
        json={"phone": "9810000015", "password": "staffpass"},
    )
    client.post(f"/employees/{employee_id}/deactivate", headers=headers(tokens))

    account = db.query(UserAccount).filter_by(phone="9810000015").one()
    assert account.is_active is False


def test_salary_change_is_audited(client, db):
    from app.db.models import AuditLog

    tokens = register(client, "9810000016")
    employee_id = new_employee(client, tokens).json()["id"]
    client.patch(
        f"/employees/{employee_id}",
        headers=headers(tokens),
        json={"salary_amount_paise": 1_800_000},
    )
    entries = db.query(AuditLog).filter_by(entity="employee", action="update").all()
    assert len(entries) == 1
    assert entries[0].detail["salary_amount_paise"] == [1_500_000, 1_800_000]


def test_employee_account_race_on_duplicate_phone_returns_409_not_500(client, monkeypatch):
    """Concurrent account creation must lose cleanly on the UNIQUE constraint."""
    tokens = register(client, "9814000001")
    first = new_employee(client, tokens, "First").json()["id"]
    second = new_employee(client, tokens, "Second").json()["id"]
    client.post(
        f"/employees/{first}/account",
        headers=headers(tokens),
        json={"phone": "9814000099", "password": "staffpass"},
    )

    import app.api.employees as employees_module

    monkeypatch.setattr(employees_module, "_phone_taken", lambda db, phone: False)
    response = client.post(
        f"/employees/{second}/account",
        headers=headers(tokens),
        json={"phone": "9814000099", "password": "staffpass"},
    )
    assert response.status_code == 409
    assert response.json()["code"] == "phone_taken"


def test_patch_cannot_leave_a_flat_ot_employee_with_a_zero_rate(client):
    """Editing must not produce a state creation would reject: a flat-rate
    employee with rate 0 works overtime and is silently paid nothing for it."""
    tokens = register(client, "9814000002")
    employee = client.post(
        "/employees",
        headers=headers(tokens),
        json={
            "name": "Ravi",
            "joining_date": "2026-01-01",
            "salary_type": "monthly",
            "salary_amount_paise": 1_500_000,
            "ot_mode": "multiplier",
            "ot_multiplier": "1.5",
        },
    ).json()["id"]

    response = client.patch(
        f"/employees/{employee}", headers=headers(tokens), json={"ot_mode": "flat"}
    )
    assert response.status_code == 422
    assert response.json()["code"] == "invalid_ot_config"

    detail = client.get(f"/employees/{employee}", headers=headers(tokens)).json()
    assert detail["ot_mode"] == "multiplier"


def test_patch_to_flat_with_a_rate_in_the_same_request_succeeds(client):
    """The valid version of the same edit must still work."""
    tokens = register(client, "9814000003")
    employee = client.post(
        "/employees",
        headers=headers(tokens),
        json={
            "name": "Ravi",
            "joining_date": "2026-01-01",
            "salary_type": "monthly",
            "salary_amount_paise": 1_500_000,
            "ot_mode": "multiplier",
            "ot_multiplier": "1.5",
        },
    ).json()["id"]

    response = client.patch(
        f"/employees/{employee}",
        headers=headers(tokens),
        json={"ot_mode": "flat", "ot_rate_paise": 8_000},
    )
    assert response.status_code == 200
    assert response.json()["ot_mode"] == "flat"


def test_salary_beyond_int32_is_rejected_not_500(client):
    """Every *_paise column is a Postgres INTEGER. Without an upper bound on the
    schema, an oversized salary escapes validation and blows up at insert time as
    an unhandled 500 instead of the app's error shape."""
    tokens = register(client, "9810009901")
    response = client.post(
        "/employees",
        headers=headers(tokens),
        json={
            "name": "Ravi",
            "joining_date": "2026-01-01",
            "salary_type": "monthly",
            "salary_amount_paise": 99_999_999_999,
            "ot_mode": "flat",
            "ot_rate_paise": 8_000,
        },
    )
    assert response.status_code == 422
    assert set(response.json().keys()) == {"code", "message", "detail"}
    assert client.get("/employees", headers=headers(tokens)).json() == []


def test_patching_salary_beyond_int32_is_rejected_not_500(client):
    tokens = register(client, "9810009902")
    employee_id = new_employee(client, tokens).json()["id"]
    response = client.patch(
        f"/employees/{employee_id}",
        headers=headers(tokens),
        json={"salary_amount_paise": 99_999_999_999},
    )
    assert response.status_code == 422
    unchanged = client.get("/employees", headers=headers(tokens)).json()[0]
    assert unchanged["salary_amount_paise"] == 1_500_000


def test_patching_an_unknown_field_is_rejected_not_silently_ignored(client):
    """Pydantic's default extra="ignore" answers 200 and changes nothing, so a
    correction the owner believes was applied never happened."""
    tokens = register(client, "9815000001")
    employee_id = new_employee(client, tokens).json()["id"]

    response = client.patch(
        f"/employees/{employee_id}",
        headers=headers(tokens),
        json={"is_active": False},
    )
    assert response.status_code == 422
    assert response.json()["code"] == "validation_error"
    assert client.get(
        f"/employees/{employee_id}", headers=headers(tokens)
    ).json()["is_active"] is True


def test_patching_an_unknown_business_field_is_rejected(client):
    tokens = register(client, "9815000002")
    response = client.patch(
        "/business", headers=headers(tokens), json={"normal_hours": 9}
    )
    assert response.status_code == 422
    assert response.json()["code"] == "validation_error"


def test_a_typod_joining_date_can_be_corrected(client):
    """Otherwise every future payroll docks the days outside the employment
    window, forever, with no in-app way back."""
    tokens = register(client, "9815000003")
    employee_id = new_employee(client, tokens).json()["id"]

    response = client.patch(
        f"/employees/{employee_id}",
        headers=headers(tokens),
        json={"joining_date": "2026-03-16"},
    )
    assert response.status_code == 200
    assert response.json()["joining_date"] == "2026-03-16"
    # And it actually reaches payroll: a mid-March joiner is not paid in full.
    period = client.get("/payroll/2026/3", headers=headers(tokens)).json()
    assert period["items"][0]["net_paise"] < 1_500_000


def test_changing_salary_type_without_the_amount_is_rejected(client):
    """monthly and daily read the same number completely differently: a flip
    that keeps the old amount is a 100x-class error reported as a success."""
    tokens = register(client, "9815000004")
    employee_id = new_employee(client, tokens).json()["id"]

    response = client.patch(
        f"/employees/{employee_id}",
        headers=headers(tokens),
        json={"salary_type": "daily"},
    )
    assert response.status_code == 422
    assert response.json()["code"] == "salary_amount_required"

    # Rejected before any write: the old pair is intact.
    detail = client.get(f"/employees/{employee_id}", headers=headers(tokens)).json()
    assert detail["salary_type"] == "monthly"
    assert detail["salary_amount_paise"] == 1_500_000


def test_changing_salary_type_with_an_amount_is_allowed(client):
    tokens = register(client, "9815000005")
    employee_id = new_employee(client, tokens).json()["id"]
    response = client.patch(
        f"/employees/{employee_id}",
        headers=headers(tokens),
        json={"salary_type": "daily", "salary_amount_paise": 50_000},
    )
    assert response.status_code == 200
    assert response.json()["salary_type"] == "daily"


def test_a_misclicked_deactivation_can_be_undone(client, db):
    """There is no delete and no second login, so without this the mistake is
    permanent."""
    from app.db.models import UserAccount

    tokens = register(client, "9815000006")
    employee_id = new_employee(client, tokens).json()["id"]
    client.post(
        f"/employees/{employee_id}/account",
        headers=headers(tokens),
        json={"phone": "9815000007", "password": "staffpass"},
    )
    client.post(f"/employees/{employee_id}/deactivate", headers=headers(tokens))

    response = client.post(
        f"/employees/{employee_id}/reactivate", headers=headers(tokens)
    )
    assert response.status_code == 200
    assert response.json()["is_active"] is True

    employee = db.query(UserAccount).filter_by(phone="9815000007").one()
    assert employee.is_active is True
    assert client.post(
        "/auth/login", json={"phone": "9815000007", "password": "staffpass"}
    ).status_code == 200
    assert client.get("/employees", headers=headers(tokens)).json()[0]["id"] == employee_id


def test_reactivate_clears_the_deactivation_date(client, db):
    """A stale deactivated_at keeps the payroll engine treating the employee as
    gone mid-month."""
    from app.db.models import Employee

    tokens = register(client, "9815000008")
    employee_id = new_employee(client, tokens).json()["id"]
    client.post(f"/employees/{employee_id}/deactivate", headers=headers(tokens))
    client.post(f"/employees/{employee_id}/reactivate", headers=headers(tokens))

    db.expire_all()
    assert db.get(Employee, employee_id).deactivated_at is None


def test_one_business_cannot_reactivate_another_businesses_employee(client):
    alice = register(client, "9815000009")
    bob = register(client, "9815000010")
    employee_id = new_employee(client, alice).json()["id"]
    client.post(f"/employees/{employee_id}/deactivate", headers=headers(alice))

    assert client.post(
        f"/employees/{employee_id}/reactivate", headers=headers(bob)
    ).status_code == 404


def test_patching_a_date_or_decimal_field_is_audited_without_a_500(client, db):
    """audit_log.detail is a JSON column: a raw date or Decimal in the change
    set fails at INSERT, turning an ordinary PATCH into an unhandled 500."""
    from app.db.models import AuditLog

    tokens = register(client, "9815000011")
    employee_id = new_employee(client, tokens).json()["id"]
    response = client.patch(
        f"/employees/{employee_id}",
        headers=headers(tokens),
        json={"joining_date": "2026-02-01", "ot_multiplier": "1.50"},
    )
    assert response.status_code == 200

    entry = db.query(AuditLog).filter_by(entity="employee", action="update").one()
    assert entry.detail["joining_date"] == ["2026-01-01", "2026-02-01"]
    assert entry.detail["ot_multiplier"] == ["1.00", "1.50"]
