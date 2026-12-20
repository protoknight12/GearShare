# Milestone 2: Foreign Keys and the Indexing Experiment

## 1. Cross-module foreign keys: omitted

All four modules share one PostgreSQL database, but `reservations.item_id` and `reservations.user_id` have **no** `FOREIGN KEY` to `items` and `users`. The same goes for every other column that points into another module (`items.created_by`, `condition_logs.reported_by`, `calendar_grants.user_id`, ...).

**Why:**

- **It follows ADR #1.** A module never reads or writes another module's tables. A cross-module FK would be exactly that kind of hidden coupling: deleting a user would suddenly fail because of a table in `reservations`.
- **Modules stay movable.** If `inventory` ever moves to its own database, there is no FK to untangle first. Postgres can't enforce an FK across two databases anyway.
- **Integrity is still checked, just in code.** Before inserting, `reserve()` calls `users.is_blocked(user_id)` and `inventory.get_item(item_id)`. An unknown or damaged item is rejected there.

**What we give up:** the database itself no longer guarantees that every `item_id` exists. A bug that skips `get_item()`, or a manual `DELETE` on `items`, could leave orphan reservations. We accept that because items and users are never hard-deleted (items become `retired`, users get blocked).

**Inside a module, FKs stay:** `condition_logs.item_id → items.id` and `user_blocks.user_id → users.id` are in the same module, so there is no boundary to protect.

## 2. The availability query

"Is Item X free between 2027-03-10 and 2027-03-14?" ([queries/is_item_free.sql](queries/is_item_free.sql))

```sql
SELECT NOT EXISTS (
    SELECT 1
    FROM reservations
    WHERE item_id    = 42
      AND status    <> 'cancelled'
      AND start_date < DATE '2027-03-14'
      AND end_date   > DATE '2027-03-10'
) AS is_free;
```

Dates are half-open, `[start_date, end_date)`. Two ranges overlap when each one starts before the other one ends, which is the `start_date < requested_end AND end_date > requested_start` condition. A booking that ends on the 10th, or starts on the 14th, does not clash.

## 3. How to reproduce

```bash
docker compose down -v      # start from an empty database
docker compose up -d
docker compose exec db psql -U gearshare -d gearshare -f /gearshare/db/seed_10k.sql
docker compose exec db psql -U gearshare -d gearshare
```

Then in `psql`:

```sql
-- Before: no index on reservations except the primary key
EXPLAIN ANALYZE
SELECT NOT EXISTS (
    SELECT 1 FROM reservations
    WHERE item_id = 42 AND status <> 'cancelled'
      AND start_date < DATE '2027-03-14' AND end_date > DATE '2027-03-10'
) AS is_free;

-- Add the index
CREATE INDEX reservations_item_start_idx ON reservations (item_id, start_date);

-- After: run the same EXPLAIN ANALYZE again
```

Item 42 is free in that window, so Postgres has to prove that no matching row exists. That is the worst case for this query.

## 4. Before the index

```
 Result  (cost=110.00..110.01 rows=1 width=1) (actual time=0.501..0.501 rows=1.00 loops=1)
   Buffers: shared hit=130
   InitPlan exists_1
     ->  Seq Scan on reservations  (cost=0.00..330.00 rows=3 width=0) (actual time=0.500..0.500 rows=0.00 loops=1)
           Filter: ((status <> 'cancelled'::text) AND (start_date < '2027-03-14'::date) AND (end_date > '2027-03-10'::date) AND (item_id = 42))
           Rows Removed by Filter: 10000
           Buffers: shared hit=130
 Planning:
   Buffers: shared hit=87 read=1
 Planning Time: 0.437 ms
 Execution Time: 0.530 ms
```

## 5. After the index

