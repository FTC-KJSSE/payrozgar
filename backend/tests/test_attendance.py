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
    ).json()["id"]


def test_bulk_upsert_marks_a_whole_day_in_one_request(client):
    tokens = register(client, "9820000001")
    a = new_employee(client, tokens, "A")
    b = new_employee(client, tokens, "B")

    response = client.put(
        "/attendance",
        headers=headers(tokens),
        json={
            "date": "2026-03-01",
            "marks": [
                {"employee_id": a, "status": "present", "ot_hours": "2"},
                {"employee_id": b, "status": "absent"},
            ],
        },
    )
    assert response.status_code == 200
    assert len(response.json()) == 2


def test_marking_the_same_day_twice_updates_instead_of_duplicating(client):
    tokens = register(client, "9820000002")
    employee = new_employee(client, tokens)

    for status_value in ("present", "half_day"):
        client.put(
            "/attendance",
            headers=headers(tokens),
            json={
                "date": "2026-03-01",
                "marks": [{"employee_id": employee, "status": status_value}],
            },
        )

    rows = client.get("/attendance?date=2026-03-01", headers=headers(tokens)).json()
    assert len(rows) == 1
    assert rows[0]["status"] == "half_day"


def test_month_query_returns_only_that_month(client):
    tokens = register(client, "9820000003")
    employee = new_employee(client, tokens)
    for day in ("2026-03-01", "2026-03-31", "2026-04-01"):
        client.put(
            "/attendance",
            headers=headers(tokens),
            json={"date": day, "marks": [{"employee_id": employee, "status": "present"}]},
        )

    rows = client.get("/attendance?month=2026-03", headers=headers(tokens)).json()
    assert len(rows) == 2


def test_cannot_mark_attendance_for_another_businesses_employee(client):
    alice = register(client, "9820000004")
    bob = register(client, "9820000005")
    employee = new_employee(client, alice)

    response = client.put(
        "/attendance",
        headers=headers(bob),
        json={"date": "2026-03-01", "marks": [{"employee_id": employee, "status": "present"}]},
    )
    assert response.status_code == 404


def test_overtime_hours_are_stored_on_the_attendance_row(client):
    tokens = register(client, "9820000006")
    employee = new_employee(client, tokens)
    client.put(
        "/attendance",
        headers=headers(tokens),
        json={
            "date": "2026-03-05",
            "marks": [{"employee_id": employee, "status": "present", "ot_hours": "3.5"}],
        },
    )
    rows = client.get("/attendance?date=2026-03-05", headers=headers(tokens)).json()
    assert float(rows[0]["ot_hours"]) == 3.5


def test_negative_overtime_is_rejected(client):
    tokens = register(client, "9820000007")
    employee = new_employee(client, tokens)
    response = client.put(
        "/attendance",
        headers=headers(tokens),
        json={
            "date": "2026-03-05",
            "marks": [{"employee_id": employee, "status": "present", "ot_hours": "-1"}],
        },
    )
    assert response.status_code == 422


def test_a_query_needs_either_month_or_date(client):
    tokens = register(client, "9820000008")
    response = client.get("/attendance", headers=headers(tokens))
    assert response.status_code == 400
    assert response.json()["code"] == "missing_filter"


def test_duplicate_employee_id_in_one_payload_is_rejected_not_500(client):
    tokens = register(client, "9820000011")
    employee = new_employee(client, tokens)

    response = client.put(
        "/attendance",
        headers=headers(tokens),
        json={
            "date": "2026-03-01",
            "marks": [
                {"employee_id": employee, "status": "present"},
                {"employee_id": employee, "status": "absent"},
            ],
        },
    )
    assert response.status_code == 422
    body = response.json()
    assert set(body.keys()) == {"code", "message", "detail"}

    # A rejected write must leave nothing behind.
    rows = client.get("/attendance?date=2026-03-01", headers=headers(tokens)).json()
    assert rows == []


def test_a_business_cannot_read_another_businesses_attendance(client):
    """Regression test for cross-tenant isolation on the read path.

    Alice marks attendance for her own employee. Bob's token is minted
    completely independently (his own register-business call, his own
    business_id) and is never derived from Alice's data. If list_attendance
    ever filtered by anything other than the authenticated caller's own
    business_id (e.g. a leaked/broadened query), this test would catch Bob
    seeing Alice's row.
    """
    alice = register(client, "9820000009")
    bob = register(client, "9820000010")
    employee = new_employee(client, alice)

    client.put(
        "/attendance",
        headers=headers(alice),
        json={"date": "2026-03-01", "marks": [{"employee_id": employee, "status": "present"}]},
    )

    # Bob queries broadly by month; he must see nothing of Alice's business,
    # even though the row genuinely exists in that month.
    rows = client.get("/attendance?month=2026-03", headers=headers(bob)).json()
    assert rows == []

    rows_by_date = client.get("/attendance?date=2026-03-01", headers=headers(bob)).json()
    assert rows_by_date == []

    # Bob cannot even scope the query to Alice's employee id to peek at it.
    rows_by_employee = client.get(
        f"/attendance?month=2026-03&employee_id={employee}", headers=headers(bob)
    ).json()
    assert rows_by_employee == []
