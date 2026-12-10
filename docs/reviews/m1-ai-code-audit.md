# M1 Code Review: AI-generated `handleReserveRequest`

**Reviewer:** Boyan
**Checked against:** [ADR #1: Modular Monolith](../adr/001-modular-monolith.md)
**Verdict:** Request changes. The function works on the happy path, but it breaks the module rules, can't be unit tested, fails badly when Google is slow, and has security bugs.

## The code under review

An AI assistant generated this controller for `src/reservations/`. It's JavaScript, but the problems are the same in Python/Flask. Line references below use the numbered comments in the code (`// 1.` to `// 4.`).

```js
// AI-generated file inside src/reservations/
export async function handleReserveRequest(req, res) {
  const { userId, itemId, startDate, endDate, googleAccessToken } = req.body;

  // 1. Check user directly in users table
  const userRows = await db.query("SELECT * FROM users WHERE id = '" + userId + "'");
  if (userRows[0].is_blocked) {
    return res.status(200).json({ error: "You are blocked" });
  }

  // 2. Check equipment rules directly in inventory table
  const itemRows = await db.query("SELECT * FROM inventory WHERE id = '" + itemId + "'");
  const item = itemRows[0];
  const days = (new Date(endDate) - new Date(startDate)) / 86400000;
  if (item.type === "camera" && days > 3) {
    return res.status(400).send("Cameras max 3 days");
  } else if (item.type === "projector" && days > 7) {
    return res.status(400).send("Projectors max 7 days");
  } else if (item.type === "tripod" && days > 14) {
    return res.status(400).send("Tripods max 14 days");
  }

  // 3. Save reservation and update inventory status
  await db.query(
    "INSERT INTO reservations (user_id, item_id, start_date, end_date) VALUES ('" +
      userId + "', '" + itemId + "', '" + startDate + "', '" + endDate + "')"
  );
  await db.query("UPDATE inventory SET status = 'reserved' WHERE id = '" + itemId + "'");

  // 4. Call Google Calendar REST API directly before responding
  await googleCalendarHttpPost(GOOGLE_CALENDAR_EVENTS_PATH, {
    token: googleAccessToken,
    summary: "Return " + item.name,
    date: endDate
  });

  return res.status(200).json({ ok: true });
}
```

## (a) ADR #1 violations

ADR #1 says modules talk only through public interfaces or events, no module queries another's tables, and Google code stays inside `users` and `calendar`.

| Where   | What it does                                                        | Rule it breaks                                                                                                    |
| ------- | ------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| Step 1  | `SELECT * FROM users` from inside `reservations`                    | Reads another module's table. It should call the `users` public interface, e.g. `users.is_blocked(user_id)`.     |
| Step 2  | `SELECT * FROM inventory`                                           | Same problem with `inventory`'s table. It should call `inventory.get_item(item_id)`.                              |
| Step 3  | `UPDATE inventory SET status = 'reserved'`                          | Worse than reading: `reservations` **writes** to a table it doesn't own. Item condition belongs to `inventory`.   |
| Step 4  | Calls the Google Calendar REST API                                  | Google code must stay in `calendar`. `reservations` should only publish a `ReservationConfirmed` event.           |
| Step 4  | Uses `googleAccessToken` from the request                           | Under Note B, `calendar` owns its own Calendar token. The token should never pass through `reservations`.         |

`SELECT *` also couples `reservations` to every column of the other tables, so renaming a column in `users` could break reservations.

## (b) SOLID violations and why it can't be unit tested

- **Single Responsibility (SRP):** The function has at least five reasons to change: HTTP parsing and status codes, SQL and table shapes, loan rules, the reservation write, and Google's API. A change to any of these means editing the same function.
- **Open/Closed (OCP):** The loan rules are a hard-coded `if / else if` chain. Adding a "drone, max 2 days" rule means editing a working function instead of adding a new class or config entry. Unknown types (e.g. "microphone") silently get no limit at all.
- **Dependency Inversion (DIP):** The high-level rule ("a member may reserve an item") depends directly on low-level details: a global `db` object and Google's HTTP endpoint. Nothing is passed in, so nothing can be swapped.

**Why testing is hard:** To test the 3-day camera rule, you would need a real database with a `users` row and an `inventory` row, and a real Google account with a valid token, or the function crashes at step 4. There's no seam to inject a fake. A good unit test should check the camera rule in milliseconds, with no database and no network.

## (c) What happens if Google Calendar is down for 10 seconds

1. Steps 1 to 3 have already run. The reservation row is **saved** and the item is marked `reserved`.
2. Step 4 `await`s Google. There's no timeout, so the request hangs for the whole outage (or longer), holding a server worker the whole time. Under load, other members' requests queue behind it.
3. Google finally errors, the exception isn't caught, and the member gets a **500** or a timeout, even though their reservation **exists**.
4. The member thinks it failed and clicks again. There's no overlap check and no idempotency, so they get a **duplicate reservation** for the same item.
5. If they don't retry, they believe they have nothing booked while the item is blocked for everyone else (a "ghost" reservation).

There's also **no transaction**. If the `INSERT` succeeds and the `UPDATE` fails, the data is half-written. This directly contradicts ADR #1's Context: "a Google outage shouldn't undo or block a reservation for a signed-in member."

## (d) Security and HTTP status bugs

1. **SQL injection.** Every query is built with string concatenation. An `itemId` of `' OR '1'='1` changes the query. Use parameterized queries (`%s` placeholders in psycopg).
2. **Impersonation.** `userId` comes from the request body, so anyone can reserve as anyone else, including bypassing a block by sending a different user's id. The user must come from the signed-in session.
3. **Token in the request body.** The client sends a raw Google access token. It can end up in logs, and the server trusts whatever token it gets. Under Note B, `calendar` stores its own token server-side.
4. **200 OK for a blocked user.** It returns `status(200)` with an error message. Clients and monitoring will treat that as success. It should be **403 Forbidden**.
5. **500 on missing user or item.** If the id doesn't exist, `userRows[0]` is `undefined` and `.is_blocked` throws. It should be **404 Not Found** for the item (the user should always exist, because they come from the session).
6. **No date validation.** Missing or invalid dates give `NaN`, and `NaN > 3` is false, so every rule passes. An `endDate` before `startDate` gives negative days, which also passes. It should be **400 Bad Request** (or 422).
7. **No overlap check.** Two members can reserve the same camera for the same dates. This is GearShare's core "scarce resource" rule, and it's missing completely.
8. **`status = 'reserved'` is the wrong model.** It blocks the item for **all** dates, not just the booked range, and nothing ever clears it. Availability should come from the date ranges in `reservations`, not a single flag.
9. **Wrong success code and mixed formats.** Creating a reservation should return **201 Created** with the new reservation (or its URL). Errors are sometimes JSON and sometimes plain text.
10. **Day count is fragile.** Dividing milliseconds by 86,400,000 gives 2.958 or 3.04 days around daylight-saving changes, which can wrongly pass or fail the "max 3 days" rule. Use calendar dates, not timestamps.

## (e) Redesign

Split the function by responsibility, and depend on interfaces instead of concrete services.

```mermaid
flowchart LR
    ctrl["Controller<br/>(HTTP only)"] --> svc["ReservationService"]
    svc --> uapi["UsersApi.is_blocked()"]
    svc --> iapi["InventoryApi.get_item()"]
    svc --> policy["LoanPolicy<br/>(Strategy per item type)"]
    svc --> repo["ReservationRepository<br/>(own table, transaction)"]
    svc -. "ReservationConfirmed" .-> handler["calendar:<br/>on_reservation_confirmed"]
    handler --> port["CalendarPort"]
    port --> gadapter["GoogleCalendarAdapter"]
```

1. **Thin controller (`reservations` blueprint).** Takes the user from the session, parses and validates the body (dates present, `end >= start`), calls the service, and maps results to status codes: 201, 400, 403, 404, 409.
2. **`ReservationService`.** Holds the business flow and gets its dependencies passed in (DIP):
   - `users_api.is_blocked(user_id)` → 403 if blocked.
   - `inventory_api.get_item(item_id)` → 404 if missing.
   - `loan_policy_for(item.type).check(dates)` → 400 if too long.
   - Overlap check and insert in **one transaction** in `reservations`' own table → 409 if the dates are taken.
3. **`LoanPolicy` (Strategy).** One small policy per item type (`CameraPolicy(max_days=3)`, ...), looked up from a dictionary. A new item type is a new entry, not an edit to existing code (OCP). An unknown type gets a safe default instead of no limit.
4. **`ReservationConfirmed` event (Observer).** Published only **after** the transaction commits. `reservations` doesn't know who listens.
5. **`calendar` subscribes.** It looks up the member's own Calendar token (Note B) and calls `CalendarPort.create_return_event()` **in the background**, with a timeout and retries. If the member never connected their calendar, it skips.
6. **`GoogleCalendarAdapter` (Adapter).** The only class that knows Google's REST API. Tests use a `FakeCalendar` instead.
7. **Return 201 right away.** The member gets their answer as soon as the reservation is saved. Google being down only delays the calendar entry.

A rough sketch of the service in Python (not final code):

```python
class ReservationService:
    def __init__(self, users_api, inventory_api, policies, repo, events):
        self.users_api = users_api          # interface, not the users table
        self.inventory_api = inventory_api  # interface, not the inventory table
        self.policies = policies            # {"camera": CameraPolicy(), ...}
        self.repo = repo
        self.events = events

    def reserve(self, user_id, item_id, dates):
        if self.users_api.is_blocked(user_id):
            raise UserBlocked()                       # -> 403
        item = self.inventory_api.get_item(item_id)
        if item is None:
            raise ItemNotFound()                      # -> 404
        self.policies.get(item.type, DEFAULT_POLICY).check(dates)  # -> 400
        reservation = self.repo.create_if_free(user_id, item_id, dates)  # one transaction, -> 409 if taken
        self.events.publish(ReservationConfirmed(reservation.id, user_id, item_id, dates))
        return reservation                            # -> 201
```

**Testing payoff:** Every dependency is passed in, so the camera rule, the blocked-user rule and "Google down" can each be tested with fakes, without a database or a Google account.

**Left for later milestones:** How `create_if_free` stops two simultaneous requests from both succeeding (row lock vs. `EXCLUDE` constraint) is ADR #2 in Milestone 3. Safe retries with an `Idempotency-Key` header are in Milestone 4.