```
 Result  (cost=36.21..36.22 rows=1 width=1) (actual time=0.120..0.121 rows=1.00 loops=1)
   Buffers: shared hit=50 read=3
   InitPlan exists_1
     ->  Bitmap Heap Scan on reservations  (cost=4.76..99.13 rows=3 width=0) (actual time=0.117..0.118 rows=0.00 loops=1)
           Recheck Cond: ((item_id = 42) AND (start_date < '2027-03-14'::date))
           Filter: ((status <> 'cancelled'::text) AND (end_date > '2027-03-10'::date))
           Rows Removed by Filter: 47
           Heap Blocks: exact=47
           Buffers: shared hit=50 read=3
           ->  Bitmap Index Scan on reservations_item_start_idx  (cost=0.00..4.75 rows=47 width=0) (actual time=0.069..0.070 rows=47.00 loops=1)
                 Index Cond: ((item_id = 42) AND (start_date < '2027-03-14'::date))
                 Index Searches: 1
                 Buffers: shared hit=3 read=3
 Planning:
   Buffers: shared hit=25 read=1
 Planning Time: 0.297 ms
 Execution Time: 0.151 ms
```

## 6. Why the execution time changed

| | Before | After |
| --- | --- | --- |
| Plan | Seq Scan | Bitmap Index Scan + Bitmap Heap Scan |
| Rows examined | 10,000 | 47 |
| Pages touched | 130 | 53 (6 index + 47 table) |
| Execution time | 0.530 ms | 0.151 ms |

**Before:** with no index, Postgres had no way to find item 42's rows except reading the whole table. It read all 130 pages, checked every one of the 10,000 rows against the four conditions, and threw all of them away (`Rows Removed by Filter: 10000`). The cost of this plan grows linearly with the table: at 1,000,000 reservations it would read about 13,000 pages on every availability click.

**After:** the B-tree on `(item_id, start_date)` keeps entries sorted by item first, then by start date. Postgres walked down the tree once (`Index Searches: 1`), jumped straight to the entries for `item_id = 42`, and read them in order only while `start_date < '2027-03-14'`. Both of those conditions became the `Index Cond`. That gave 47 candidate rows, and it then fetched only those 47 table pages. The cost now depends on how many bookings one item has, not on how many bookings the whole club has, so it stays almost flat as the table grows.

**Column order matters.** `item_id` comes first because it is an equality condition and it narrows the search the most. If the index were `(start_date, item_id)`, the range on `start_date` would come first and Postgres would have to scan every item's old bookings to find item 42's.

**What the index could not do:** `end_date > '2027-03-10'` and `status <> 'cancelled'` stayed a `Filter`, so all 47 rows were fetched and then rejected (`Rows Removed by Filter: 47`). A B-tree can only use a range condition on one column, so it can't cut on both ends of the overlap. That's acceptable here, since one item only has a few dozen bookings. A `daterange` column with a GiST index can test overlap directly, and that's the option to compare in Milestone 3.

The absolute times are small at 10,000 rows because the whole table fits in memory. The page counts (130 → 53) are the more reliable sign of the improvement, because they don't change from run to run.

## 7. Why not index every column?

- **Every write pays for every index.** Each `INSERT` into `reservations` (a booking) and each `UPDATE` (pickup, return, cancel) must also update every index on the table. Booking is GearShare's most important write, and with ten indexes it would do ten extra B-tree inserts, plus the extra locking and WAL that come with them.
- **Indexes cost disk and memory.** Each index is a separate structure that is often a large fraction of the table's size. Unused indexes push useful table and index pages out of the shared buffer cache, which makes the queries that matter slower.
- **Most single-column indexes wouldn't help.** `status` has only four values, so an index on it matches a large share of the table and the planner would ignore it. An index on `end_date` alone would match bookings for every item. Our query needs `item_id` first, which is why one composite index beats separate indexes on each column.
- **The rule we follow:** add an index for a query we actually run, check with `EXPLAIN ANALYZE` that the planner uses it, and drop it if nothing does. For `reservations` that's one index today: `(item_id, start_date)` for the availability check.
