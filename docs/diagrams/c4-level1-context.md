# C4 Level 1: System Context

Who uses GearShare, and which outside systems it depends on.

```mermaid
flowchart LR
    member(["👤 Member<br/>Club member who borrows gear"])
    qm(["👤 Quartermaster<br/>Admin who manages the gear"])

    gearshare["<b>GearShare</b><br/>Reserve shared club equipment<br/>for specific dates"]

    gid["Google Identity<br/>(external)"]
    gcal["Google Calendar<br/>(external)"]

    member -- "browses gear, reserves<br/>and cancels own bookings" --> gearshare
    qm -- "manages inventory, confirms pickups<br/>and returns, blocks users" --> gearshare

    gearshare -- "signs users in<br/>(OAuth / OpenID Connect)" --> gid
    gearshare -- "writes return-date events<br/>for confirmed reservations" --> gcal

    classDef person fill:#08427b,stroke:#052e56,color:#fff
    classDef system fill:#1168bd,stroke:#0b4884,color:#fff
    classDef external fill:#999,stroke:#6b6b6b,color:#fff
    class member,qm person
    class gearshare system
    class gid,gcal external
```

## Notes

- GearShare is shown as a single box on purpose. Level 1 only answers "who talks to the system, and what does it talk to?". The modules appear in the [Level 3 diagram](c4-level3-components.md).
- Google Calendar is optional for the user. A reservation is valid even if the calendar write never happens (see [ADR #1](../adr/001-modular-monolith.md), Context).
