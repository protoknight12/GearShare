# ADR #1: Modular Monolith

**Status:** Accepted
**Date:** TODO (Boyan: date you made the decision)

## Context

Build an MVP on a €0 budget with no full-time operations staff. Reservations must never overlap for the same item, and a Google outage shouldn't undo or block a reservation for a signed-in member.

## Options Considered

- **A. Microservices from day 1:** Rejected because of the extra deployments, databases and cross-service consistency problems.
- **B. Unstructured monolith:** Rejected because calendar, inventory and reservation code would become tightly coupled.
- **C. Modular monolith:** One app and one database, divided into strict modules.

## Decision

Option C, with four modules:

| Module         | Owns                          | May call                                     |
| -------------- | ----------------------------- | -------------------------------------------- |
| `users`        | Google login, roles, blocks   | none                                         |
| `inventory`    | Equipment and its condition   | `users` (see Note A)                         |
| `reservations` | Date ranges, pickups, returns | `users`, `inventory`                         |
| `calendar`     | Google Calendar sync          | none (it receives events from other modules) |

## Consequences

- **Easier:** Local setup is simple, and overlap checks can be enforced in one database.
- **Harder:** All modules are deployed together, so a faulty release affects everything.
- **Code review rule:** Modules interact only through public interfaces or events. No module queries another's tables directly, and Google API code stays inside `users` (login) and `calendar` (sync).

## Notes

### A. Does `inventory` need to call `users`?

No. If role checks happen at the HTTP layer, the route resolves the signed-in user and checks the Quartermaster role once, using `users`' public interface, before `inventory` is called. `inventory` then only receives an already-authorized request (or the acting user's id for audit fields) and never needs to look anything up in `users`. Its "May call" can become **none**, which removes one dependency edge.

> TODO (Boyan): confirm you want to change the table to "none", or keep `users` and say what inventory still needs from it.

### B. How does `calendar` get the borrower's Google OAuth token?

`calendar` owns its own Google grant instead of borrowing one from `users`. When a member chooses "Add to Google Calendar", `calendar` runs a separate OAuth consent for the Calendar scope and stores the refresh token in its own table, keyed by user id. When it receives a `ReservationConfirmed` event (reservation id, user id, item, dates), it looks up that user's token in its own table and writes the event. The token never travels inside events or HTTP bodies, and `calendar` still calls no other module. If the member never connected their calendar, or the token was revoked, `calendar` skips the sync and the reservation is unaffected.
