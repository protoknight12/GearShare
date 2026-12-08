# GearShare

GearShare lets club members reserve shared equipment such as cameras, tripods and projectors for specific dates. Confirmed reservations can be added to the borrower's Google Calendar, with the return date included.

## Guardrails

| Guardrail                | How GearShare meets it                                                                                                                                                                     |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **Multiple user roles**  | **Member:** browses gear, reserves and cancels their own bookings. **Quartermaster (admin):** adds equipment, confirms pickups and returns, marks items as damaged, blocks late returners. |
| **Scarce resource**      | There is only one of each physical item. If two members reserve the same camera for overlapping dates at the same moment, only one reservation succeeds.                                   |
| **External integration** | Google login and the Google Calendar API.                                                                                                                                                  |
| **€0 budget**            | Runs locally with Docker and PostgreSQL. Google login and Calendar API use at this scale is free.                                                                                          |

## Tech Stack

| Layer          | Choice                                     |
| -------------- | ------------------------------------------ |
| **Language**   | Python 3.12                                |
| **Web**        | Flask (one blueprint per module)           |
| **Database**   | PostgreSQL, accessed with psycopg 3        |
| **Google**     | Authlib for Google login and OAuth tokens  |
| **Local run**  | Docker Compose                             |
| **Tests**      | pytest                                     |

**Why it fits GearShare:** Flask is small and unopinionated, so each ADR #1 module maps cleanly to its own package and blueprint without a framework forcing a different structure. GearShare's hard problem is the date-range overlap rule, and keeping the logic in plain SQL on PostgreSQL (range types, constraints, row locks) is simpler in Python than hiding it behind a heavy ORM.

> TODO (Boyan): adjust the version numbers and drop any library you don't plan to use.

## Repository Layout

```
src/
  users/          Google login, roles, blocks
  inventory/      Equipment and its condition
  reservations/   Date ranges, pickups, returns
  calendar/       Google Calendar sync
db/               Schema, queries and indexing notes
tests/            pytest tests
docs/
  adr/            Architecture Decision Records
  diagrams/       C4 diagrams (Mermaid)
  api/            REST API contract
```

Module boundaries and allowed dependencies are defined in [ADR #1](docs/adr/001-modular-monolith.md).

## Workflow

- `main` holds only the initial setup.
- Each milestone gets its own branch (e.g. `milestone-1-architecture`) and a Pull Request against `main`.
- Every PR description includes an **AI Audit** section.
