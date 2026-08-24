# Known limitations

Deliberate MVP boundaries. Each one is surfaced in the UI rather than hidden,
so nobody discovers it at payout time.

## No owner password reset

There is no SMS or SMTP provider wired up, so a forgotten owner password cannot
be reset in-app. `business.recovery_email` is stored but nothing reads it. The
login screen says so plainly rather than offering a dead "forgot password" link.

*Recovery today:* update `user_account.password_hash` directly against an Argon2
hash you generate yourself.

## Marking a payroll item paid is irreversible

`POST /payroll/items/{id}/pay` has no counterpart. A mistyped reference or a
wrong `paid_on` cannot be corrected from the app, and because any paid item
blocks `reopen`, the whole period is frozen with it.

*Intended fix:* a `DELETE /payroll/items/{id}/pay` reversal endpoint that clears
the payment fields and writes its own audit row — the reversal must be recorded,
not erased.

## A finalized month rejects every write

By design: the snapshot is taken at finalize time, so accepting an attendance
mark or an advance afterwards would return success and change no payslip. Every
affected screen routes the owner to reopen the period instead. The cost is that
one late correction means reopening, fixing, and finalizing again — and that is
impossible once any payment is recorded (above).

## Single business per account

`user_account.phone` is globally unique and each account belongs to exactly one
business. Somebody who runs two shops needs two numbers. Multi-tenant switching
is not implemented.

## No offline mode

Every screen is a live API call. The app is unusable without a reachable
backend — which matters for a shop with patchy connectivity, and is the largest
functional gap in the MVP.

## Payslip sharing is unverified on web

`share_plus` uses the platform share sheet. It works on Android; the web path
has not been tested.

## Attendance clock in/out is recorded but unused

`attendance.clock_in` / `clock_out` are stored and never read. Overtime comes
from the explicit `ot_hours` field, not from a computed difference.

## Deferred client polish

None of this is user-visible breakage, but it is known:

* **Adjustments** is pushed with a raw `MaterialPageRoute`, bypassing go_router,
  so it is outside the router's redirect and deep-link handling.
* An `AsyncError` in the route guard can flash before the redirect settles.
* Some dialog `TextEditingController`s are never disposed.
* `_dateJson` and the month-name table are duplicated across screens.
* The old `Dio` instance is not closed when `apiClientProvider` is invalidated.
