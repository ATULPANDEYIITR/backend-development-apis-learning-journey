/*
 Day 119 - Capstone: Production Backend Platform
 PostgreSQL schema and transactional order-creation workflow.
 Run after creating a backend_lab database:
 psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_119_capstone_production_backend_platform.sql
*/
CREATE EXTENSION IF NOT EXISTS citext;
BEGIN;
CREATE SCHEMA IF NOT EXISTS backend_capstone;

CREATE TABLE IF NOT EXISTS backend_capstone.users (
    user_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    email CITEXT NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    role VARCHAR(20) NOT NULL CHECK (role IN ('customer', 'admin', 'operator')),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS backend_capstone.products (
    sku VARCHAR(40) PRIMARY KEY,
    product_name VARCHAR(160) NOT NULL,
    price_cents INTEGER NOT NULL CHECK (price_cents >= 0),
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS backend_capstone.inventory (
    sku VARCHAR(40) PRIMARY KEY REFERENCES backend_capstone.products(sku),
    available_quantity INTEGER NOT NULL CHECK (available_quantity >= 0),
    reserved_quantity INTEGER NOT NULL DEFAULT 0 CHECK (reserved_quantity >= 0),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS backend_capstone.orders (
    order_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_id BIGINT NOT NULL REFERENCES backend_capstone.users(user_id),
    status VARCHAR(24) NOT NULL CHECK (
        status IN ('pending_payment', 'confirmed', 'cancelled', 'fulfilled')
    ),
    total_cents BIGINT NOT NULL CHECK (total_cents >= 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS backend_capstone.order_items (
    order_item_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id BIGINT NOT NULL REFERENCES backend_capstone.orders(order_id) ON DELETE CASCADE,
    sku VARCHAR(40) NOT NULL REFERENCES backend_capstone.products(sku),
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    unit_price_cents INTEGER NOT NULL CHECK (unit_price_cents >= 0),
    UNIQUE (order_id, sku)
);

CREATE TABLE IF NOT EXISTS backend_capstone.idempotency_records (
    idempotency_key VARCHAR(160) PRIMARY KEY,
    customer_id BIGINT NOT NULL REFERENCES backend_capstone.users(user_id),
    request_hash CHAR(64) NOT NULL,
    response_status INTEGER NOT NULL,
    resource_id BIGINT REFERENCES backend_capstone.orders(order_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expires_at TIMESTAMPTZ NOT NULL
);

CREATE TABLE IF NOT EXISTS backend_capstone.outbox_events (
    event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    aggregate_type VARCHAR(80) NOT NULL,
    aggregate_id BIGINT NOT NULL,
    event_type VARCHAR(120) NOT NULL,
    payload JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    published_at TIMESTAMPTZ,
    attempt_count INTEGER NOT NULL DEFAULT 0 CHECK (attempt_count >= 0)
);

CREATE TABLE IF NOT EXISTS backend_capstone.payments (
    payment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id BIGINT NOT NULL UNIQUE REFERENCES backend_capstone.orders(order_id),
    provider_reference TEXT UNIQUE,
    amount_cents BIGINT NOT NULL CHECK (amount_cents >= 0),
    status VARCHAR(20) NOT NULL CHECK (status IN ('pending', 'authorized', 'captured', 'failed', 'refunded')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO backend_capstone.users (email, password_hash, role)
VALUES ('customer@example.test', 'argon2id-demo-hash-not-a-real-credential', 'customer')
ON CONFLICT (email) DO NOTHING;

INSERT INTO backend_capstone.products (sku, product_name, price_cents)
VALUES ('SKU-1001', 'Mechanical Keyboard', 7500)
ON CONFLICT (sku) DO NOTHING;

INSERT INTO backend_capstone.inventory (sku, available_quantity, reserved_quantity)
VALUES ('SKU-1001', 10, 0)
ON CONFLICT (sku) DO NOTHING;

-- Illustrative transaction pattern. The request hash must be computed by the
-- application from a canonical request body. In production, return the stored
-- response for a matching key and reject reuse of the key with a different hash.
-- The conditional UPDATE is the concurrency-safe stock reservation guard.
WITH selected_customer AS (
    SELECT user_id FROM backend_capstone.users
    WHERE email = 'customer@example.test' AND is_active
),
reserved AS (
    UPDATE backend_capstone.inventory
    SET available_quantity = available_quantity - 2,
        reserved_quantity = reserved_quantity + 2,
        updated_at = CURRENT_TIMESTAMP
    WHERE sku = 'SKU-1001' AND available_quantity >= 2
    RETURNING sku
),
created_order AS (
    INSERT INTO backend_capstone.orders (customer_id, status, total_cents)
    SELECT selected_customer.user_id, 'pending_payment', 15000
    FROM selected_customer
    WHERE EXISTS (SELECT 1 FROM reserved)
    RETURNING order_id, customer_id, total_cents
),
created_item AS (
    INSERT INTO backend_capstone.order_items
        (order_id, sku, quantity, unit_price_cents)
    SELECT order_id, 'SKU-1001', 2, 7500
    FROM created_order
    RETURNING order_id
),
created_event AS (
    INSERT INTO backend_capstone.outbox_events
        (aggregate_type, aggregate_id, event_type, payload)
    SELECT 'order', created_order.order_id, 'order.created',
           jsonb_build_object('order_id', created_order.order_id,
                              'customer_id', created_order.customer_id,
                              'total_cents', created_order.total_cents)
    FROM created_order
    RETURNING event_id
)
SELECT created_order.order_id, created_order.total_cents, created_event.event_id
FROM created_order CROSS JOIN created_event;

-- The application must insert the idempotency record in the same transaction
-- and bind it to the created order. A separate worker publishes outbox rows.
SELECT event_id, aggregate_id, event_type, payload, attempt_count
FROM backend_capstone.outbox_events
WHERE published_at IS NULL
ORDER BY created_at
FOR UPDATE SKIP LOCKED;

-- Mark publication only after the broker acknowledges the event.
-- UPDATE backend_capstone.outbox_events
-- SET published_at = CURRENT_TIMESTAMP, attempt_count = attempt_count + 1
-- WHERE event_id = :acknowledged_event_id;

CREATE INDEX IF NOT EXISTS idx_orders_customer_created
ON backend_capstone.orders (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_outbox_pending_created
ON backend_capstone.outbox_events (created_at)
WHERE published_at IS NULL;

COMMIT;
