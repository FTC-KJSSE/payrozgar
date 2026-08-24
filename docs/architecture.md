# Architecture

## Shape of the system

```text
Flutter client                     FastAPI service                PostgreSQL
──────────────                     ───────────────                ──────────
features/  screens + controllers
   │  Riverpod
data/      repositories  ──HTTP──▶ api/       routes ──────────▶  db/models
   │                                  │ auth dep                    tables
core/api_client  JWT attach,          ├─ core/deps  get_current_user
                 401 refresh,         ├─ services/payroll_service (DB glue)
                 error decode         └─ services/payroll        (pure maths)
```

One rule shapes most of the backend: **a request never says which business it
belongs to.** `business_id` is read from the verified JWT by
`get_current_user`, and every query filters on it. There is no tenant path
parameter, no tenant header, nothing a client could lie about.

## Backend

### Layering

| Layer | Responsibility | Rule |
|-------|----------------|------|
| `api/` | HTTP shape: parse, authorise, respond | May not contain payroll arithmetic |
| `schemas/` | Validation at the trust boundary | Bounds every `*_paise` field to int32 |
| `services/payroll.py` | The payroll calculation | Pure: no DB, no I/O, no framework imports |
| `services/payroll_service.py` | Loads rows, calls the pure engine | The only place the two meet |
| `db/models.py` | Tables | Constraints live here, not only in code |

`payroll.py` importing nothing from FastAPI or SQLAlchemy is deliberate: the
money rules are testable as plain functions, and 40-odd tests exercise them
without a database.

### Authentication

* Passwords are hashed with **Argon2** (`argon2-cffi`, default parameters).
* Login returns an **access token** (15 min) and a **refresh token** (30 days),
  both HS256 JWTs signed with `JWT_SECRET`.
* The access token carries `sub`, `business_id`, `role`, `type: "access"`.
  `business_id` and `role` are **for the client's convenience only** — server
  code re-reads both from the database on every request via `get_current_user`.
  A forged claim buys nothing.
* The refresh token carries only `sub` and `type: "refresh"`. Refresh re-checks
  `is_active`, so a deactivated employee loses access within one access-token
  lifetime. There is no revocation table.

Two hardening details in `POST /auth/login` that are easy to undo by accident:

1. **An unknown phone still pays the Argon2 cost.** A fixed dummy hash is
   verified so the unknown-phone path takes as long as the wrong-password path.
   Without it, response time enumerates every registered number.
2. **The password is verified before any "locked" or "disabled" branch.**
   Answering `too_many_attempts` before doing the hash work would identify a
   registered number by error code *and* by timing. Someone who does not know
   the password only ever sees `bad_credentials`.

Five failed attempts lock the account for 15 minutes; a successful login clears
the counter, as does an owner-initiated password reset.

### Roles

Exactly two: `owner` and `employee`.

* `OwnerUser` (a dependency that raises 403 for anyone else) guards every
  management route.
* `/me/*` is the employee's own view, and refuses owners — they have no
  employee row to show.
* An employee's `employee_id` comes from their account record, never from the
  request, so `/me/payslips/{id}` cannot be pointed at somebody else's payslip.

### One error shape

Every failure — including Pydantic validation — comes back as:

```json
{ "code": "period_finalized", "message": "…", "detail": {} }
```

`AppError` produces it directly; `validation_error_handler` reshapes FastAPI's
422 into the same envelope with `detail.fields`. The client therefore has
exactly one parsing path (`ApiClient._toException`) and one place mapping codes
to user-facing copy (`app/lib/core/errors.dart`). A test asserts that every
code the backend can emit has copy on the client.

### Not-found over forbidden

Fetching a row that belongs to another business returns **404, not 403**. A 403
would confirm the id exists somewhere.

### Audit log

`record_audit` writes an `audit_log` row inside the caller's transaction, so
the trail cannot survive a rolled-back change or vice versa. Detail payloads
are coerced with `to_jsonable_python`, because callers pass model attributes
through directly and a `date` or `Decimal` would otherwise blow up at INSERT.

Audited actions: employee create/update/deactivate/reactivate, login creation
and password reset, adjustment create/delete, attendance upsert, payroll
finalize/reopen/pay.

## Client

### State and data flow

`Riverpod` providers, no code generation for state, `json_serializable` for
models only.

```text
Screen (ConsumerWidget)
  └─ watches a controller (AsyncNotifier)
       └─ reads a repository
            └─ reads apiClientProvider
```

Every repository watches `apiClientProvider`, so invalidating that one provider
tears down every cached response at the root. That is exactly what sign-out
does — this app runs on a shared counter phone, and the next person to sign in
must never see the previous person's pay.

### Routing and role

The role is resolved **once**, at login, and checked in **exactly one place**:
the `go_router` `redirect` in `app/lib/core/router.dart`. Owners get the owner
shell (`/dashboard`, `/employees`, `/attendance`, `/payroll`, `/settings`),
employees get the employee shell (`/me`, `/me/payslips`, `/me/profile`), and
each is bounced out of the other's area. No individual widget re-checks the
role.

On a cold start, `AuthController.build()` decodes the `role` claim from the
stored access token without verifying it — picking a UI shell is not a security
decision, and it saves a network round trip. If the token turns out to be dead,
the first API call 401s, the client refreshes, and if that also fails the
session ends and the router lands on `/login`.

### Token refresh

`ApiClient` retries a request once on `401 invalid_token`, and guards the
refresh with a single in-flight future so that N concurrent 401s produce **one**
refresh call — burning a second refresh token would invalidate the first's
result and sign the user out.

After a successful refresh it re-reads the store and only writes the new pair if
the refresh token it started from is still the current one. Otherwise a
sign-out that happened mid-flight would be undone, putting a live session back
into secure storage that nobody signed in to.

Only `invalid_token` is treated as recoverable. `unauthorized`, `forbidden` and
`account_disabled` are decisions, not staleness.

### Money on the client

`app/lib/core/money.dart` is the **only** file that converts between rupees and
paise, in either direction, and it never uses `double`:

* `rupeesToPaise` splits the decimal string, works in tenths of a paisa, and
  rounds half away from zero. Truncating would lose money silently; going
  through `double` gets 1.005 wrong.
* `formatPaise` renders `₹15,000` for whole amounts and `₹15,000.50` otherwise,
  grouping with the `en_IN` pattern.
* `paiseToInput` is the inverse used to pre-fill edit forms, so a value
  round-trips unchanged.
* Amounts above `int32Max` are rejected client-side rather than sent to become
  a 422.
