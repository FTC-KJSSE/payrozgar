# PayRozgar Backend Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the complete PayRozgar FastAPI backend — auth, employees, attendance, adjustments, and a payroll engine that finalizes immutable payslip snapshots — with a tested money path and enforced multi-tenant isolation.

**Architecture:** A synchronous FastAPI app over SQLAlchemy 2.0 and PostgreSQL. The payroll calculation is a pure function with no I/O, so the money path is tested without a database. Draft payroll is computed on demand and never stored; finalizing writes immutable snapshot rows. Every table carries `business_id`, injected by a single dependency rather than trusted from the client.

**Tech Stack:** Python 3.12, FastAPI, SQLAlchemy 2.0 (sync), Alembic, PostgreSQL 16, Pydantic v2 + pydantic-settings, PyJWT, argon2-cffi, pytest, httpx.

**Spec:** `docs/superpowers/specs/2026-08-22-payrozgar-design.md`

## Global Constraints

- **All money is integer paise.** Every column, schema field and JSON value. No floats in the money path, ever.
- **All monetary arithmetic uses `decimal.Decimal`**, quantized to whole paise with `ROUND_HALF_UP`, rounded once per component.
- **`business_id` is never read from a request body, path or query.** It comes from the JWT via `get_current_user`. A reviewer must reject any endpoint that does otherwise.
- **The app is synchronous.** `def` endpoints, sync SQLAlchemy sessions. For 1–100 employees per business, async adds test complexity and buys nothing. Do not introduce `async def` endpoints or an async driver.
- **Salary types are exactly `monthly` and `daily`.** Overtime modes are exactly `flat` and `multiplier`.
- **Monthly day rate divisor is the actual number of days in that month.**
- **Every mutation of money or payroll state writes an `audit_log` row in the same transaction.**
- **Tests run against real PostgreSQL**, not SQLite. Schema drift between the two causes bugs this plan will not catch.
- Python version floor: 3.12. PostgreSQL version floor: 16.

---

### Task 1: Project scaffold and health check

**Files:**
- Delete: `app.js`, `index.html`, `styles.css`, `sw.js`, `manifest.json`
- Create: `backend/requirements.txt`
- Create: `backend/.env.example`
- Create: `backend/app/__init__.py`
- Create: `backend/app/core/__init__.py`
- Create: `backend/app/core/config.py`
- Create: `backend/app/main.py`
- Create: `docker-compose.yml`
- Create: `backend/tests/__init__.py`
- Create: `backend/tests/test_health.py`
- Create: `.gitignore`

**Interfaces:**
- Consumes: nothing.
- Produces: `app.core.config.settings` with attributes `database_url: str`, `test_database_url: str`, `jwt_secret: str`, `access_token_minutes: int`, `refresh_token_days: int`. `app.main.app` as the FastAPI instance.

- [ ] **Step 1: Remove the old PWA prototype**

The vanilla-JS prototype is replaced entirely and holds no data worth migrating — it seeds demo records into `localStorage`. Git history retains it.

```bash
git rm app.js index.html styles.css sw.js manifest.json
```

- [ ] **Step 2: Write `.gitignore`**

```gitignore
__pycache__/
*.py[cod]
.venv/
venv/
.env
.pytest_cache/
.dart_tool/
build/
*.iml
.idea/
.DS_Store
```

- [ ] **Step 3: Write `backend/requirements.txt`**

```
fastapi==0.115.6
uvicorn[standard]==0.34.0
sqlalchemy==2.0.36
alembic==1.14.0
psycopg[binary]==3.2.3
pydantic==2.10.4
pydantic-settings==2.7.0
PyJWT==2.10.1
argon2-cffi==23.1.0
pytest==8.3.4
httpx==0.28.1
```

- [ ] **Step 4: Write `docker-compose.yml` at the repo root**

Two databases: one for development, one for tests. Tests get their own so a test run never destroys development data.

```yaml
services:
  db:
    image: postgres:16
    environment:
      POSTGRES_USER: payrozgar
      POSTGRES_PASSWORD: payrozgar
      POSTGRES_DB: payrozgar
    ports:
      - "5432:5432"
    volumes:
      - pgdata:/var/lib/postgresql/data
  testdb:
    image: postgres:16
    environment:
      POSTGRES_USER: payrozgar
      POSTGRES_PASSWORD: payrozgar
      POSTGRES_DB: payrozgar_test
    ports:
      - "5433:5432"

volumes:
  pgdata:
```

- [ ] **Step 5: Write `backend/.env.example`**

```
DATABASE_URL=postgresql+psycopg://payrozgar:payrozgar@localhost:5432/payrozgar
TEST_DATABASE_URL=postgresql+psycopg://payrozgar:payrozgar@localhost:5433/payrozgar_test
JWT_SECRET=change-me-in-production
ACCESS_TOKEN_MINUTES=15
REFRESH_TOKEN_DAYS=30
```

- [ ] **Step 6: Write `backend/app/core/config.py`**

```python
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str
    test_database_url: str = ""
    jwt_secret: str
    access_token_minutes: int = 15
    refresh_token_days: int = 30


settings = Settings()
```

- [ ] **Step 7: Write the failing test `backend/tests/test_health.py`**

```python
from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_health_returns_ok():
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
```

- [ ] **Step 8: Run the test to verify it fails**

```bash
cd backend && python -m pytest tests/test_health.py -v
```

Expected: FAIL with `ModuleNotFoundError: No module named 'app.main'`.

- [ ] **Step 9: Write `backend/app/main.py`**

```python
from fastapi import FastAPI

app = FastAPI(title="PayRozgar API")


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}
```

Also create empty `backend/app/__init__.py`, `backend/app/core/__init__.py` and `backend/tests/__init__.py`.

- [ ] **Step 10: Run the test to verify it passes**

```bash
cd backend && cp .env.example .env && python -m pytest tests/test_health.py -v
```

Expected: PASS.

- [ ] **Step 11: Commit**

```bash
git add -A && git commit -m "feat: scaffold FastAPI backend, remove PWA prototype"
```

---

### Task 2: The payroll engine

This is the heart of the product and the only place net pay is calculated. It is a pure function: no database, no I/O, no framework imports. Build it before anything that stores data, because everything else exists to feed it.

**Files:**
- Create: `backend/app/services/__init__.py`
- Create: `backend/app/services/payroll.py`
- Test: `backend/tests/test_payroll.py`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `EmployeeInput(id: int, salary_type: str, salary_amount_paise: int, ot_mode: str, ot_rate_paise: int, ot_multiplier: Decimal, joining_date: date, deactivated_at: date | None)`
  - `AttendanceInput(date: date, status: str, leave_is_paid: bool, ot_hours: Decimal)`
  - `AdjustmentInput(kind: str, amount_paise: int)`
  - `PayrollSnapshot` — frozen dataclass with fields `base_paise, present_days, absent_days, half_days, paid_leave_days, unpaid_leave_days, day_rate_paise, ot_hours, ot_rate_paise, ot_amount_paise, additions_paise, advances_paise, deductions_paise, net_paise`
  - `compute_payroll(employee: EmployeeInput, attendance: list[AttendanceInput], adjustments: list[AdjustmentInput], year: int, month: int, normal_hours_per_day: int = 8) -> PayrollSnapshot`

- [ ] **Step 1: Write the failing tests `backend/tests/test_payroll.py`**

These cases encode the rules from spec section 4. The first is the worked example from the SRS and must produce exactly ₹13,640.

