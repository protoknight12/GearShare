-- Module: inventory (ADR #1). Owns equipment and its condition.
-- Columns that point at users.id have no FOREIGN KEY on purpose (see db/indexing-experiment.md).

CREATE TABLE items (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        TEXT        NOT NULL,
    category    TEXT        NOT NULL,  -- e.g. 'camera', 'tripod', 'projector'
    -- Attributes that differ per category, e.g. {"sensor": "APS-C", "mount": "Sony E"}
    -- for a camera or {"lumens": 3200, "hdmi_ports": 2} for a projector.
    specs       JSONB       NOT NULL DEFAULT '{}'::jsonb
                CHECK (jsonb_typeof(specs) = 'object'),
    -- Current condition. reserve() only accepts items that are 'good'.
    condition   TEXT        NOT NULL DEFAULT 'good'
                CHECK (condition IN ('good', 'damaged', 'retired')),
    created_by  BIGINT      NOT NULL,  -- users.id of the quartermaster (no FK: other module)
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Append-only history of condition changes. items.condition is the latest value;
-- this table says when it changed, who reported it, and during which reservation.
CREATE TABLE condition_logs (
    id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    item_id         BIGINT      NOT NULL REFERENCES items (id),  -- same module, so FK is fine
    condition       TEXT        NOT NULL
                    CHECK (condition IN ('good', 'damaged', 'retired')),
    note            TEXT,
    reported_by     BIGINT      NOT NULL,  -- users.id (no FK: other module)
    reservation_id  BIGINT,                -- reservations.id when found at return (no FK: other module)
    logged_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX condition_logs_item_idx ON condition_logs (item_id, logged_at);
