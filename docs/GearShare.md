### 1. Project

**Pitch:** GearShare lets club members reserve shared equipment such as cameras, tripods and projectors for specific dates. Confirmed reservations can be added to the borrower's Google Calendar, with the return date included.

| Guardrail                | How GearShare meets it                                                                                                                                                                     |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Multiple user roles**  | **Member:** browses gear, reserves and cancels their own bookings. **Quartermaster (admin):** adds equipment, confirms pickups and returns, marks items as damaged, blocks late returners. |
| **Scarce resource**      | There is only one of each physical item. If two members reserve the same camera for overlapping dates at the same moment, only one reservation succeeds.                                   |
| **External integration** | Google login and the Google Calendar API.                                                                                                                                                  |
| **€0 budget**            | Runs locally with Docker and PostgreSQL. Google login and Calendar API use at this scale is free.                                                                                          |

### 2. Draft ADR #1

**Context:** Build an MVP on a €0 budget with no full-time operations staff. Reservations must never overlap for the same item, and a Google outage shouldn't undo or block a reservation for a signed-in member.

**Options considered:**

- **A. Microservices from day 1:** Rejected because of the extra deployments, databases and cross-service consistency problems.
- **B. Unstructured monolith:** Rejected because calendar, inventory and reservation code would become tightly coupled.
- **C. Modular monolith:** One app and one database, divided into strict modules.

**Decision:** Option C, with four modules:

|Module|Owns|May call|
|---|---|---|
|`users`|Google login, roles, blocks|none|
|`inventory`|Equipment and its condition|`users`|
|`reservations`|Date ranges, pickups, returns|`users`, `inventory`|
|`calendar`|Google Calendar sync|none (it receives events from other modules)|

**Consequences:**

- **Easier:** Local setup is simple, and overlap checks can be enforced in one database.
- **Harder:** All modules are deployed together, so a faulty release affects everything.
- **Code review rule:** Modules interact only through public interfaces or events. No module queries another's tables directly, and Google API code stays inside `users` (login) and `calendar` (sync).