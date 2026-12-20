-- Module: reservations (ADR #1). Owns date ranges, pickups and returns.
-- item_id and user_id have no FOREIGN KEY on purpose (see db/indexing-experiment.md).

-- Availability is modelled per date range, not with a global items.status = 'reserved'
-- flag, so booking a camera for March doesn't block someone else from booking it in April.
--
-- Dates are half-open: [start_date, end_date).
--   start_date = pickup day (included)
--   end_date   = return day (not included), so the next member can pick the item up
--                on the day it comes back.
-- Two reservations overlap when: a.start_date < b.end_date AND a.end_date > b.start_date
CREATE TABLE reservations (
    id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    item_id       BIGINT      NOT NULL,  -- inventory items.id (no FK: other module)
    user_id       BIGINT      NOT NULL,  -- users users.id (no FK: other module)
    start_date    DATE        NOT NULL,
    end_date      DATE        NOT NULL,
    status        TEXT        NOT NULL DEFAULT 'confirmed'
                  CHECK (status IN ('confirmed', 'picked_up', 'returned', 'cancelled')),
    picked_up_at  TIMESTAMPTZ,
    picked_up_by  BIGINT,                -- quartermaster users.id
    returned_at   TIMESTAMPTZ,
    returned_by   BIGINT,                -- quartermaster users.id
    cancelled_at  TIMESTAMPTZ,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),

    CHECK (end_date > start_date),
    -- The timestamps must match the status they belong to.
    CHECK (status NOT IN ('picked_up', 'returned') OR picked_up_at IS NOT NULL),
    CHECK (status <> 'returned'  OR returned_at  IS NOT NULL),
    CHECK (status <> 'cancelled' OR cancelled_at IS NOT NULL)
);

-- No index on item_id / dates yet: it is added in the indexing experiment
-- (db/indexing-experiment.md) so the before/after plans can be compared.

-- Transactional outbox. reserve() inserts the reservation AND its event row in the
-- same transaction, so an event is never lost if the app restarts or Google is down.
-- A background worker reads unpublished rows, hands them to `calendar`, and sets
-- published_at. Delivery is at-least-once, so calendar must ignore duplicates.
CREATE TABLE outbox (
    id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_type    TEXT        NOT NULL,  -- e.g. 'ReservationConfirmed'
    aggregate_id  BIGINT      NOT NULL,  -- the reservation id
    -- Full event, e.g. {"reservation_id": 7, "user_id": 3, "item_id": 42,
    --   "item_name": "Sony A6400", "start_date": "2027-03-10", "end_date": "2027-03-14"}
    payload       JSONB       NOT NULL,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    published_at  TIMESTAMPTZ,
    attempts      INT         NOT NULL DEFAULT 0,
    last_error    TEXT
);

-- The worker only ever looks for unpublished rows, oldest first.
CREATE INDEX outbox_unpublished_idx ON outbox (id) WHERE published_at IS NULL;