```python
from datetime import date
from decimal import Decimal

import pytest

from app.services.payroll import (
    AdjustmentInput,
    AttendanceInput,
    EmployeeInput,
    compute_payroll,
)


def monthly_employee(**overrides) -> EmployeeInput:
    defaults = dict(
        id=1,
        salary_type="monthly",
        salary_amount_paise=1_500_000,   # Rs 15,000
        ot_mode="flat",
        ot_rate_paise=8_000,             # Rs 80/hour
        ot_multiplier=Decimal("1.5"),
        joining_date=date(2020, 1, 1),
        deactivated_at=None,
    )
    defaults.update(overrides)
    return EmployeeInput(**defaults)


def days(year, month, count, status="present", ot_hours="0", leave_is_paid=False):
    return [
        AttendanceInput(
            date=date(year, month, d),
            status=status,
            leave_is_paid=leave_is_paid,
            ot_hours=Decimal(ot_hours),
        )
        for d in range(1, count + 1)
    ]


def test_srs_worked_example():
    """25 present days, 8 OT hours at Rs 80, Rs 2000 advance -> Rs 13,640 net."""
    attendance = days(2026, 3, 25)
    attendance[0] = AttendanceInput(
        date=date(2026, 3, 1),
        status="present",
        leave_is_paid=False,
        ot_hours=Decimal("8"),
    )
    result = compute_payroll(
        monthly_employee(),
        attendance,
        [AdjustmentInput(kind="advance", amount_paise=200_000)],
        2026,
        3,
    )
    assert result.base_paise == 1_500_000     # unmarked days are paid
    assert result.ot_amount_paise == 64_000   # Rs 640
    assert result.advances_paise == 200_000
    assert result.net_paise == 1_364_000      # Rs 13,640


def test_monthly_unmarked_days_are_paid():
    """Deduction model: marking nothing at all still pays full salary."""
    result = compute_payroll(monthly_employee(), [], [], 2026, 3)
    assert result.net_paise == 1_500_000


def test_monthly_absence_deducted_at_actual_days_in_month():
    """March has 31 days: Rs 15,000 / 31 = Rs 483.87/day, one absence."""
    attendance = days(2026, 3, 1, status="absent")
    result = compute_payroll(monthly_employee(), attendance, [], 2026, 3)
    assert result.day_rate_paise == 48_387        # rounded half-up from 48387.09
    assert result.absent_days == 1
    assert result.net_paise == 1_500_000 - 48_387


def test_february_day_rate_differs_from_march():
    """The divisor is the actual month length, so February costs more per day."""
    attendance = days(2026, 2, 1, status="absent")
    result = compute_payroll(monthly_employee(), attendance, [], 2026, 2)
    assert result.day_rate_paise == 53_571        # 1,500,000 / 28
    assert result.net_paise == 1_500_000 - 53_571


def test_half_day_deducts_half():
    attendance = days(2026, 3, 1, status="half_day")
    result = compute_payroll(monthly_employee(), attendance, [], 2026, 3)
    assert result.half_days == 1
    assert result.net_paise == 1_500_000 - 24_194   # half of 48,387.09, rounded


def test_paid_leave_is_not_deducted_but_unpaid_leave_is():
    paid = compute_payroll(
        monthly_employee(),
        days(2026, 3, 2, status="leave", leave_is_paid=True),
        [],
        2026,
        3,
    )
    assert paid.paid_leave_days == 2
    assert paid.net_paise == 1_500_000

    unpaid = compute_payroll(
        monthly_employee(),
        days(2026, 3, 2, status="leave", leave_is_paid=False),
        [],
        2026,
        3,
    )
    assert unpaid.unpaid_leave_days == 2
    assert unpaid.net_paise == 1_500_000 - (48_387 * 2)


def test_monthly_mid_month_joiner_is_prorated():
    """Joined 16 March: 15 days outside the employment window are unpaid."""
    employee = monthly_employee(joining_date=date(2026, 3, 16))
    result = compute_payroll(employee, [], [], 2026, 3)
    assert result.net_paise == 1_500_000 - (48_387 * 15)


def test_monthly_mid_month_deactivation_is_prorated():
    """Left after 10 March: 21 days outside the window are unpaid."""
    employee = monthly_employee(deactivated_at=date(2026, 3, 10))
    result = compute_payroll(employee, [], [], 2026, 3)
    assert result.net_paise == 1_500_000 - (48_387 * 21)


def test_daily_wage_uses_accrual_model():
    """Daily staff are paid only for days actually worked."""
    employee = monthly_employee(salary_type="daily", salary_amount_paise=60_000)
    attendance = days(2026, 3, 20)
    result = compute_payroll(employee, attendance, [], 2026, 3)
    assert result.day_rate_paise == 60_000
    assert result.present_days == 20
    assert result.net_paise == 60_000 * 20


def test_daily_wage_half_day_pays_half():
    employee = monthly_employee(salary_type="daily", salary_amount_paise=60_000)
    attendance = days(2026, 3, 1, status="half_day")
    result = compute_payroll(employee, attendance, [], 2026, 3)
    assert result.net_paise == 30_000


def test_overtime_multiplier_mode():
    """day_rate 48,387.09 / 8 hours = 6,048.39/hr, x1.5 = 9,072.58 -> 9,073."""
    employee = monthly_employee(ot_mode="multiplier", ot_multiplier=Decimal("1.5"))
    attendance = [
        AttendanceInput(
            date=date(2026, 3, 1),
            status="present",
            leave_is_paid=False,
            ot_hours=Decimal("10"),
        )
    ]
    result = compute_payroll(employee, attendance, [], 2026, 3)
    assert result.ot_rate_paise == 9_073
    assert result.ot_amount_paise == 90_730


def test_additions_and_deductions_apply():
    result = compute_payroll(
        monthly_employee(),
        [],
        [
            AdjustmentInput(kind="addition", amount_paise=50_000),
            AdjustmentInput(kind="deduction", amount_paise=20_000),
            AdjustmentInput(kind="advance", amount_paise=100_000),
        ],
        2026,
        3,
    )
    assert result.additions_paise == 50_000
    assert result.deductions_paise == 20_000
    assert result.advances_paise == 100_000
    assert result.net_paise == 1_500_000 + 50_000 - 100_000 - 20_000


def test_net_may_be_negative_when_advance_exceeds_earnings():
    """Spec section 4: negative net is shown, never silently clamped."""
    employee = monthly_employee(salary_type="daily", salary_amount_paise=60_000)
    result = compute_payroll(
        employee,
        days(2026, 3, 1),
        [AdjustmentInput(kind="advance", amount_paise=500_000)],
        2026,
        3,
    )
    assert result.net_paise == 60_000 - 500_000


def test_base_never_goes_below_zero():
    """Absences cannot manufacture a negative base; only advances can go negative."""
    attendance = days(2026, 3, 31, status="absent")
    employee = monthly_employee(joining_date=date(2026, 3, 20))
    result = compute_payroll(employee, attendance, [], 2026, 3)
    assert result.base_paise == 0


def test_line_items_sum_exactly_to_net():
    """No rupee may be lost to rounding between the payslip lines and the total."""
    attendance = days(2026, 3, 3, status="absent") + [
        AttendanceInput(
            date=date(2026, 3, 10),
            status="present",
            leave_is_paid=False,
            ot_hours=Decimal("7"),
        )
    ]
    result = compute_payroll(
        monthly_employee(),
        attendance,
        [
            AdjustmentInput(kind="addition", amount_paise=12_345),
            AdjustmentInput(kind="advance", amount_paise=67_890),
            AdjustmentInput(kind="deduction", amount_paise=1_111),
        ],
        2026,
        3,
    )
    assert result.net_paise == (
        result.base_paise
        + result.ot_amount_paise
        + result.additions_paise
        - result.advances_paise
        - result.deductions_paise
    )


def test_attendance_outside_the_period_is_ignored():
    attendance = [
        AttendanceInput(
            date=date(2026, 4, 5),
            status="absent",
            leave_is_paid=False,
            ot_hours=Decimal("0"),
        )
    ]
    result = compute_payroll(monthly_employee(), attendance, [], 2026, 3)
    assert result.absent_days == 0
    assert result.net_paise == 1_500_000


def test_unknown_salary_type_is_rejected():
    with pytest.raises(ValueError):
        compute_payroll(monthly_employee(salary_type="hourly"), [], [], 2026, 3)
```

- [ ] **Step 2: Run the tests to verify they fail**

```bash
cd backend && python -m pytest tests/test_payroll.py -v
```

Expected: FAIL with `ModuleNotFoundError: No module named 'app.services.payroll'`.

- [ ] **Step 3: Write `backend/app/services/payroll.py`**

```python
"""Pure payroll calculation. No database, no I/O, no framework imports.

Monthly staff use a deduction model: start from full salary and subtract only
what is explicitly marked, because shop owners do not mark weekly offs as
present. Daily staff use an accrual model: pay only for days actually worked.
"""

from calendar import monthrange
from dataclasses import dataclass
from datetime import date
from decimal import ROUND_HALF_UP, Decimal

HALF = Decimal("0.5")


@dataclass(frozen=True)
class EmployeeInput:
    id: int
    salary_type: str            # "monthly" | "daily"
    salary_amount_paise: int
    ot_mode: str                # "flat" | "multiplier"
    ot_rate_paise: int
    ot_multiplier: Decimal
    joining_date: date
    deactivated_at: date | None


@dataclass(frozen=True)
class AttendanceInput:
    date: date
    status: str                 # "present" | "absent" | "half_day" | "leave"
    leave_is_paid: bool
    ot_hours: Decimal


@dataclass(frozen=True)
class AdjustmentInput:
    kind: str                   # "advance" | "deduction" | "addition"
    amount_paise: int


@dataclass(frozen=True)
class PayrollSnapshot:
    base_paise: int
    present_days: int
    absent_days: int
    half_days: int
    paid_leave_days: int
    unpaid_leave_days: int
    day_rate_paise: int
    ot_hours: Decimal
    ot_rate_paise: int
    ot_amount_paise: int
    additions_paise: int
    advances_paise: int
    deductions_paise: int
    net_paise: int


def _to_paise(value: Decimal) -> int:
    """Quantize to whole paise. Called once per component, never on a running
    total, so the payslip's line items sum exactly to the net."""
    return int(value.quantize(Decimal("1"), rounding=ROUND_HALF_UP))


def _employed_days(employee: EmployeeInput, first: date, last: date) -> int:
    start = max(first, employee.joining_date)
    end = min(last, employee.deactivated_at or last)
    if end < start:
        return 0
    return (end - start).days + 1


def compute_payroll(
    employee: EmployeeInput,
    attendance: list[AttendanceInput],
    adjustments: list[AdjustmentInput],
    year: int,
    month: int,
    normal_hours_per_day: int = 8,
) -> PayrollSnapshot:
    if employee.salary_type not in ("monthly", "daily"):
        raise ValueError(f"unsupported salary_type: {employee.salary_type}")
    if employee.ot_mode not in ("flat", "multiplier"):
        raise ValueError(f"unsupported ot_mode: {employee.ot_mode}")

    days_in_month = monthrange(year, month)[1]
    first = date(year, month, 1)
    last = date(year, month, days_in_month)

    rows = [a for a in attendance if first <= a.date <= last]

    present = sum(1 for a in rows if a.status == "present")
    absent = sum(1 for a in rows if a.status == "absent")
    half = sum(1 for a in rows if a.status == "half_day")
    paid_leave = sum(1 for a in rows if a.status == "leave" and a.leave_is_paid)
    unpaid_leave = sum(1 for a in rows if a.status == "leave" and not a.leave_is_paid)

    salary = Decimal(employee.salary_amount_paise)

    if employee.salary_type == "monthly":
        day_rate = salary / days_in_month
        outside = days_in_month - _employed_days(employee, first, last)
        base = (
            salary
            - day_rate * (absent + unpaid_leave)
            - day_rate * HALF * half
            - day_rate * outside
        )
        # Absences can never manufacture a negative base; only advances make
        # net pay negative, and that is handled below.
        base = max(base, Decimal(0))
    else:
        day_rate = salary
        base = day_rate * (present + paid_leave + HALF * half)

    day_rate_paise = _to_paise(day_rate)
    base_paise = _to_paise(base)

    ot_hours = sum((a.ot_hours for a in rows), Decimal(0))
    if employee.ot_mode == "flat":
        ot_rate_paise = employee.ot_rate_paise
    else:
        ot_rate_paise = _to_paise(
            day_rate / Decimal(normal_hours_per_day) * employee.ot_multiplier
        )
    ot_amount_paise = _to_paise(ot_hours * Decimal(ot_rate_paise))

    additions = sum(a.amount_paise for a in adjustments if a.kind == "addition")
    advances = sum(a.amount_paise for a in adjustments if a.kind == "advance")
    deductions = sum(a.amount_paise for a in adjustments if a.kind == "deduction")

    net_paise = base_paise + ot_amount_paise + additions - advances - deductions

    return PayrollSnapshot(
        base_paise=base_paise,
        present_days=present,
        absent_days=absent,
        half_days=half,
        paid_leave_days=paid_leave,
        unpaid_leave_days=unpaid_leave,
        day_rate_paise=day_rate_paise,
        ot_hours=ot_hours,
        ot_rate_paise=ot_rate_paise,
        ot_amount_paise=ot_amount_paise,
        additions_paise=additions,
        advances_paise=advances,
        deductions_paise=deductions,
        net_paise=net_paise,
    )
```

Create an empty `backend/app/services/__init__.py`.

- [ ] **Step 4: Run the tests to verify they pass**

```bash
cd backend && python -m pytest tests/test_payroll.py -v
```

Expected: all 17 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add backend/app/services backend/tests/test_payroll.py
git commit -m "feat: pure payroll engine with monthly deduction and daily accrual models"
```

---

### Task 3: Database models and initial migration

**Files:**
- Create: `backend/app/db/__init__.py`
- Create: `backend/app/db/base.py`
- Create: `backend/app/db/session.py`
- Create: `backend/app/db/models.py`
- Create: `backend/alembic.ini`
- Create: `backend/alembic/env.py`
- Create: `backend/alembic/versions/` (migration generated in Step 5)
- Create: `backend/tests/conftest.py`
- Test: `backend/tests/test_models.py`

**Interfaces:**
- Consumes: `app.core.config.settings`.
- Produces: `app.db.base.Base`; models `Business, UserAccount, Employee, Attendance, Adjustment, PayrollRun, PayrollItem, AuditLog`; `app.db.session.SessionLocal` and `get_db()` yielding a `Session`; pytest fixtures `db` (a `Session` on a clean schema) and `client` (a `TestClient` with `get_db` overridden).

`UserAccount` carries two columns not named in the spec's table sketch: `failed_attempts: int` and `locked_until: datetime | None`. These implement the spec's per-phone login rate limit in the database, which works across multiple workers without adding Redis or a rate-limit library.

- [ ] **Step 1: Write `backend/app/db/base.py` and `session.py`**

```python
# backend/app/db/base.py
from sqlalchemy.orm import DeclarativeBase


