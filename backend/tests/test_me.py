from datetime import date


def _previous_month(today):
    return (today.year, today.month - 1) if today.month > 1 else (today.year - 1, 12)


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


def staff_login(client, tokens, employee_id, phone):
    client.post(
        f"/employees/{employee_id}/account",
        headers=headers(tokens),
        json={"phone": phone, "password": "staffpass"},
    )
    return client.post(
        "/auth/login", json={"phone": phone, "password": "staffpass"}
    ).json()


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


def test_employee_sees_their_own_profile(client):
    tokens = register(client, "9850000001")
    employee = new_employee(client, tokens)
    staff = staff_login(client, tokens, employee, "9850000002")

    response = client.get("/me", headers=headers(staff))
    assert response.status_code == 200
    assert response.json()["id"] == employee


def test_employee_sees_only_their_own_attendance(client):
    tokens = register(client, "9850000003")
    mine = new_employee(client, tokens, "Mine")
    theirs = new_employee(client, tokens, "Theirs")
    staff = staff_login(client, tokens, mine, "9850000004")

    client.put(
        "/attendance",
        headers=headers(tokens),
        json={
            "date": "2026-03-01",
            "marks": [
                {"employee_id": mine, "status": "present"},
                {"employee_id": theirs, "status": "present"},
            ],
        },
    )

    rows = client.get("/me/attendance?month=2026-03", headers=headers(staff)).json()
    assert len(rows) == 1
    assert rows[0]["employee_id"] == mine


def test_employee_sees_only_their_own_payslips(client):
    tokens = register(client, "9850000005")
    mine = new_employee(client, tokens, "Mine")
    new_employee(client, tokens, "Theirs")
    staff = staff_login(client, tokens, mine, "9850000006")
    client.post("/payroll/2026/3/finalize", headers=headers(tokens))

    payslips = client.get("/me/payslips", headers=headers(staff)).json()
    assert len(payslips) == 1
    assert payslips[0]["employee_id"] == mine


def test_employee_cannot_fetch_a_colleagues_payslip_by_id(client):
    tokens = register(client, "9850000007")
    mine = new_employee(client, tokens, "Mine")
    new_employee(client, tokens, "Theirs")
    staff = staff_login(client, tokens, mine, "9850000008")
    period = client.post("/payroll/2026/3/finalize", headers=headers(tokens)).json()

    colleague_item = next(
        line["item_id"] for line in period["items"] if line["employee_id"] != mine
    )
    response = client.get(f"/me/payslips/{colleague_item}", headers=headers(staff))
    assert response.status_code == 404


def test_owner_cannot_use_the_employee_views(client):
    tokens = register(client, "9850000009")
    response = client.get("/me", headers=headers(tokens))
    assert response.status_code == 403
    assert response.json()["code"] == "not_an_employee"


def test_employee_cannot_read_the_owner_payroll_view(client):
    tokens = register(client, "9850000010")
    employee = new_employee(client, tokens)
    staff = staff_login(client, tokens, employee, "9850000011")
    assert client.get("/payroll/2026/3", headers=headers(staff)).status_code == 403


def test_employee_of_one_business_cannot_see_another_businesss_me(client):
    tokens_a = register(client, "9850000012")
    employee_a = new_employee(client, tokens_a, "A")
    staff_a = staff_login(client, tokens_a, employee_a, "9850000013")

    tokens_b = register(client, "9850000014")
    employee_b = new_employee(client, tokens_b, "B")
    staff_b = staff_login(client, tokens_b, employee_b, "9850000015")

    response = client.get("/me", headers=headers(staff_a))
    assert response.json()["id"] == employee_a
    response = client.get("/me", headers=headers(staff_b))
    assert response.json()["id"] == employee_b


def test_employee_with_malformed_month_gets_a_400_not_a_500(client):
    tokens = register(client, "9850000016")
    employee = new_employee(client, tokens)
    staff = staff_login(client, tokens, employee, "9850000017")
    response = client.get("/me/attendance?month=not-a-month", headers=headers(staff))
    assert response.status_code == 400


def test_employee_with_no_attendance_gets_an_empty_list(client):
    tokens = register(client, "9850000018")
    employee = new_employee(client, tokens)
    staff = staff_login(client, tokens, employee, "9850000019")
    response = client.get("/me/attendance?month=2026-05", headers=headers(staff))
    assert response.status_code == 200
    assert response.json() == []


def test_employee_with_no_finalized_payroll_gets_an_empty_payslip_list(client):
    tokens = register(client, "9850000020")
    employee = new_employee(client, tokens)
    staff = staff_login(client, tokens, employee, "9850000021")
    response = client.get("/me/payslips", headers=headers(staff))
    assert response.status_code == 200
    assert response.json() == []


def test_payslips_are_labelled_with_their_period(client):
    """An employee's payslip list is useless without a month label: the list is
    ordered newest-first but every entry would otherwise be indistinguishable."""
    tokens = register(client, "9870000050")
    employee = new_employee(client, tokens, "A")
    year, month = _previous_month(date.today())
    client.post(f"/payroll/{year}/{month}/finalize", headers=headers(tokens))

    staff = staff_login(client, tokens, employee, "9870000051")
    payslips = client.get("/me/payslips", headers=headers(staff)).json()

    assert len(payslips) == 1
    assert payslips[0]["period_year"] == year
    assert payslips[0]["period_month"] == month


def test_deactivated_employee_account_is_locked_out(client):
    tokens = register(client, "9850000022")
    employee = new_employee(client, tokens)
    staff = staff_login(client, tokens, employee, "9850000023")

    client.post(f"/employees/{employee}/deactivate", headers=headers(tokens))

    response = client.get("/me", headers=headers(staff))
    assert response.status_code == 401
