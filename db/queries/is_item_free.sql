-- "Is Item X free between 2027-03-10 and 2027-03-14?"
--
-- Dates are half-open, so the request is [2027-03-10, 2027-03-14): pick up on the 10th,
-- bring it back on the 14th. An existing booking [start_date, end_date) clashes when
--   start_date < requested_end   (it starts before we give the item back)
--   AND end_date > requested_start (and it ends after we pick it up)
-- Cancelled bookings don't hold the item.
--
-- In the app the item id and dates are bind parameters (%s with psycopg), never pasted in.
-- With the seed data, item 42 is free in this window and item 43 is not.

SELECT NOT EXISTS (
    SELECT 1
    FROM reservations
    WHERE item_id    = 42
      AND status    <> 'cancelled'
      AND start_date < DATE '2027-03-14'
      AND end_date   > DATE '2027-03-10'
) AS is_free;