class Base(DeclarativeBase):
    pass
```

```python
# backend/app/db/session.py
from collections.abc import Iterator

from sqlalchemy import create_engine
from sqlalchemy.orm import Session, sessionmaker

from app.core.config import settings

engine = create_engine(settings.database_url, pool_pre_ping=True)
SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


def get_db() -> Iterator[Session]:
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
```

- [ ] **Step 2: Write `backend/app/db/models.py`**

```python
from datetime import date, datetime, time
from decimal import Decimal

from sqlalchemy import (
    Boolean,
    Date,
    DateTime,
    ForeignKey,
    Integer,
    Numeric,
    String,
    Time,
    UniqueConstraint,
    func,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db.base import Base


class Business(Base):
    __tablename__ = "business"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(120))
    category: Mapped[str] = mapped_column(String(60))
    phone: Mapped[str] = mapped_column(String(20))
    address: Mapped[str | None] = mapped_column(String(255))
    normal_hours_per_day: Mapped[int] = mapped_column(Integer, default=8)
    recovery_email: Mapped[str | None] = mapped_column(String(255))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class UserAccount(Base):
    __tablename__ = "user_account"

    id: Mapped[int] = mapped_column(primary_key=True)
    business_id: Mapped[int] = mapped_column(ForeignKey("business.id"), index=True)
    phone: Mapped[str] = mapped_column(String(20), unique=True, index=True)
    password_hash: Mapped[str] = mapped_column(String(255))
    role: Mapped[str] = mapped_column(String(10))          # owner | employee
    employee_id: Mapped[int | None] = mapped_column(ForeignKey("employee.id"))
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    failed_attempts: Mapped[int] = mapped_column(Integer, default=0)
    locked_until: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class Employee(Base):
    __tablename__ = "employee"

    id: Mapped[int] = mapped_column(primary_key=True)
    business_id: Mapped[int] = mapped_column(ForeignKey("business.id"), index=True)
    name: Mapped[str] = mapped_column(String(120))
    phone: Mapped[str | None] = mapped_column(String(20))
    designation: Mapped[str | None] = mapped_column(String(80))
    joining_date: Mapped[date] = mapped_column(Date)
    salary_type: Mapped[str] = mapped_column(String(10))    # monthly | daily
    salary_amount_paise: Mapped[int] = mapped_column(Integer)
    ot_mode: Mapped[str] = mapped_column(String(12), default="flat")
    ot_rate_paise: Mapped[int] = mapped_column(Integer, default=0)
    ot_multiplier: Mapped[Decimal] = mapped_column(Numeric(4, 2), default=Decimal("1.00"))
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    deactivated_at: Mapped[date | None] = mapped_column(Date)


