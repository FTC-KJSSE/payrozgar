# PayRozgar

Payroll, attendance and overtime for small Indian shops — kiranas, cafés,
workshops, salons. One owner, a handful of staff, cash or UPI payouts, and a
question that has to be answered once a month: **how much do I pay each person?**

PayRozgar replaces the paper register and the WhatsApp-forwarded spreadsheet
with a phone-sized workflow: mark attendance in a few taps a day, record
advances as they happen, then finalise the month and hand out payslips.

## Stack

| Layer    | Choice                                                                     |
|----------|----------------------------------------------------------------------------|
| Backend  | FastAPI + SQLAlchemy 2.0 + Alembic, PostgreSQL                             |
| Auth     | JWT access/refresh pair, Argon2 password hashing                           |
| Client   | Flutter (Android + web), Riverpod, dio, go_router, flutter_secure_storage  |
| Money    | Integer **paise** end to end — never a float, never a `double`             |

Both halves live in this repo:

```text
payrozgar/
├── backend/            FastAPI service
│   ├── app/
│   │   ├── api/        HTTP routes, one module per resource
│   │   ├── core/       config, auth deps, error shape, JWT + hashing
│   │   ├── db/         SQLAlchemy models and session
│   │   ├── schemas/    Pydantic request/response models
│   │   └── services/   payroll engine (pure), payroll DB glue, audit log
│   ├── alembic/        migrations
│   └── tests/          pytest suite (170 tests)
├── app/                Flutter client
│   ├── lib/core/       api client, router, money, theme, token store
│   ├── lib/data/       one repository per backend resource
│   ├── lib/features/   one folder per screen area
│   ├── lib/models/     JSON models (json_serializable)
│   └── test/           flutter_test suite (65 tests)
├── docs/               the documentation below
└── docker-compose.yml  dev + test Postgres
```

## Documentation

| Document | What is in it |
|----------|---------------|
| [docs/development.md](docs/development.md)     | Setup, running the stack, tests, Android builds, troubleshooting |
| [docs/architecture.md](docs/architecture.md)   | How the system is put together and why: tenancy, auth, error model, client structure |
| [docs/payroll.md](docs/payroll.md)             | The money rules — the two salary models, overtime, rounding, worked examples |
| [docs/data-model.md](docs/data-model.md)       | Every table, column, constraint and invariant |
| [docs/api.md](docs/api.md)                     | Complete endpoint reference with payloads and error codes |
| [docs/limitations.md](docs/limitations.md)     | What this MVP deliberately does not do |

Design history lives in `docs/superpowers/` (the original spec and the two
implementation plans). Those are records of how the build was planned, not a
description of the code as it stands — the documents above are.

## Quickstart

Full detail in [docs/development.md](docs/development.md); the short version:

```bash
docker compose up -d db
cd backend && cp .env.example .env && .venv/bin/alembic upgrade head
.venv/bin/uvicorn app.main:app --port 8000
```

```bash
cd app && flutter run -d chrome --web-port=8080
```

The web port must be 8080 — `CORS_ORIGINS` in `.env` grants exactly that
origin, and a browser will block every request from any other one.

There is no seed script. Register a business through the UI; the account you
create is the owner.

## The two things worth knowing before reading the code

**Money is integer paise everywhere.** No amount is ever a float. Rupee strings
are parsed by `app/lib/core/money.dart` by splitting the decimal string and
doing integer arithmetic, because `(1.005 * 100).round()` is 100, not 101.
Every `*_paise` column is a Postgres `INTEGER`, so ₹21,474,836.47 is the
ceiling on any single amount — the schemas enforce it rather than letting it
become a 500.

**Monthly and daily staff are computed in opposite directions.** Monthly pay is
a *deduction* model: start from the full salary and subtract only what was
explicitly marked absent — unmarked days are **paid**, because owners do not
mark weekly offs. Daily pay is an *accrual* model: pay only for days actually
worked. Getting this backwards is the most expensive mistake available in this
codebase; [docs/payroll.md](docs/payroll.md) covers it properly.
