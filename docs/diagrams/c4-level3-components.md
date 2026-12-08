# C4 Level 3: Components (Modules)

Zooms into the GearShare backend and shows how requests and events move between the four modules from [ADR #1](../adr/001-modular-monolith.md).

```mermaid
flowchart LR
    member(["👤 Member"])
    qm(["👤 Quartermaster"])

    subgraph backend ["GearShare backend (one Flask app, one PostgreSQL database)"]
        http["<b>HTTP / API layer</b><br/>Flask blueprints<br/>session auth, role checks,<br/>input validation"]

        users["<b>users</b><br/>Google login, roles, blocks"]
        inventory["<b>inventory</b><br/>Equipment and its condition"]
        reservations["<b>reservations</b><br/>Date ranges, pickups, returns"]
        calendar["<b>calendar</b><br/>Google Calendar sync,<br/>own OAuth tokens"]
        adapter["<b>CalendarAdapter</b><br/>implements CalendarPort"]
    end

    gid["Google Identity<br/>(external)"]
    gcal["Google Calendar<br/>(external)"]

    member -- "HTTPS / JSON" --> http
    qm -- "HTTPS / JSON" --> http

    http -- "who is signed in? which role?" --> users
    http -- "add / edit items<br/>(Quartermaster only)" --> inventory
    http -- "reserve, cancel,<br/>pickup, return" --> reservations
    http -- "connect my calendar" --> calendar

    reservations -- "is_blocked(user_id)" --> users
    reservations -- "get_item(item_id)" --> inventory

    reservations -. "ReservationConfirmed event<br/>(Observer)" .-> calendar

    calendar -- "create_return_event()" --> adapter
    adapter -- "Calendar REST API<br/>(Adapter)" --> gcal
    adapter -- "Calendar-scope consent,<br/>token refresh" --> gid
    users -- "sign-in (OpenID Connect)" --> gid

    classDef person fill:#08427b,stroke:#052e56,color:#fff
    classDef component fill:#85bbf0,stroke:#5d82a8,color:#000
    classDef external fill:#999,stroke:#6b6b6b,color:#fff
    class member,qm person
    class http,users,inventory,reservations,calendar,adapter component
    class gid,gcal external
```

## How to read it

| Arrow              | Meaning                                                                                       |
| ------------------ | --------------------------------------------------------------------------------------------- |
| **Solid**          | A synchronous call through the target module's public interface.                              |
| **Dashed**         | An in-process event. The publisher doesn't know who listens and doesn't wait for them.        |

## How it follows ADR #1

- **One-way calls only.** The only module-to-module calls are `reservations → users` and `reservations → inventory`, which match the "May call" column. `users`, `inventory` and `calendar` call no other module.
- **No `inventory → users` arrow.** Per Note A, the HTTP layer checks the Quartermaster role before `inventory` is called, so `inventory` never needs `users`.
- **Observer:** `reservations` publishes `ReservationConfirmed` (reservation id, user id, item, dates) after its transaction commits. `calendar` subscribes. `reservations` never imports `calendar`, so a Google outage can't fail a reservation.
- **Adapter:** `calendar` depends on a `CalendarPort` interface. `CalendarAdapter` is the only class that knows Google's REST API, so it can be swapped for a fake in tests.
- **Google code stays in two places:** `users` (login) and `calendar`'s adapter (sync and its own Calendar-scope token, per Note B).
- **Each module owns its own tables** in the shared database. No arrow means no table access either.

## Example: reserving a camera

1. The Member sends `POST /reservations`. The HTTP layer resolves the user from the session (never from the body).
2. `reservations` asks `users.is_blocked()` and `inventory.get_item()`.
3. `reservations` checks the loan rule for the item type and the date overlap, then saves the reservation in one transaction.
4. It returns **201 Created** and publishes `ReservationConfirmed`.
5. `calendar` receives the event, looks up the member's own Calendar token, and calls the adapter in the background. If Google is down, it retries later; the reservation is already safe.
