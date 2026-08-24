from datetime import date

from tests.test_me import headers, new_employee, register, staff_login


def test_dashboard_reports_the_current_period(client):
    tokens = register(client, "9860000001")
    new_employee(client, tokens, "A")
    new_employee(client, tokens, "B")

    body = client.get("/dashboard", headers=headers(tokens)).json()
    today = date.today()
    assert body["period_year"] == today.year
    assert body["period_month"] == today.month
    assert body["active_employees"] == 2
    assert body["payroll_status"] == "draft"
    assert body["last_finalized"] is None


def _previous_month(today):
    return (today.year, today.month - 1) if today.month > 1 else (today.year - 1, 12)


def test_dashboard_reports_the_latest_finalized_period(client):
    """Payment tracking hangs off the last finalized period, not the current one:
    a period cannot be finalized until it has ended, so the current month is
    always a draft with nothing to chase. Goes through the real endpoints."""
    tokens = register(client, "9860000002")
    new_employee(client, tokens, "A")
    year, month = _previous_month(date.today())

    assert client.post(
        f"/payroll/{year}/{month}/finalize", headers=headers(tokens)
    ).status_code == 200

    body = client.get("/dashboard", headers=headers(tokens)).json()
    last = body["last_finalized"]
    assert (last["period_year"], last["period_month"]) == (year, month)
    assert last["unpaid_count"] == 1
    assert last["unpaid_total_paise"] == last["total_payable_paise"]
    # The current month is still its own running draft.
    assert body["payroll_status"] == "draft"


def test_paying_an_item_clears_it_from_the_dashboards_unpaid_figures(client):
    tokens = register(client, "9860000012")
    new_employee(client, tokens, "A")
    year, month = _previous_month(date.today())
    run = client.post(f"/payroll/{year}/{month}/finalize", headers=headers(tokens)).json()
    item_id = run["items"][0]["item_id"]

    assert client.post(
        f"/payroll/items/{item_id}/pay",
        headers=headers(tokens),
        json={"paid_on": date.today().isoformat(), "method": "cash"},
    ).status_code == 200

    last = client.get("/dashboard", headers=headers(tokens)).json()["last_finalized"]
    assert last["unpaid_count"] == 0
    assert last["unpaid_total_paise"] == 0
    assert last["total_payable_paise"] > 0


def test_dashboard_has_no_finalized_period_before_anything_is_finalized(client):
    tokens = register(client, "9860000013")
    new_employee(client, tokens, "A")
    assert client.get("/dashboard", headers=headers(tokens)).json()["last_finalized"] is None


def test_dashboard_never_reports_another_businesses_finalized_period(client):
    """Bob's token is minted through his own registration, never derived from
    Alice's objects. Only Alice finalizes anything."""
    alice = register(client, "9860000014")
    bob = register(client, "9860000015")
    new_employee(client, alice, "A")
    new_employee(client, bob, "B")
    year, month = _previous_month(date.today())
    client.post(f"/payroll/{year}/{month}/finalize", headers=headers(alice))

    assert client.get("/dashboard", headers=headers(bob)).json()["last_finalized"] is None


def test_dashboard_counts_attendance_marked_today(client):
    tokens = register(client, "9860000003")
    employee = new_employee(client, tokens)
    client.put(
        "/attendance",
        headers=headers(tokens),
        json={
            "date": date.today().isoformat(),
            "marks": [{"employee_id": employee, "status": "present", "ot_hours": "2"}],
        },
    )
    body = client.get("/dashboard", headers=headers(tokens)).json()
    assert body["marked_today"] == 1
    assert float(body["month_ot_hours"]) >= 2


def test_business_settings_can_be_updated(client):
    tokens = register(client, "9860000004")
    response = client.patch(
        "/business",
        headers=headers(tokens),
        json={"normal_hours_per_day": 9, "recovery_email": "owner@example.com"},
    )
    assert response.status_code == 200
    assert response.json()["normal_hours_per_day"] == 9


def test_employee_cannot_read_the_dashboard(client):
    tokens = register(client, "9860000005")
    employee = new_employee(client, tokens)
    client.post(
        f"/employees/{employee}/account",
        headers=headers(tokens),
        json={"phone": "9860000006", "password": "staffpass"},
    )
    staff = client.post(
        "/auth/login", json={"phone": "9860000006", "password": "staffpass"}
    ).json()
    assert client.get("/dashboard", headers=headers(staff)).status_code == 403


def test_dashboard_with_no_employees_does_not_500(client):
    tokens = register(client, "9860000007")
    response = client.get("/dashboard", headers=headers(tokens))
    assert response.status_code == 200
    assert response.json()["active_employees"] == 0
    assert response.json()["total_payable_paise"] == 0


def test_dashboard_only_counts_this_businesss_employees(client):
    tokens_a = register(client, "9860000010")
    new_employee(client, tokens_a, "A1")

    tokens_b = register(client, "9860000011")
    new_employee(client, tokens_b, "B1")
    new_employee(client, tokens_b, "B2")

    body_a = client.get("/dashboard", headers=headers(tokens_a)).json()
    body_b = client.get("/dashboard", headers=headers(tokens_b)).json()
    assert body_a["active_employees"] == 1
    assert body_b["active_employees"] == 2


def test_employee_cannot_update_business_settings(client):
    tokens = register(client, "9860000008")
    employee = new_employee(client, tokens)
    staff = staff_login(client, tokens, employee, "9860000009")
    response = client.patch(
        "/business", headers=headers(staff), json={"normal_hours_per_day": 10}
    )
    assert response.status_code == 403
