# Development

Everything needed to get PayRozgar running, tested and installed on a phone.

## Prerequisites

| Tool       | Version used | Notes |
|------------|--------------|-------|
| Python     | 3.11+        | backend venv lives at `backend/.venv` |
| PostgreSQL | 15 or 16     | Docker image is 16; a Homebrew 15 cluster works too |
| Flutter    | 3.47.1       | `flutter doctor` should be clean for the targets you want |
| Android SDK| 36.0.0       | only for APK builds; `platform-tools` needed for `adb` |

## 1. Database

Two databases are involved: the dev database the API talks to, and a separate
test database the pytest suite drops and recreates. Never point them at the
same place — the test fixture calls `drop_all` on startup.

### Option A — Docker (matches `docker-compose.yml`)

```bash
docker compose up -d db testdb
```

* `db` → `localhost:5434`, database `payrozgar`
* `testdb` → `localhost:5433`, database `payrozgar_test`

These are the ports `backend/.env.example` already points at.

### Option B — an existing local Postgres

If you already run Postgres (e.g. Homebrew `postgresql@15` on 5432), create the
role and databases there instead and adjust `.env` to match:

```bash
psql -h localhost -p 5432 -d postgres -c "CREATE ROLE payrozgar LOGIN PASSWORD 'payrozgar' SUPERUSER;"
createdb -h localhost -p 5432 -O payrozgar payrozgar
createdb -h localhost -p 5432 -O payrozgar payrozgar_test
```

Then set both URLs in `backend/.env` to port 5432.

## 2. Backend

```bash
cd backend
cp .env.example .env          # then edit as needed
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/alembic upgrade head
.venv/bin/uvicorn app.main:app --port 8000
```

Health check and interactive docs:

```bash
curl http://localhost:8000/health      # {"status":"ok"}
open http://localhost:8000/docs        # FastAPI's generated Swagger UI
```

### `.env` reference

| Key                    | Default | Meaning |
|------------------------|---------|---------|
| `DATABASE_URL`         | —       | required; `postgresql+psycopg://user:pass@host:port/db` |
| `TEST_DATABASE_URL`    | `""`    | used by pytest; **must not** be the dev database |
| `JWT_SECRET`           | —       | required; changing it invalidates every issued token |
| `ACCESS_TOKEN_MINUTES` | `15`    | access-token lifetime |
| `REFRESH_TOKEN_DAYS`   | `30`    | refresh-token lifetime |
| `CORS_ORIGINS`         | `""`    | comma-separated browser origins; empty grants none |

`CORS_ORIGINS` exists only for the web build. The Flutter mobile client sends
no `Origin` header at all, so a phone-only deployment should leave it empty.

## 3. Flutter client

### First run after a clone

`app/**/*.g.dart` is git-ignored, so the `json_serializable` models are **not**
in the repository and a fresh clone will not compile until they are generated:

```bash
cd app
flutter pub get
dart run build_runner build --delete-conflicting-outputs
```

Re-run that whenever a model in `app/lib/models/` changes.

### Web

```bash
cd app
flutter run -d chrome --web-port=8080
```

The port is not optional: `CORS_ORIGINS` must contain the exact origin the
browser reports, and the default `.env` grants `http://localhost:8080` and
`http://127.0.0.1:8080`. On any other port every request fails CORS.

If the `chrome` device is awkward in your environment (it dies when its browser
window is managed externally), use the headless server device and open the URL
yourself:

```bash
flutter run -d web-server --web-port 8080 --web-hostname localhost
```

### Android

The API base URL is resolved in `app/lib/core/providers.dart`:

1. `--dart-define=PAYROZGAR_API=...` if provided,
2. otherwise `http://localhost:8000` on web,
3. otherwise `http://10.0.2.2:8000` — the loopback alias that only works on
   the Android **emulator**.

So a build for a **physical phone must pass the define**, pointing at the
development machine's LAN address:

```bash
cd app
flutter build apk --debug --dart-define=PAYROZGAR_API=http://<your-lan-ip>:8000
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

and the backend must listen beyond loopback:

```bash
.venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000
```

Phone and machine on the same Wi-Fi. The IP is baked in at build time — a new
DHCP lease means a rebuild.

## 4. Tests

```bash
cd backend && TEST_DATABASE_URL=postgresql+psycopg://payrozgar:payrozgar@localhost:5433/payrozgar_test .venv/bin/pytest -q
```

```bash
cd app && flutter test
cd app && flutter analyze && dart format --set-exit-if-changed .
```

The pytest suite needs a live Postgres because it uses Postgres-specific
features (`JSONB`, `ON CONFLICT DO UPDATE`); it cannot run against SQLite. Each
test runs inside a transaction that is rolled back afterwards, with
`join_transaction_mode="create_savepoint"` so that an endpoint's own
`db.rollback()` unwinds only its savepoint and not the fixture's outer
transaction.

## Troubleshooting

| Symptom | Cause |
|---------|-------|
| Every request from the web build fails, console shows a CORS error | Web served on a port other than 8080, or `CORS_ORIGINS` empty |
| Phone build shows "Could not reach the server" | Built without `--dart-define=PAYROZGAR_API`, or uvicorn bound to 127.0.0.1, or the machine's firewall is blocking inbound |
| `pytest` errors on connect | `TEST_DATABASE_URL` unset or pointing at a database that is not running |
| Writes rejected with `period_finalized` | That month's payroll is finalised; reopen the period first |
| Login returns 429 | Five failed attempts locked the account for 15 minutes |
