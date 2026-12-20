-- Dummy data for the indexing experiment: 200 items and 10,000 reservations.
-- Run inside the container:
--   docker compose exec db psql -U gearshare -d gearshare -f /gearshare/db/seed_10k.sql
--
-- Each item gets 50 back-to-back bookings, two weeks apart, from June 2025 to mid 2027.
-- Bookings for the same item never overlap. Past ones are 'returned', every 10th is
-- 'cancelled', and future ones are 'confirmed'.

BEGIN;

TRUNCATE reservations, condition_logs, items RESTART IDENTITY;

INSERT INTO items (name, category, specs, created_by)
SELECT
    'Item ' || i,
    (ARRAY['camera', 'tripod', 'projector', 'microphone'])[1 + i % 4],
    CASE i % 4
        WHEN 0 THEN jsonb_build_object('sensor', 'APS-C', 'mount', 'Sony E')
        WHEN 2 THEN jsonb_build_object('lumens', 3000 + i, 'hdmi_ports', 2)
        ELSE '{}'::jsonb
    END,
    1
FROM generate_series(1, 200) AS i;

INSERT INTO reservations (item_id, user_id, start_date, end_date, status,
                          picked_up_at, returned_at, cancelled_at)
SELECT
    item_id,
    1 + (item_id * 50 + n) % 500 AS user_id,
    start_date,
    start_date + (2 + (item_id + n) % 4) AS end_date,  -- 2 to 5 days
    CASE
        WHEN n % 10 = 3                  THEN 'cancelled'
        WHEN start_date < DATE '2026-12-20' THEN 'returned'
        ELSE 'confirmed'
    END,
    CASE WHEN n % 10 <> 3 AND start_date < DATE '2026-12-20' THEN start_date::timestamptz END,
    CASE WHEN n % 10 <> 3 AND start_date < DATE '2026-12-20' THEN (start_date + 2)::timestamptz END,
    CASE WHEN n % 10 = 3 THEN (start_date - 1)::timestamptz END
FROM generate_series(1, 200) AS item_id
CROSS JOIN generate_series(0, 49) AS n
CROSS JOIN LATERAL (SELECT DATE '2025-06-01' + n * 14 + item_id % 7 AS start_date) AS d;

COMMIT;

-- Refresh the planner's statistics so EXPLAIN sees the real row count.
ANALYZE items;
ANALYZE reservations;

SELECT count(*) AS reservations FROM reservations;