class Attendance(Base):
    __tablename__ = "attendance"
    __table_args__ = (UniqueConstraint("employee_id", "date", name="uq_attendance_employee_date"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    business_id: Mapped[int] = mapped_column(ForeignKey("business.id"), index=True)
    employee_id: Mapped[int] = mapped_column(ForeignKey("employee.id"), index=True)
    date: Mapped[date] = mapped_column(Date, index=True)
    status: Mapped[str] = mapped_column(String(10))         # present|absent|half_day|leave
    leave_is_paid: Mapped[bool] = mapped_column(Boolean, default=False)
    clock_in: Mapped[time | None] = mapped_column(Time)
    clock_out: Mapped[time | None] = mapped_column(Time)
    ot_hours: Mapped[Decimal] = mapped_column(Numeric(5, 2), default=Decimal("0.00"))
    note: Mapped[str | None] = mapped_column(String(255))


class Adjustment(Base):
    __tablename__ = "adjustment"

    id: Mapped[int] = mapped_column(primary_key=True)
    business_id: Mapped[int] = mapped_column(ForeignKey("business.id"), index=True)
    employee_id: Mapped[int] = mapped_column(ForeignKey("employee.id"), index=True)
    kind: Mapped[str] = mapped_column(String(10))           # advance|deduction|addition
    amount_paise: Mapped[int] = mapped_column(Integer)
    date: Mapped[date] = mapped_column(Date, index=True)
    reason: Mapped[str | None] = mapped_column(String(255))
    created_by: Mapped[int] = mapped_column(ForeignKey("user_account.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class PayrollRun(Base):
    __tablename__ = "payroll_run"
    __table_args__ = (
        UniqueConstraint("business_id", "period_year", "period_month", name="uq_payroll_period"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    business_id: Mapped[int] = mapped_column(ForeignKey("business.id"), index=True)
    period_year: Mapped[int] = mapped_column(Integer)
    period_month: Mapped[int] = mapped_column(Integer)
    status: Mapped[str] = mapped_column(String(12), default="finalized")
    finalized_by: Mapped[int] = mapped_column(ForeignKey("user_account.id"))
    finalized_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())

    items: Mapped[list["PayrollItem"]] = relationship(
        back_populates="run", cascade="all, delete-orphan"
    )


class PayrollItem(Base):
    __tablename__ = "payroll_item"

    id: Mapped[int] = mapped_column(primary_key=True)
    run_id: Mapped[int] = mapped_column(ForeignKey("payroll_run.id", ondelete="CASCADE"), index=True)
    employee_id: Mapped[int] = mapped_column(ForeignKey("employee.id"), index=True)

    base_paise: Mapped[int] = mapped_column(Integer)
    present_days: Mapped[int] = mapped_column(Integer)
    absent_days: Mapped[int] = mapped_column(Integer)
    half_days: Mapped[int] = mapped_column(Integer)
    paid_leave_days: Mapped[int] = mapped_column(Integer)
    unpaid_leave_days: Mapped[int] = mapped_column(Integer)
    day_rate_paise: Mapped[int] = mapped_column(Integer)
    ot_hours: Mapped[Decimal] = mapped_column(Numeric(6, 2))
    ot_rate_paise: Mapped[int] = mapped_column(Integer)
    ot_amount_paise: Mapped[int] = mapped_column(Integer)
    additions_paise: Mapped[int] = mapped_column(Integer)
    advances_paise: Mapped[int] = mapped_column(Integer)
    deductions_paise: Mapped[int] = mapped_column(Integer)
    net_paise: Mapped[int] = mapped_column(Integer)

    payment_status: Mapped[str] = mapped_column(String(10), default="unpaid")
    paid_on: Mapped[date | None] = mapped_column(Date)
    method: Mapped[str | None] = mapped_column(String(30))
    reference: Mapped[str | None] = mapped_column(String(80))

    run: Mapped[PayrollRun] = relationship(back_populates="items")


class AuditLog(Base):
    __tablename__ = "audit_log"

    id: Mapped[int] = mapped_column(primary_key=True)
    business_id: Mapped[int] = mapped_column(ForeignKey("business.id"), index=True)
    actor_user_id: Mapped[int | None] = mapped_column(ForeignKey("user_account.id"))
    action: Mapped[str] = mapped_column(String(40))
    entity: Mapped[str] = mapped_column(String(40))
    entity_id: Mapped[int | None] = mapped_column(Integer)
    detail: Mapped[dict | None] = mapped_column(JSONB)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
```

- [ ] **Step 3: Write `backend/tests/conftest.py`**

Tests run against the real PostgreSQL test database from `docker-compose.yml`. The schema is dropped and recreated once per session, and each test runs in a transaction that is rolled back, so tests cannot leak state into each other.

```python
import os

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import Session, sessionmaker

from app.core.config import settings
from app.db.base import Base
from app.db.session import get_db
from app.main import app

TEST_URL = os.environ.get("TEST_DATABASE_URL") or settings.test_database_url
engine = create_engine(TEST_URL)
TestingSession = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


@pytest.fixture(scope="session", autouse=True)
def schema():
    import app.db.models  # noqa: F401  ensure models are registered

    Base.metadata.drop_all(engine)
    Base.metadata.create_all(engine)
    yield
    Base.metadata.drop_all(engine)


@pytest.fixture
def db() -> Session:
    connection = engine.connect()
    transaction = connection.begin()
    session = TestingSession(bind=connection)
    try:
        yield session
    finally:
        session.close()
        transaction.rollback()
        connection.close()


@pytest.fixture
def client(db: Session) -> TestClient:
    app.dependency_overrides[get_db] = lambda: db
    yield TestClient(app)
    app.dependency_overrides.clear()
```

- [ ] **Step 4: Write the failing test `backend/tests/test_models.py`**

```python
from datetime import date

import pytest
from sqlalchemy.exc import IntegrityError

from app.db.models import Attendance, Business, Employee, PayrollRun, UserAccount


def make_business(db) -> Business:
    business = Business(name="Sharma Kirana", category="grocery", phone="9800000000")
    db.add(business)
    db.flush()
    return business


def make_employee(db, business) -> Employee:
    employee = Employee(
        business_id=business.id,
        name="Ravi",
        joining_date=date(2026, 1, 1),
        salary_type="monthly",
        salary_amount_paise=1_500_000,
    )
    db.add(employee)
    db.flush()
    return employee


def test_attendance_is_unique_per_employee_and_date(db):
    """FR-03: the database, not application code, prevents duplicates."""
    business = make_business(db)
    employee = make_employee(db, business)
    for _ in range(2):
        db.add(
            Attendance(
                business_id=business.id,
                employee_id=employee.id,
                date=date(2026, 3, 1),
                status="present",
            )
        )
    with pytest.raises(IntegrityError):
        db.flush()


def test_payroll_run_is_unique_per_business_and_period(db):
    """A double-tapped Finalize button cannot create two runs."""
    business = make_business(db)
    owner = UserAccount(
        business_id=business.id,
        phone="9700000000",
        password_hash="x",
        role="owner",
    )
    db.add(owner)
    db.flush()
    for _ in range(2):
        db.add(
            PayrollRun(
                business_id=business.id,
                period_year=2026,
                period_month=3,
                finalized_by=owner.id,
            )
        )
    with pytest.raises(IntegrityError):
        db.flush()
```

- [ ] **Step 5: Run the test to verify it fails, then set up Alembic**

```bash
cd backend && docker compose -f ../docker-compose.yml up -d db testdb
python -m pytest tests/test_models.py -v
```

Expected: FAIL — the models module does not exist yet on first run, or the tables are absent.

Then initialise Alembic and point it at the models:

```bash
cd backend && alembic init alembic
```

In `backend/alembic/env.py`, replace the `target_metadata = None` line with:

```python
from app.core.config import settings
from app.db.base import Base
import app.db.models  # noqa: F401

target_metadata = Base.metadata
config.set_main_option("sqlalchemy.url", settings.database_url)
```

- [ ] **Step 6: Generate and apply the initial migration**

```bash
cd backend && alembic revision --autogenerate -m "initial schema" && alembic upgrade head
```

Open the generated file in `backend/alembic/versions/` and confirm it contains both unique constraints, `uq_attendance_employee_date` and `uq_payroll_period`. If either is missing, add it by hand — these two constraints are load-bearing for the acceptance criteria.

- [ ] **Step 7: Run the tests to verify they pass**

```bash
cd backend && python -m pytest tests/test_models.py -v
```

Expected: both tests PASS.

- [ ] **Step 8: Commit**

```bash
git add backend/app/db backend/alembic backend/alembic.ini backend/tests
git commit -m "feat: database models and initial migration"
```

---

### Task 4: Password hashing and JWT

**Files:**
- Create: `backend/app/core/security.py`
- Test: `backend/tests/test_security.py`

**Interfaces:**
- Consumes: `app.core.config.settings`.
- Produces:
  - `hash_password(plain: str) -> str`
  - `verify_password(plain: str, hashed: str) -> bool`
  - `create_access_token(user_id: int, business_id: int, role: str) -> str`
  - `create_refresh_token(user_id: int) -> str`
  - `decode_token(token: str) -> dict` — raises `TokenError` on invalid or expired tokens
  - `TokenError(Exception)`

- [ ] **Step 1: Write the failing test `backend/tests/test_security.py`**

```python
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
```

- [ ] **Step 2: Run the tests to verify they fail**

```bash
cd backend && python -m pytest tests/test_security.py -v
```

Expected: FAIL with `ModuleNotFoundError: No module named 'app.core.security'`.

- [ ] **Step 3: Write `backend/app/core/security.py`**

```python
from datetime import datetime, timedelta, timezone

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import VerifyMismatchError, VerificationError

from app.core.config import settings

_hasher = PasswordHasher()
ALGORITHM = "HS256"


class TokenError(Exception):
    """Raised for any token that is malformed, expired or wrongly signed."""


def hash_password(plain: str) -> str:
    return _hasher.hash(plain)


def verify_password(plain: str, hashed: str) -> bool:
    try:
        return _hasher.verify(hashed, plain)
    except (VerifyMismatchError, VerificationError):
        return False


def _encode(claims: dict, expires: timedelta) -> str:
    payload = claims | {"exp": datetime.now(timezone.utc) + expires}
    return jwt.encode(payload, settings.jwt_secret, algorithm=ALGORITHM)


def create_access_token(user_id: int, business_id: int, role: str) -> str:
    return _encode(
        {"sub": str(user_id), "business_id": business_id, "role": role, "type": "access"},
        timedelta(minutes=settings.access_token_minutes),
    )


def create_refresh_token(user_id: int) -> str:
    return _encode(
        {"sub": str(user_id), "type": "refresh"},
        timedelta(days=settings.refresh_token_days),
    )


def decode_token(token: str) -> dict:
    try:
        return jwt.decode(token, settings.jwt_secret, algorithms=[ALGORITHM])
    except jwt.PyJWTError as exc:
        raise TokenError(str(exc)) from exc
```

- [ ] **Step 4: Run the tests to verify they pass**

```bash
cd backend && python -m pytest tests/test_security.py -v
```

Expected: all 6 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add backend/app/core/security.py backend/tests/test_security.py
git commit -m "feat: argon2 password hashing and typed JWTs"
```

---

### Task 5: Error shape and auth dependencies

The tenancy choke point from the spec. Every later task depends on these three dependencies, and no later task may query by a `business_id` taken from a request.

**Files:**
- Create: `backend/app/core/errors.py`
- Create: `backend/app/core/deps.py`
- Modify: `backend/app/main.py`
- Test: `backend/tests/test_deps.py`

**Interfaces:**
- Consumes: `decode_token`, `TokenError`, `get_db`, `UserAccount`.
- Produces:
  - `AppError(code: str, message: str, status: int = 400, detail: dict | None = None)` — an `Exception` subclass
  - `app_error_handler(request, exc)` registered on `app`, rendering `{"code", "message", "detail"}`
  - `get_current_user(...) -> UserAccount` — FastAPI dependency, 401 on any failure
  - `require_owner(...) -> UserAccount` — 403 unless `role == "owner"`
  - `CurrentUser` and `OwnerUser` as `Annotated` aliases for use in endpoint signatures

- [ ] **Step 1: Write `backend/app/core/errors.py`**

```python
from fastapi import Request
from fastapi.responses import JSONResponse


class AppError(Exception):
    """Every error the API returns uses this one shape, so the Flutter client
    maps `code` to a user-facing string in a single file."""

    def __init__(self, code: str, message: str, status: int = 400, detail: dict | None = None):
        self.code = code
        self.message = message
        self.status = status
        self.detail = detail or {}
        super().__init__(message)


def app_error_handler(request: Request, exc: AppError) -> JSONResponse:
    return JSONResponse(
        status_code=exc.status,
        content={"code": exc.code, "message": exc.message, "detail": exc.detail},
    )
```

- [ ] **Step 2: Write `backend/app/core/deps.py`**

```python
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

    user = db.get(UserAccount, int(claims["sub"]))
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
```

- [ ] **Step 3: Register the handler in `backend/app/main.py`**

```python
from fastapi import FastAPI

from app.core.errors import AppError, app_error_handler

app = FastAPI(title="PayRozgar API")
app.add_exception_handler(AppError, app_error_handler)


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}
```

- [ ] **Step 4: Write the failing test `backend/tests/test_deps.py`**

```python
from fastapi import APIRouter

from app.core.deps import CurrentUser, OwnerUser
from app.core.security import create_access_token, create_refresh_token
from app.db.models import Business, UserAccount
from app.main import app

probe = APIRouter()


@probe.get("/_probe/any")
def any_user(user: CurrentUser) -> dict:
    return {"business_id": user.business_id, "role": user.role}


@probe.get("/_probe/owner")
def owner_only(user: OwnerUser) -> dict:
    return {"ok": True}


app.include_router(probe)


def seed_user(db, role: str, phone: str) -> UserAccount:
    business = Business(name="Shop", category="grocery", phone=phone)
    db.add(business)
    db.flush()
    user = UserAccount(
        business_id=business.id,
        phone=phone,
        password_hash="x",
        role=role,
        is_active=True,
    )
    db.add(user)
    db.flush()
    return user


def auth(user: UserAccount) -> dict:
    token = create_access_token(user.id, user.business_id, user.role)
    return {"Authorization": f"Bearer {token}"}


def test_request_without_a_token_is_rejected(client):
    response = client.get("/_probe/any")
    assert response.status_code == 401
    assert response.json()["code"] == "unauthorized"


def test_refresh_token_cannot_be_used_as_an_access_token(client, db):
    user = seed_user(db, "owner", "9800000001")
    token = create_refresh_token(user.id)
    response = client.get("/_probe/any", headers={"Authorization": f"Bearer {token}"})
    assert response.status_code == 401
    assert response.json()["code"] == "invalid_token"


def test_business_id_comes_from_the_token(client, db):
    user = seed_user(db, "owner", "9800000002")
    response = client.get("/_probe/any", headers=auth(user))
    assert response.status_code == 200
    assert response.json()["business_id"] == user.business_id


def test_deactivated_account_is_rejected(client, db):
    user = seed_user(db, "employee", "9800000003")
    user.is_active = False
    db.flush()
    response = client.get("/_probe/any", headers=auth(user))
    assert response.status_code == 401
    assert response.json()["code"] == "account_disabled"


def test_employee_cannot_reach_an_owner_endpoint(client, db):
    user = seed_user(db, "employee", "9800000004")
    response = client.get("/_probe/owner", headers=auth(user))
    assert response.status_code == 403
    assert response.json()["code"] == "forbidden"


def test_owner_can_reach_an_owner_endpoint(client, db):
    user = seed_user(db, "owner", "9800000005")
    assert client.get("/_probe/owner", headers=auth(user)).status_code == 200
```

- [ ] **Step 5: Run the tests to verify they pass**

```bash
cd backend && python -m pytest tests/test_deps.py -v
```

Expected: all 6 tests PASS. If the "deactivated account" test fails, the dependency is checking the token instead of the database row — fix the dependency, not the test.

- [ ] **Step 6: Commit**

```bash
git add backend/app/core backend/app/main.py backend/tests/test_deps.py
git commit -m "feat: single error shape, auth and tenancy dependencies"
```

---

### Task 6: Registration, login and refresh

**Files:**
- Create: `backend/app/schemas/__init__.py`
- Create: `backend/app/schemas/auth.py`
- Create: `backend/app/api/__init__.py`
- Create: `backend/app/api/auth.py`
- Modify: `backend/app/main.py`
- Test: `backend/tests/test_auth.py`

**Interfaces:**
- Consumes: `hash_password`, `verify_password`, `create_access_token`, `create_refresh_token`, `decode_token`, `AppError`, `DbSession`.
- Produces: `POST /auth/register-business`, `POST /auth/login`, `POST /auth/refresh`. `TokenPair` schema with fields `access_token: str`, `refresh_token: str`, `role: str`.

Login lockout: five consecutive failures locks that phone for 15 minutes, tracked in `user_account.failed_attempts` and `locked_until`. A successful login resets the counter.

- [ ] **Step 1: Write `backend/app/schemas/auth.py`**

```python
from pydantic import BaseModel, Field


class RegisterBusiness(BaseModel):
    business_name: str = Field(min_length=2, max_length=120)
    category: str = Field(max_length=60)
    owner_phone: str = Field(min_length=10, max_length=20)
    password: str = Field(min_length=6, max_length=128)
    address: str | None = Field(default=None, max_length=255)


class LoginRequest(BaseModel):
    phone: str
    password: str


class RefreshRequest(BaseModel):
    refresh_token: str


class TokenPair(BaseModel):
    access_token: str
    refresh_token: str
    role: str
```

- [ ] **Step 2: Write the failing test `backend/tests/test_auth.py`**

```python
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
```

- [ ] **Step 3: Run the tests to verify they fail**

```bash
cd backend && python -m pytest tests/test_auth.py -v
```

Expected: FAIL — all requests return 404, the routes do not exist.

- [ ] **Step 4: Write `backend/app/api/auth.py`**

```python
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, status

from app.core.deps import DbSession
from app.core.errors import AppError
from app.core.security import (
    TokenError,
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    verify_password,
)
from app.db.models import Business, UserAccount
from app.schemas.auth import LoginRequest, RefreshRequest, RegisterBusiness, TokenPair

router = APIRouter(prefix="/auth", tags=["auth"])

MAX_ATTEMPTS = 5
LOCKOUT = timedelta(minutes=15)

BAD_CREDENTIALS = AppError(
    "bad_credentials", "Phone number or password is incorrect.", status=401
)


def _tokens(user: UserAccount) -> TokenPair:
    return TokenPair(
        access_token=create_access_token(user.id, user.business_id, user.role),
        refresh_token=create_refresh_token(user.id),
        role=user.role,
    )


@router.post("/register-business", response_model=TokenPair, status_code=status.HTTP_201_CREATED)
def register_business(payload: RegisterBusiness, db: DbSession) -> TokenPair:
    existing = db.query(UserAccount).filter_by(phone=payload.owner_phone).first()
    if existing is not None:
        raise AppError(
            "phone_taken", "This phone number is already registered.", status=409
        )

    business = Business(
        name=payload.business_name,
        category=payload.category,
        phone=payload.owner_phone,
        address=payload.address,
    )
    db.add(business)
    db.flush()

    owner = UserAccount(
        business_id=business.id,
        phone=payload.owner_phone,
        password_hash=hash_password(payload.password),
        role="owner",
    )
    db.add(owner)
    db.commit()
    db.refresh(owner)
    return _tokens(owner)


@router.post("/login", response_model=TokenPair)
def login(payload: LoginRequest, db: DbSession) -> TokenPair:
    user = db.query(UserAccount).filter_by(phone=payload.phone).first()
    if user is None:
        # Same error as a wrong password: never reveal which phones exist.
        raise BAD_CREDENTIALS

    now = datetime.now(timezone.utc)
    if user.locked_until is not None and user.locked_until > now:
        raise AppError(
            "too_many_attempts",
            "Too many failed attempts. Try again in a few minutes.",
            status=429,
        )

    if not user.is_active:
        raise AppError("account_disabled", "This account is no longer active.", status=401)

    if not verify_password(payload.password, user.password_hash):
        user.failed_attempts += 1
        if user.failed_attempts >= MAX_ATTEMPTS:
            user.locked_until = now + LOCKOUT
        db.commit()
        raise BAD_CREDENTIALS

    user.failed_attempts = 0
    user.locked_until = None
    db.commit()
    return _tokens(user)


@router.post("/refresh", response_model=TokenPair)
def refresh(payload: RefreshRequest, db: DbSession) -> TokenPair:
    try:
        claims = decode_token(payload.refresh_token)
    except TokenError:
        raise AppError("invalid_token", "Please sign in again.", status=401)

    if claims.get("type") != "refresh":
        raise AppError("invalid_token", "Please sign in again.", status=401)

    user = db.get(UserAccount, int(claims["sub"]))
    # is_active is checked here rather than kept in a revocation table: a
    # deactivated employee loses access within one access-token lifetime.
    if user is None or not user.is_active:
        raise AppError("account_disabled", "This account is no longer active.", status=401)

    return _tokens(user)
```

- [ ] **Step 5: Register the router in `backend/app/main.py`**

```python
from app.api import auth

app.include_router(auth.router)
```

- [ ] **Step 6: Run the tests to verify they pass**

```bash
cd backend && python -m pytest tests/test_auth.py -v
```

Expected: all 10 tests PASS.

- [ ] **Step 7: Commit**

```bash
git add backend/app/api backend/app/schemas backend/app/main.py backend/tests/test_auth.py
git commit -m "feat: business registration, login with lockout, token refresh"
```

---

### Task 7: Employees and employee logins

**Files:**
- Create: `backend/app/schemas/employee.py`
- Create: `backend/app/api/employees.py`
- Create: `backend/app/services/audit.py`
- Modify: `backend/app/main.py`
- Test: `backend/tests/test_employees.py`

**Interfaces:**
- Consumes: `OwnerUser`, `DbSession`, `AppError`, `hash_password`, `Employee`, `UserAccount`.
- Produces:
  - `record_audit(db, business_id, actor_user_id, action, entity, entity_id, detail) -> None` in `app/services/audit.py`
  - `get_owned_employee(db, business_id, employee_id) -> Employee` in `app/api/employees.py` — raises `AppError("not_found", ..., 404)` when the employee belongs to another business. Later tasks reuse this.
  - Endpoints `GET/POST /employees`, `GET/PATCH /employees/{id}`, `POST /employees/{id}/deactivate`, `POST /employees/{id}/account`, `POST /employees/{id}/account/reset-password`
  - `EmployeeOut` schema with fields `id, name, phone, designation, joining_date, salary_type, salary_amount_paise, ot_mode, ot_rate_paise, ot_multiplier, is_active, has_login`

- [ ] **Step 1: Write `backend/app/services/audit.py`**

```python
from sqlalchemy.orm import Session

from app.db.models import AuditLog


def record_audit(
    db: Session,
    business_id: int,
    actor_user_id: int | None,
    action: str,
    entity: str,
    entity_id: int | None,
    detail: dict | None = None,
) -> None:
    """Write an audit row. Always called inside the caller's transaction so the
    audit trail cannot survive a rolled-back change, or vice versa."""
    db.add(
        AuditLog(
            business_id=business_id,
            actor_user_id=actor_user_id,
            action=action,
            entity=entity,
            entity_id=entity_id,
            detail=detail or {},
        )
    )
```

- [ ] **Step 2: Write `backend/app/schemas/employee.py`**

```python
from datetime import date
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field, model_validator


class EmployeeCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    phone: str | None = Field(default=None, max_length=20)
    designation: str | None = Field(default=None, max_length=80)
    joining_date: date
    salary_type: Literal["monthly", "daily"]
    salary_amount_paise: int = Field(ge=0)
    ot_mode: Literal["flat", "multiplier"] = "flat"
    ot_rate_paise: int = Field(default=0, ge=0)
    ot_multiplier: Decimal = Field(default=Decimal("1.00"), ge=Decimal("1.00"), le=Decimal("9.99"))

    @model_validator(mode="after")
    def check_ot_configuration(self):
        if self.ot_mode == "flat" and self.ot_rate_paise <= 0:
            raise ValueError("A flat overtime rate must be greater than zero.")
        return self


class EmployeeUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    phone: str | None = Field(default=None, max_length=20)
    designation: str | None = Field(default=None, max_length=80)
    salary_type: Literal["monthly", "daily"] | None = None
    salary_amount_paise: int | None = Field(default=None, ge=0)
    ot_mode: Literal["flat", "multiplier"] | None = None
    ot_rate_paise: int | None = Field(default=None, ge=0)
    ot_multiplier: Decimal | None = Field(default=None, ge=Decimal("1.00"), le=Decimal("9.99"))


class EmployeeOut(BaseModel):
    id: int
    name: str
    phone: str | None
    designation: str | None
    joining_date: date
    salary_type: str
    salary_amount_paise: int
    ot_mode: str
    ot_rate_paise: int
    ot_multiplier: Decimal
    is_active: bool
    has_login: bool = False

    model_config = {"from_attributes": True}


class AccountCreate(BaseModel):
    phone: str = Field(min_length=10, max_length=20)
    password: str = Field(min_length=6, max_length=128)


class PasswordReset(BaseModel):
    password: str = Field(min_length=6, max_length=128)
```

- [ ] **Step 3: Write the failing test `backend/tests/test_employees.py`**

```python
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
```

- [ ] **Step 4: Run the tests to verify they fail**

```bash
cd backend && python -m pytest tests/test_employees.py -v
```

Expected: FAIL — the `/employees` routes return 404.

- [ ] **Step 5: Write `backend/app/api/employees.py`**

```python
from fastapi import APIRouter, status
from sqlalchemy.orm import Session

from app.core.deps import DbSession, OwnerUser
from app.core.errors import AppError
from app.core.security import hash_password
from app.db.models import Employee, UserAccount
from app.schemas.employee import (
    AccountCreate,
    EmployeeCreate,
    EmployeeOut,
    EmployeeUpdate,
    PasswordReset,
)
from app.services.audit import record_audit

router = APIRouter(prefix="/employees", tags=["employees"])


def get_owned_employee(db: Session, business_id: int, employee_id: int) -> Employee:
    """Fetch an employee within the caller's business.

    A row belonging to another business is reported as 404, not 403: a
    different status would confirm that the id exists elsewhere.
    """
    employee = (
        db.query(Employee).filter_by(id=employee_id, business_id=business_id).first()
    )
    if employee is None:
        raise AppError("not_found", "Employee not found.", status=404)
    return employee


def _to_out(db: Session, employee: Employee) -> EmployeeOut:
    has_login = (
        db.query(UserAccount).filter_by(employee_id=employee.id).first() is not None
    )
    return EmployeeOut.model_validate(employee, from_attributes=True).model_copy(
        update={"has_login": has_login}
    )


@router.get("", response_model=list[EmployeeOut])
def list_employees(
    owner: OwnerUser, db: DbSession, include_inactive: bool = False
) -> list[EmployeeOut]:
    query = db.query(Employee).filter_by(business_id=owner.business_id)
    if not include_inactive:
        query = query.filter_by(is_active=True)
    return [_to_out(db, e) for e in query.order_by(Employee.name).all()]


@router.post("", response_model=EmployeeOut, status_code=status.HTTP_201_CREATED)
def create_employee(payload: EmployeeCreate, owner: OwnerUser, db: DbSession) -> EmployeeOut:
    employee = Employee(business_id=owner.business_id, **payload.model_dump())
    db.add(employee)
    db.flush()
    record_audit(
        db, owner.business_id, owner.id, "create", "employee", employee.id,
        {"name": employee.name},
    )
    db.commit()
    db.refresh(employee)
    return _to_out(db, employee)


@router.get("/{employee_id}", response_model=EmployeeOut)
def get_employee(employee_id: int, owner: OwnerUser, db: DbSession) -> EmployeeOut:
    return _to_out(db, get_owned_employee(db, owner.business_id, employee_id))


@router.patch("/{employee_id}", response_model=EmployeeOut)
def update_employee(
    employee_id: int, payload: EmployeeUpdate, owner: OwnerUser, db: DbSession
) -> EmployeeOut:
    employee = get_owned_employee(db, owner.business_id, employee_id)
    changes: dict[str, list] = {}
    for field, value in payload.model_dump(exclude_unset=True).items():
        before = getattr(employee, field)
        if before != value:
            changes[field] = [before, value]
            setattr(employee, field, value)
    if changes:
        record_audit(
            db, owner.business_id, owner.id, "update", "employee", employee.id, changes
        )
    db.commit()
    db.refresh(employee)
    return _to_out(db, employee)


@router.post("/{employee_id}/deactivate", response_model=EmployeeOut)
def deactivate_employee(employee_id: int, owner: OwnerUser, db: DbSession) -> EmployeeOut:
    from datetime import date as date_cls

    employee = get_owned_employee(db, owner.business_id, employee_id)
    employee.is_active = False
    employee.deactivated_at = date_cls.today()

    account = db.query(UserAccount).filter_by(employee_id=employee.id).first()
    if account is not None:
        account.is_active = False

    record_audit(
        db, owner.business_id, owner.id, "deactivate", "employee", employee.id, {}
    )
    db.commit()
    db.refresh(employee)
    return _to_out(db, employee)


@router.post("/{employee_id}/account", status_code=status.HTTP_201_CREATED)
def create_employee_account(
    employee_id: int, payload: AccountCreate, owner: OwnerUser, db: DbSession
) -> dict:
    employee = get_owned_employee(db, owner.business_id, employee_id)

    if db.query(UserAccount).filter_by(employee_id=employee.id).first() is not None:
        raise AppError("account_exists", "This employee already has a login.", status=409)
    if db.query(UserAccount).filter_by(phone=payload.phone).first() is not None:
        raise AppError("phone_taken", "This phone number is already registered.", status=409)

    account = UserAccount(
        business_id=owner.business_id,
        phone=payload.phone,
        password_hash=hash_password(payload.password),
        role="employee",
        employee_id=employee.id,
    )
    db.add(account)
    record_audit(
        db, owner.business_id, owner.id, "create_login", "employee", employee.id, {}
    )
    db.commit()
    return {"status": "created"}


@router.post("/{employee_id}/account/reset-password")
def reset_employee_password(
    employee_id: int, payload: PasswordReset, owner: OwnerUser, db: DbSession
) -> dict:
    employee = get_owned_employee(db, owner.business_id, employee_id)
    account = db.query(UserAccount).filter_by(employee_id=employee.id).first()
    if account is None:
        raise AppError("no_account", "This employee has no login yet.", status=404)

    account.password_hash = hash_password(payload.password)
    account.failed_attempts = 0
    account.locked_until = None
    record_audit(
        db, owner.business_id, owner.id, "reset_password", "employee", employee.id, {}
    )
    db.commit()
    return {"status": "updated"}
```

Register it in `backend/app/main.py`:

```python
from app.api import auth, employees

app.include_router(auth.router)
app.include_router(employees.router)
```

- [ ] **Step 6: Run the tests to verify they pass**

```bash
cd backend && python -m pytest tests/test_employees.py -v
```

Expected: all 10 tests PASS.

- [ ] **Step 7: Commit**

```bash
git add backend/app backend/tests/test_employees.py
git commit -m "feat: employee CRUD, deactivation, and employee logins"
```

---

### Task 8: Attendance

**Files:**
- Create: `backend/app/schemas/attendance.py`
- Create: `backend/app/api/attendance.py`
- Modify: `backend/app/main.py`
- Test: `backend/tests/test_attendance.py`

**Interfaces:**
- Consumes: `OwnerUser`, `DbSession`, `get_owned_employee`, `record_audit`.
- Produces: `GET /attendance?month=YYYY-MM` and `?date=YYYY-MM-DD`, `PUT /attendance`. `AttendanceOut` with fields `id, employee_id, date, status, leave_is_paid, ot_hours, note`.

`PUT /attendance` takes a date and a list of per-employee marks and applies them as one PostgreSQL `INSERT … ON CONFLICT DO UPDATE`. This is the app's most-used write path; it must be one round trip.

- [ ] **Step 1: Write `backend/app/schemas/attendance.py`**

```python
from datetime import date as date_type
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field


class AttendanceMark(BaseModel):
    employee_id: int
    status: Literal["present", "absent", "half_day", "leave"]
    leave_is_paid: bool = False
    ot_hours: Decimal = Field(default=Decimal("0"), ge=Decimal("0"), le=Decimal("24"))
    note: str | None = Field(default=None, max_length=255)


class AttendanceBulkUpsert(BaseModel):
    date: date_type
    marks: list[AttendanceMark] = Field(min_length=1)


class AttendanceOut(BaseModel):
    id: int
    employee_id: int
    date: date_type
    status: str
    leave_is_paid: bool
    ot_hours: Decimal
    note: str | None

    model_config = {"from_attributes": True}
```

- [ ] **Step 2: Write the failing test `backend/tests/test_attendance.py`**

```python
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
```

- [ ] **Step 3: Run the tests to verify they fail**

```bash
cd backend && python -m pytest tests/test_attendance.py -v
```

Expected: FAIL — the `/attendance` routes return 404.

- [ ] **Step 4: Write `backend/app/api/attendance.py`**

```python
from calendar import monthrange
from datetime import date as date_type

from fastapi import APIRouter
from sqlalchemy.dialects.postgresql import insert

from app.api.employees import get_owned_employee
from app.core.deps import DbSession, OwnerUser
from app.core.errors import AppError
from app.db.models import Attendance
from app.schemas.attendance import AttendanceBulkUpsert, AttendanceOut

router = APIRouter(prefix="/attendance", tags=["attendance"])


def _month_bounds(month: str) -> tuple[date_type, date_type]:
    try:
        year_str, month_str = month.split("-")
        year, month_number = int(year_str), int(month_str)
        first = date_type(year, month_number, 1)
    except (ValueError, AttributeError):
        raise AppError("bad_month", "Month must look like 2026-03.", status=400)
    return first, date_type(year, month_number, monthrange(year, month_number)[1])


@router.get("", response_model=list[AttendanceOut])
def list_attendance(
    owner: OwnerUser,
    db: DbSession,
    month: str | None = None,
    date: date_type | None = None,
    employee_id: int | None = None,
) -> list[Attendance]:
    query = db.query(Attendance).filter_by(business_id=owner.business_id)

    if date is not None:
        query = query.filter(Attendance.date == date)
    elif month is not None:
        first, last = _month_bounds(month)
        query = query.filter(Attendance.date >= first, Attendance.date <= last)
    else:
        raise AppError("missing_filter", "Provide either month or date.", status=400)

    if employee_id is not None:
        query = query.filter(Attendance.employee_id == employee_id)

    return query.order_by(Attendance.date, Attendance.employee_id).all()


@router.put("", response_model=list[AttendanceOut])
def upsert_attendance(
    payload: AttendanceBulkUpsert, owner: OwnerUser, db: DbSession
) -> list[Attendance]:
    # Verify ownership of every employee before writing anything, so a single
    # foreign id cannot half-apply the day's marks.
    for mark in payload.marks:
        get_owned_employee(db, owner.business_id, mark.employee_id)

    rows = [
        {
            "business_id": owner.business_id,
            "employee_id": mark.employee_id,
            "date": payload.date,
            "status": mark.status,
            "leave_is_paid": mark.leave_is_paid,
            "ot_hours": mark.ot_hours,
            "note": mark.note,
        }
        for mark in payload.marks
    ]

    statement = insert(Attendance).values(rows)
    statement = statement.on_conflict_do_update(
        constraint="uq_attendance_employee_date",
        set_={
            "status": statement.excluded.status,
            "leave_is_paid": statement.excluded.leave_is_paid,
            "ot_hours": statement.excluded.ot_hours,
            "note": statement.excluded.note,
        },
    )
    db.execute(statement)
    db.commit()

    employee_ids = [mark.employee_id for mark in payload.marks]
    return (
        db.query(Attendance)
        .filter(
            Attendance.business_id == owner.business_id,
            Attendance.date == payload.date,
            Attendance.employee_id.in_(employee_ids),
        )
        .order_by(Attendance.employee_id)
        .all()
    )
```

Register it in `backend/app/main.py` alongside the others:

```python
from app.api import attendance, auth, employees

app.include_router(auth.router)
app.include_router(employees.router)
app.include_router(attendance.router)
```

- [ ] **Step 5: Run the tests to verify they pass**

```bash
cd backend && python -m pytest tests/test_attendance.py -v
```

Expected: all 7 tests PASS.

- [ ] **Step 6: Commit**

```bash
git add backend/app backend/tests/test_attendance.py
git commit -m "feat: bulk attendance upsert and month/date queries"
```

---

### Task 9: Advances, deductions and additions

**Files:**
- Create: `backend/app/schemas/adjustment.py`
- Create: `backend/app/api/adjustments.py`
- Modify: `backend/app/main.py`
- Test: `backend/tests/test_adjustments.py`

**Interfaces:**
- Consumes: `OwnerUser`, `DbSession`, `get_owned_employee`, `record_audit`.
- Produces: `GET /adjustments?month=YYYY-MM&employee_id=`, `POST /adjustments`, `DELETE /adjustments/{id}`. `AdjustmentOut` with fields `id, employee_id, kind, amount_paise, date, reason, created_at`.

- [ ] **Step 1: Write `backend/app/schemas/adjustment.py`**

```python
from datetime import date as date_type
from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field


class AdjustmentCreate(BaseModel):
    employee_id: int
    kind: Literal["advance", "deduction", "addition"]
    amount_paise: int = Field(gt=0)
    date: date_type
    reason: str | None = Field(default=None, max_length=255)


class AdjustmentOut(BaseModel):
    id: int
    employee_id: int
    kind: str
    amount_paise: int
    date: date_type
    reason: str | None
    created_at: datetime

    model_config = {"from_attributes": True}
```

- [ ] **Step 2: Write the failing test `backend/tests/test_adjustments.py`**

```python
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
```

- [ ] **Step 3: Run the tests to verify they fail**

```bash
cd backend && python -m pytest tests/test_adjustments.py -v
```

Expected: FAIL — the `/adjustments` routes return 404.

- [ ] **Step 4: Write `backend/app/api/adjustments.py`**

```python
from fastapi import APIRouter, status

from app.api.attendance import _month_bounds
from app.api.employees import get_owned_employee
from app.core.deps import DbSession, OwnerUser
from app.core.errors import AppError
from app.db.models import Adjustment
from app.schemas.adjustment import AdjustmentCreate, AdjustmentOut
from app.services.audit import record_audit

router = APIRouter(prefix="/adjustments", tags=["adjustments"])


@router.get("", response_model=list[AdjustmentOut])
def list_adjustments(
    owner: OwnerUser,
    db: DbSession,
    month: str | None = None,
    employee_id: int | None = None,
) -> list[Adjustment]:
    query = db.query(Adjustment).filter_by(business_id=owner.business_id)
    if month is not None:
        first, last = _month_bounds(month)
        query = query.filter(Adjustment.date >= first, Adjustment.date <= last)
    if employee_id is not None:
        query = query.filter(Adjustment.employee_id == employee_id)
    return query.order_by(Adjustment.date.desc(), Adjustment.id.desc()).all()


@router.post("", response_model=AdjustmentOut, status_code=status.HTTP_201_CREATED)
def create_adjustment(
    payload: AdjustmentCreate, owner: OwnerUser, db: DbSession
) -> Adjustment:
    get_owned_employee(db, owner.business_id, payload.employee_id)

    adjustment = Adjustment(
        business_id=owner.business_id, created_by=owner.id, **payload.model_dump()
    )
    db.add(adjustment)
    db.flush()
    record_audit(
        db, owner.business_id, owner.id, "create", "adjustment", adjustment.id,
        {"kind": adjustment.kind, "amount_paise": adjustment.amount_paise},
    )
    db.commit()
    db.refresh(adjustment)
    return adjustment


@router.delete("/{adjustment_id}")
def delete_adjustment(adjustment_id: int, owner: OwnerUser, db: DbSession) -> dict:
    adjustment = (
        db.query(Adjustment)
        .filter_by(id=adjustment_id, business_id=owner.business_id)
        .first()
    )
    if adjustment is None:
        raise AppError("not_found", "Adjustment not found.", status=404)

    record_audit(
        db, owner.business_id, owner.id, "delete", "adjustment", adjustment.id,
        {"kind": adjustment.kind, "amount_paise": adjustment.amount_paise},
    )
    db.delete(adjustment)
    db.commit()
    return {"status": "deleted"}
```

Register it in `backend/app/main.py`.

- [ ] **Step 5: Run the tests to verify they pass**

```bash
cd backend && python -m pytest tests/test_adjustments.py -v
```

Expected: all 6 tests PASS.

- [ ] **Step 6: Commit**

```bash
git add backend/app backend/tests/test_adjustments.py
git commit -m "feat: advances, deductions and additions"
```

---

### Task 10: Payroll draft, finalize, reopen and payment

The task that ties the engine to the database. Draft payroll is computed and never stored; finalizing writes immutable snapshots.

**Files:**
- Create: `backend/app/schemas/payroll.py`
- Create: `backend/app/services/payroll_service.py`
- Create: `backend/app/api/payroll.py`
- Modify: `backend/app/main.py`
- Test: `backend/tests/test_payroll_api.py`

**Interfaces:**
- Consumes: `compute_payroll` and its input dataclasses, `OwnerUser`, `DbSession`, `record_audit`.
- Produces:
  - `build_period(db, business, year, month) -> list[tuple[Employee, PayrollSnapshot]]` in `payroll_service.py` — computes the draft for every employee employed at any point in the period
  - `GET /payroll/{year}/{month}`, `POST /payroll/{year}/{month}/finalize`, `POST /payroll/{year}/{month}/reopen`, `POST /payroll/items/{item_id}/pay`
  - `PayrollPeriodOut` with fields `year, month, status ("draft"|"finalized"), fully_paid: bool, total_net_paise: int, items: list[PayrollLineOut]`
  - `PayrollLineOut` — every snapshot field plus `employee_id, employee_name, item_id (null in draft), payment_status, paid_on, method, reference`

- [ ] **Step 1: Write `backend/app/schemas/payroll.py`**

```python
from datetime import date as date_type
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field


class PayrollLineOut(BaseModel):
    item_id: int | None
    employee_id: int
    employee_name: str
    base_paise: int
    present_days: int
    absent_days: int
    half_days: int
    paid_leave_days: int
    unpaid_leave_days: int
    day_rate_paise: int
    ot_hours: Decimal
    ot_rate_paise: int
    ot_amount_paise: int
    additions_paise: int
    advances_paise: int
    deductions_paise: int
    net_paise: int
    payment_status: str = "unpaid"
    paid_on: date_type | None = None
    method: str | None = None
    reference: str | None = None


class PayrollPeriodOut(BaseModel):
    year: int
    month: int
    status: Literal["draft", "finalized"]
    fully_paid: bool
    total_net_paise: int
    items: list[PayrollLineOut]


class MarkPaid(BaseModel):
    paid_on: date_type
    method: str | None = Field(default=None, max_length=30)
    reference: str | None = Field(default=None, max_length=80)
```

- [ ] **Step 2: Write the failing test `backend/tests/test_payroll_api.py`**

```python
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
```

- [ ] **Step 3: Run the tests to verify they fail**

```bash
cd backend && python -m pytest tests/test_payroll_api.py -v
```

Expected: FAIL — the `/payroll` routes return 404.

- [ ] **Step 4: Write `backend/app/services/payroll_service.py`**

```python
from calendar import monthrange
from datetime import date

from sqlalchemy.orm import Session

from app.db.models import Adjustment, Attendance, Business, Employee
from app.services.payroll import (
    AdjustmentInput,
    AttendanceInput,
    EmployeeInput,
    PayrollSnapshot,
    compute_payroll,
)


def _to_engine_employee(employee: Employee) -> EmployeeInput:
    return EmployeeInput(
        id=employee.id,
        salary_type=employee.salary_type,
        salary_amount_paise=employee.salary_amount_paise,
        ot_mode=employee.ot_mode,
        ot_rate_paise=employee.ot_rate_paise,
        ot_multiplier=employee.ot_multiplier,
        joining_date=employee.joining_date,
        deactivated_at=employee.deactivated_at,
    )


def employees_in_period(
    db: Session, business_id: int, year: int, month: int
) -> list[Employee]:
    """Everyone employed at any point during the period.

    An employee who left mid-month is still owed a part-month wage, so
    filtering on is_active alone would silently drop their final payslip.
    """
    last = date(year, month, monthrange(year, month)[1])
    first = date(year, month, 1)
    return (
        db.query(Employee)
        .filter(
            Employee.business_id == business_id,
            Employee.joining_date <= last,
            (Employee.deactivated_at.is_(None)) | (Employee.deactivated_at >= first),
        )
        .order_by(Employee.name)
        .all()
    )


def build_period(
    db: Session, business: Business, year: int, month: int
) -> list[tuple[Employee, PayrollSnapshot]]:
    """Compute the draft payroll for every employee in the period."""
    first = date(year, month, 1)
    last = date(year, month, monthrange(year, month)[1])
    staff = employees_in_period(db, business.id, year, month)
    if not staff:
        return []

    ids = [e.id for e in staff]

    attendance_rows = (
        db.query(Attendance)
        .filter(
            Attendance.employee_id.in_(ids),
            Attendance.date >= first,
            Attendance.date <= last,
        )
        .all()
    )
    adjustment_rows = (
        db.query(Adjustment)
        .filter(
            Adjustment.employee_id.in_(ids),
            Adjustment.date >= first,
            Adjustment.date <= last,
        )
        .all()
    )

    attendance_by_employee: dict[int, list[AttendanceInput]] = {i: [] for i in ids}
    for row in attendance_rows:
        attendance_by_employee[row.employee_id].append(
            AttendanceInput(
                date=row.date,
                status=row.status,
                leave_is_paid=row.leave_is_paid,
                ot_hours=row.ot_hours,
            )
        )

    adjustments_by_employee: dict[int, list[AdjustmentInput]] = {i: [] for i in ids}
    for row in adjustment_rows:
        adjustments_by_employee[row.employee_id].append(
            AdjustmentInput(kind=row.kind, amount_paise=row.amount_paise)
        )

    return [
        (
            employee,
            compute_payroll(
                _to_engine_employee(employee),
                attendance_by_employee[employee.id],
                adjustments_by_employee[employee.id],
                year,
                month,
                business.normal_hours_per_day,
            ),
        )
        for employee in staff
    ]
```

- [ ] **Step 5: Write `backend/app/api/payroll.py`**

```python
from dataclasses import asdict

from fastapi import APIRouter

from app.core.deps import DbSession, OwnerUser
from app.core.errors import AppError
from app.db.models import Business, Employee, PayrollItem, PayrollRun
from app.schemas.payroll import MarkPaid, PayrollLineOut, PayrollPeriodOut
from app.services.audit import record_audit
from app.services.payroll_service import build_period

router = APIRouter(tags=["payroll"])


def _check_period(year: int, month: int) -> None:
    if not 1 <= month <= 12 or not 2000 <= year <= 2100:
        raise AppError("bad_period", "That is not a valid payroll period.", status=400)


def _existing_run(db, business_id: int, year: int, month: int) -> PayrollRun | None:
    return (
        db.query(PayrollRun)
        .filter_by(business_id=business_id, period_year=year, period_month=month)
        .first()
    )


def _finalized_response(db, run: PayrollRun) -> PayrollPeriodOut:
    lines = []
    for item in run.items:
        employee = db.get(Employee, item.employee_id)
        lines.append(
            PayrollLineOut(
                item_id=item.id,
                employee_id=item.employee_id,
                employee_name=employee.name if employee else "",
                base_paise=item.base_paise,
                present_days=item.present_days,
                absent_days=item.absent_days,
                half_days=item.half_days,
                paid_leave_days=item.paid_leave_days,
                unpaid_leave_days=item.unpaid_leave_days,
                day_rate_paise=item.day_rate_paise,
                ot_hours=item.ot_hours,
                ot_rate_paise=item.ot_rate_paise,
                ot_amount_paise=item.ot_amount_paise,
                additions_paise=item.additions_paise,
                advances_paise=item.advances_paise,
                deductions_paise=item.deductions_paise,
                net_paise=item.net_paise,
                payment_status=item.payment_status,
                paid_on=item.paid_on,
                method=item.method,
                reference=item.reference,
            )
        )
    lines.sort(key=lambda line: line.employee_name)
    return PayrollPeriodOut(
        year=run.period_year,
        month=run.period_month,
        status="finalized",
        fully_paid=bool(lines) and all(l.payment_status == "paid" for l in lines),
        total_net_paise=sum(l.net_paise for l in lines),
        items=lines,
    )


def _draft_response(db, business: Business, year: int, month: int) -> PayrollPeriodOut:
    lines = [
        PayrollLineOut(
            item_id=None,
            employee_id=employee.id,
            employee_name=employee.name,
            **asdict(snapshot),
        )
        for employee, snapshot in build_period(db, business, year, month)
    ]
    return PayrollPeriodOut(
        year=year,
        month=month,
        status="draft",
        fully_paid=False,
        total_net_paise=sum(l.net_paise for l in lines),
        items=lines,
    )


@router.get("/payroll/{year}/{month}", response_model=PayrollPeriodOut)
def get_payroll(year: int, month: int, owner: OwnerUser, db: DbSession) -> PayrollPeriodOut:
    _check_period(year, month)
    run = _existing_run(db, owner.business_id, year, month)
    if run is not None:
        return _finalized_response(db, run)
    business = db.get(Business, owner.business_id)
    return _draft_response(db, business, year, month)


@router.post("/payroll/{year}/{month}/finalize", response_model=PayrollPeriodOut)
def finalize_payroll(
    year: int, month: int, owner: OwnerUser, db: DbSession
) -> PayrollPeriodOut:
    _check_period(year, month)
    if _existing_run(db, owner.business_id, year, month) is not None:
        raise AppError(
            "already_finalized", "This period is already finalized.", status=409
        )

    business = db.get(Business, owner.business_id)
    computed = build_period(db, business, year, month)
    if not computed:
        raise AppError("no_employees", "There is nobody to pay this month.", status=400)

    run = PayrollRun(
        business_id=owner.business_id,
        period_year=year,
        period_month=month,
        status="finalized",
        finalized_by=owner.id,
    )
    db.add(run)
    db.flush()

    for employee, snapshot in computed:
        db.add(PayrollItem(run_id=run.id, employee_id=employee.id, **asdict(snapshot)))

    record_audit(
        db, owner.business_id, owner.id, "finalize", "payroll_run", run.id,
        {"year": year, "month": month, "employees": len(computed)},
    )
    # One transaction: the unique constraint on (business, year, month) means a
    # double-tapped Finalize button cannot produce two runs.
    db.commit()
    db.refresh(run)
    return _finalized_response(db, run)


@router.post("/payroll/{year}/{month}/reopen", response_model=PayrollPeriodOut)
def reopen_payroll(
    year: int, month: int, owner: OwnerUser, db: DbSession
) -> PayrollPeriodOut:
    _check_period(year, month)
    run = _existing_run(db, owner.business_id, year, month)
    if run is None:
        raise AppError("not_finalized", "This period is not finalized.", status=409)

    record_audit(
        db, owner.business_id, owner.id, "reopen", "payroll_run", run.id,
        {"year": year, "month": month},
    )
    db.delete(run)          # cascades to payroll_item
    db.commit()

    business = db.get(Business, owner.business_id)
    return _draft_response(db, business, year, month)


@router.post("/payroll/items/{item_id}/pay", response_model=PayrollLineOut)
def mark_paid(
    item_id: int, payload: MarkPaid, owner: OwnerUser, db: DbSession
) -> PayrollLineOut:
    item = (
        db.query(PayrollItem)
        .join(PayrollRun, PayrollItem.run_id == PayrollRun.id)
        .filter(PayrollItem.id == item_id, PayrollRun.business_id == owner.business_id)
        .first()
    )
    if item is None:
        raise AppError("not_found", "Payroll entry not found.", status=404)

    item.payment_status = "paid"
    item.paid_on = payload.paid_on
    item.method = payload.method
    item.reference = payload.reference

    record_audit(
        db, owner.business_id, owner.id, "pay", "payroll_item", item.id,
        {"net_paise": item.net_paise, "method": payload.method},
    )
    db.commit()
    db.refresh(item)

    employee = db.get(Employee, item.employee_id)
    return PayrollLineOut(
        item_id=item.id,
        employee_id=item.employee_id,
        employee_name=employee.name if employee else "",
        base_paise=item.base_paise,
        present_days=item.present_days,
        absent_days=item.absent_days,
        half_days=item.half_days,
        paid_leave_days=item.paid_leave_days,
        unpaid_leave_days=item.unpaid_leave_days,
        day_rate_paise=item.day_rate_paise,
        ot_hours=item.ot_hours,
        ot_rate_paise=item.ot_rate_paise,
        ot_amount_paise=item.ot_amount_paise,
        additions_paise=item.additions_paise,
        advances_paise=item.advances_paise,
        deductions_paise=item.deductions_paise,
        net_paise=item.net_paise,
        payment_status=item.payment_status,
        paid_on=item.paid_on,
        method=item.method,
        reference=item.reference,
    )
```

Register it in `backend/app/main.py`.

- [ ] **Step 6: Run the tests to verify they pass**

```bash
cd backend && python -m pytest tests/test_payroll_api.py -v
```

Expected: all 14 tests PASS.

- [ ] **Step 7: Commit**

```bash
git add backend/app backend/tests/test_payroll_api.py
git commit -m "feat: payroll draft, finalize, reopen and payment marking"
```

---

### Task 11: Dashboard, business settings and employee self-service

The last endpoints, and the ones that make the Flutter app buildable.

**Files:**
- Create: `backend/app/schemas/business.py`
- Create: `backend/app/api/business.py`
- Create: `backend/app/api/me.py`
- Modify: `backend/app/main.py`
- Test: `backend/tests/test_me.py`
- Test: `backend/tests/test_dashboard.py`

**Interfaces:**
- Consumes: `CurrentUser`, `OwnerUser`, `DbSession`, `build_period`, `_month_bounds`.
- Produces: `GET/PATCH /business`, `GET /dashboard`, `GET /me`, `GET /me/attendance`, `GET /me/payslips`, `GET /me/payslips/{item_id}`.
- `DashboardOut` fields: `period_year, period_month, active_employees, total_payable_paise, unpaid_count, unpaid_total_paise, marked_today, month_ot_hours, payroll_status`.

- [ ] **Step 1: Write `backend/app/schemas/business.py`**

```python
from decimal import Decimal

from pydantic import BaseModel, Field


class BusinessOut(BaseModel):
    id: int
    name: str
    category: str
    phone: str
    address: str | None
    normal_hours_per_day: int
    recovery_email: str | None

    model_config = {"from_attributes": True}


class BusinessUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=2, max_length=120)
    category: str | None = Field(default=None, max_length=60)
    phone: str | None = Field(default=None, max_length=20)
    address: str | None = Field(default=None, max_length=255)
    normal_hours_per_day: int | None = Field(default=None, ge=1, le=24)
    recovery_email: str | None = Field(default=None, max_length=255)


class DashboardOut(BaseModel):
    period_year: int
    period_month: int
    payroll_status: str
    active_employees: int
    total_payable_paise: int
    unpaid_count: int
    unpaid_total_paise: int
    marked_today: int
    month_ot_hours: Decimal
```

- [ ] **Step 2: Write `backend/app/api/business.py`**

```python
from datetime import date
from decimal import Decimal

from fastapi import APIRouter
from sqlalchemy import func

from app.core.deps import DbSession, OwnerUser
from app.db.models import Attendance, Business, Employee, PayrollRun
from app.schemas.business import BusinessOut, BusinessUpdate, DashboardOut
from app.services.audit import record_audit
from app.services.payroll_service import build_period

router = APIRouter(tags=["business"])


@router.get("/business", response_model=BusinessOut)
def get_business(owner: OwnerUser, db: DbSession) -> Business:
    return db.get(Business, owner.business_id)


@router.patch("/business", response_model=BusinessOut)
def update_business(payload: BusinessUpdate, owner: OwnerUser, db: DbSession) -> Business:
    business = db.get(Business, owner.business_id)
    changes: dict[str, list] = {}
    for field, value in payload.model_dump(exclude_unset=True).items():
        before = getattr(business, field)
        if before != value:
            changes[field] = [before, value]
            setattr(business, field, value)
    if changes:
        record_audit(
            db, owner.business_id, owner.id, "update", "business", business.id, changes
        )
    db.commit()
    db.refresh(business)
    return business


@router.get("/dashboard", response_model=DashboardOut)
def dashboard(owner: OwnerUser, db: DbSession) -> DashboardOut:
    today = date.today()
    year, month = today.year, today.month
    business = db.get(Business, owner.business_id)

    active_employees = (
        db.query(func.count(Employee.id))
        .filter_by(business_id=owner.business_id, is_active=True)
        .scalar()
    )

    run = (
        db.query(PayrollRun)
        .filter_by(business_id=owner.business_id, period_year=year, period_month=month)
        .first()
    )

    if run is not None:
        items = run.items
        total_payable = sum(i.net_paise for i in items)
        unpaid = [i for i in items if i.payment_status != "paid"]
        payroll_status = "finalized"
    else:
        total_payable = sum(s.net_paise for _, s in build_period(db, business, year, month))
        unpaid = []
        payroll_status = "draft"

    marked_today = (
        db.query(func.count(Attendance.id))
        .filter_by(business_id=owner.business_id, date=today)
        .scalar()
    )

    month_ot = (
        db.query(func.coalesce(func.sum(Attendance.ot_hours), 0))
        .filter(
            Attendance.business_id == owner.business_id,
            Attendance.date >= date(year, month, 1),
            Attendance.date <= today,
        )
        .scalar()
    )

    return DashboardOut(
        period_year=year,
        period_month=month,
        payroll_status=payroll_status,
        active_employees=active_employees,
        total_payable_paise=total_payable,
        unpaid_count=len(unpaid),
        unpaid_total_paise=sum(i.net_paise for i in unpaid),
        marked_today=marked_today,
        month_ot_hours=Decimal(month_ot),
    )
```

- [ ] **Step 3: Write `backend/app/api/me.py`**

```python
from fastapi import APIRouter

from app.api.attendance import _month_bounds
from app.core.deps import CurrentUser, DbSession
from app.core.errors import AppError
from app.db.models import Attendance, Employee, PayrollItem, PayrollRun
from app.schemas.attendance import AttendanceOut
from app.schemas.employee import EmployeeOut
from app.schemas.payroll import PayrollLineOut

router = APIRouter(prefix="/me", tags=["me"])


def _self_employee(db, user) -> Employee:
    """The employee record behind the signed-in account.

    Owners have no employee row, so these endpoints are employee-only. The
    employee id comes from the account, never from the request.
    """
    if user.role != "employee" or user.employee_id is None:
        raise AppError("not_an_employee", "This view is for employees.", status=403)
    employee = db.get(Employee, user.employee_id)
    if employee is None:
        raise AppError("not_found", "Employee record not found.", status=404)
    return employee


@router.get("", response_model=EmployeeOut)
def me(user: CurrentUser, db: DbSession) -> EmployeeOut:
    employee = _self_employee(db, user)
    return EmployeeOut.model_validate(employee, from_attributes=True).model_copy(
        update={"has_login": True}
    )


@router.get("/attendance", response_model=list[AttendanceOut])
def my_attendance(user: CurrentUser, db: DbSession, month: str) -> list[Attendance]:
    employee = _self_employee(db, user)
    first, last = _month_bounds(month)
    return (
        db.query(Attendance)
        .filter(
            Attendance.employee_id == employee.id,
            Attendance.date >= first,
            Attendance.date <= last,
        )
        .order_by(Attendance.date)
        .all()
    )


def _to_line(item: PayrollItem, employee: Employee) -> PayrollLineOut:
    return PayrollLineOut(
        item_id=item.id,
        employee_id=item.employee_id,
        employee_name=employee.name,
        base_paise=item.base_paise,
        present_days=item.present_days,
        absent_days=item.absent_days,
        half_days=item.half_days,
        paid_leave_days=item.paid_leave_days,
        unpaid_leave_days=item.unpaid_leave_days,
        day_rate_paise=item.day_rate_paise,
        ot_hours=item.ot_hours,
        ot_rate_paise=item.ot_rate_paise,
        ot_amount_paise=item.ot_amount_paise,
        additions_paise=item.additions_paise,
        advances_paise=item.advances_paise,
        deductions_paise=item.deductions_paise,
        net_paise=item.net_paise,
        payment_status=item.payment_status,
        paid_on=item.paid_on,
        method=item.method,
        reference=item.reference,
    )


@router.get("/payslips", response_model=list[PayrollLineOut])
def my_payslips(user: CurrentUser, db: DbSession) -> list[PayrollLineOut]:
    employee = _self_employee(db, user)
    items = (
        db.query(PayrollItem)
        .join(PayrollRun, PayrollItem.run_id == PayrollRun.id)
        .filter(PayrollItem.employee_id == employee.id)
        .order_by(PayrollRun.period_year.desc(), PayrollRun.period_month.desc())
        .all()
    )
    return [_to_line(item, employee) for item in items]


@router.get("/payslips/{item_id}", response_model=PayrollLineOut)
def my_payslip(item_id: int, user: CurrentUser, db: DbSession) -> PayrollLineOut:
    employee = _self_employee(db, user)
    item = db.query(PayrollItem).filter_by(id=item_id, employee_id=employee.id).first()
    if item is None:
        raise AppError("not_found", "Payslip not found.", status=404)
    return _to_line(item, employee)
```

Register both routers in `backend/app/main.py`:

```python
from app.api import adjustments, attendance, auth, business, employees, me, payroll

for router in (
    auth.router,
    business.router,
    employees.router,
    attendance.router,
    adjustments.router,
    payroll.router,
    me.router,
):
    app.include_router(router)
```

- [ ] **Step 4: Write the failing test `backend/tests/test_me.py`**

```python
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
```

- [ ] **Step 5: Write the failing test `backend/tests/test_dashboard.py`**

```python
from datetime import date

from tests.test_me import headers, new_employee, register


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
    assert body["unpaid_count"] == 0


def test_dashboard_counts_unpaid_after_finalizing(client):
    tokens = register(client, "9860000002")
    new_employee(client, tokens, "A")
    today = date.today()
    client.post(
        f"/payroll/{today.year}/{today.month}/finalize", headers=headers(tokens)
    )

    body = client.get("/dashboard", headers=headers(tokens)).json()
    assert body["payroll_status"] == "finalized"
    assert body["unpaid_count"] == 1
    assert body["unpaid_total_paise"] == body["total_payable_paise"]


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
```

- [ ] **Step 6: Run the whole suite**

```bash
cd backend && python -m pytest -v
```

Expected: every test in every file PASSES. If `test_dashboard.py` fails on a period boundary, it is because the tests use the real current month — that is intentional, since the dashboard is defined as "the current period".

- [ ] **Step 7: Generate the migration for any model changes and commit**

```bash
cd backend && alembic revision --autogenerate -m "dashboard and settings" && alembic upgrade head
git add backend
git commit -m "feat: dashboard, business settings and employee self-service views"
```

---

## Verification

After Task 11, the backend satisfies every acceptance criterion in spec section 9. Confirm with:

```bash
cd backend && python -m pytest -v --tb=short
```

Then start the API and check the generated documentation renders every endpoint:

```bash
cd backend && uvicorn app.main:app --reload
```

Open `http://localhost:8000/docs`.

## What this plan does not cover

- The Flutter client. It is a separate plan, written once this API runs.
- Owner password reset over SMTP. The `recovery_email` column exists; the flow does not.
- Deployment. The app is provider-neutral by design; hosting is chosen at deploy time.
