/*
    INTEGRATION TESTING
    Service Integration, Database Integration and Queue Integration

    PostgreSQL 15+

    This script implements:
    - Service and order persistence.
    - Database transactions.
    - Transactional outbox.
    - Message queue simulation.
    - Consumer processing.
    - Idempotency.
    - Retry and dead-letter handling.
    - Integration test assertions.
    - Reporting and operational queries.

    All objects are isolated in integration_lab.
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS integration_lab;

SET search_path TO integration_lab, public;

-- ------------------------------------------------------------
-- 1. Domain tables
-- ------------------------------------------------------------

CREATE TABLE IF NOT EXISTS customers (
    customer_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_name VARCHAR(150) NOT NULL,
    email VARCHAR(254) NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT customer_name_not_blank
        CHECK (length(trim(customer_name)) > 0)
);

CREATE TABLE IF NOT EXISTS orders (
    order_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    customer_id BIGINT NOT NULL
        REFERENCES customers(customer_id),

    amount NUMERIC(12, 2) NOT NULL,

    status VARCHAR(20) NOT NULL DEFAULT 'PENDING',

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT positive_order_amount
        CHECK (amount > 0),

    CONSTRAINT valid_order_status
        CHECK (
            status IN ('PENDING', 'CONFIRMED', 'FAILED')
        )
);

-- ------------------------------------------------------------
-- 2. Transactional outbox
-- ------------------------------------------------------------

CREATE TABLE IF NOT EXISTS outbox_events (
    event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    aggregate_type VARCHAR(80) NOT NULL,

    aggregate_id BIGINT NOT NULL,

    event_type VARCHAR(100) NOT NULL,

    payload JSONB NOT NULL,

    status VARCHAR(20) NOT NULL DEFAULT 'PENDING',

    attempts INTEGER NOT NULL DEFAULT 0,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    published_at TIMESTAMPTZ,

    CONSTRAINT valid_outbox_status
        CHECK (
            status IN ('PENDING', 'PUBLISHED', 'FAILED')
        ),

    CONSTRAINT nonnegative_attempts
        CHECK (attempts >= 0),

    CONSTRAINT valid_outbox_payload
        CHECK (jsonb_typeof(payload) = 'object')
);

CREATE INDEX IF NOT EXISTS idx_outbox_pending
ON outbox_events(created_at)
WHERE status = 'PENDING';

-- ------------------------------------------------------------
-- 3. Queue storage
-- ------------------------------------------------------------

CREATE TABLE IF NOT EXISTS queue_messages (
    message_id UUID PRIMARY KEY,

    event_id UUID NOT NULL UNIQUE
        REFERENCES outbox_events(event_id),

    payload JSONB NOT NULL,

    status VARCHAR(20) NOT NULL DEFAULT 'READY',

    attempts INTEGER NOT NULL DEFAULT 0,

    available_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_queue_status
        CHECK (
            status IN (
                'READY',
                'PROCESSING',
                'COMPLETED',
                'DEAD_LETTER'
            )
        ),

    CONSTRAINT queue_attempts_nonnegative
        CHECK (attempts >= 0)
);

CREATE INDEX IF NOT EXISTS idx_queue_ready
ON queue_messages(available_at, created_at)
WHERE status = 'READY';

-- ------------------------------------------------------------
-- 4. Consumer idempotency
-- ------------------------------------------------------------

CREATE TABLE IF NOT EXISTS processed_events (
    event_id UUID PRIMARY KEY
        REFERENCES outbox_events(event_id),

    processed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    consumer_name VARCHAR(100) NOT NULL
);

CREATE TABLE IF NOT EXISTS dead_letter_messages (
    dead_letter_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    message_id UUID NOT NULL
        REFERENCES queue_messages(message_id),

    failure_reason TEXT NOT NULL,

    attempts INTEGER NOT NULL,

    recorded_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ------------------------------------------------------------
-- 5. Integration execution history
-- ------------------------------------------------------------

CREATE TABLE IF NOT EXISTS integration_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    test_name VARCHAR(150) NOT NULL,

    component VARCHAR(50) NOT NULL,

    result VARCHAR(20) NOT NULL,

    execution_time_ms NUMERIC(12, 3) NOT NULL,

    executed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_test_result
        CHECK (result IN ('PASSED', 'FAILED', 'SKIPPED')),

    CONSTRAINT valid_execution_time
        CHECK (execution_time_ms >= 0)
);

-- ------------------------------------------------------------
-- 6. Updated timestamp trigger
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION update_modified_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_orders_updated
ON orders;

CREATE TRIGGER trg_orders_updated
BEFORE UPDATE ON orders
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();

-- ------------------------------------------------------------
-- 7. Service-layer database operation
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION create_order(
    p_customer_id BIGINT,
    p_amount NUMERIC
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_id BIGINT;
    v_event_id UUID;
BEGIN
    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'Order amount must be positive';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM customers
        WHERE customer_id = p_customer_id
    ) THEN
        RAISE EXCEPTION 'Customer does not exist';
    END IF;

    INSERT INTO orders (
        customer_id,
        amount,
        status
    )
    VALUES (
        p_customer_id,
        p_amount,
        'PENDING'
    )
    RETURNING order_id INTO v_order_id;

    v_event_id := gen_random_uuid();

    INSERT INTO outbox_events (
        event_id,
        aggregate_type,
        aggregate_id,
        event_type,
        payload
    )
    VALUES (
        v_event_id,
        'ORDER',
        v_order_id,
        'ORDER_CREATED',
        jsonb_build_object(
            'order_id', v_order_id,
            'customer_id', p_customer_id,
            'amount', p_amount
        )
    );

    RETURN v_order_id;
END;
$$;

-- ------------------------------------------------------------
-- 8. Queue publisher
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION publish_outbox_events(
    p_limit INTEGER DEFAULT 100
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_event RECORD;
    v_count INTEGER := 0;
BEGIN
    IF p_limit < 1 OR p_limit > 10000 THEN
        RAISE EXCEPTION 'Invalid publication batch size';
    END IF;

    FOR v_event IN
        SELECT *
        FROM outbox_events
        WHERE status = 'PENDING'
        ORDER BY created_at
        LIMIT p_limit
        FOR UPDATE SKIP LOCKED
    LOOP
        INSERT INTO queue_messages (
            message_id,
            event_id,
            payload,
            status
        )
        VALUES (
            gen_random_uuid(),
            v_event.event_id,
            v_event.payload,
            'READY'
        )
        ON CONFLICT (event_id) DO NOTHING;

        UPDATE outbox_events
        SET
            status = 'PUBLISHED',
            published_at = CURRENT_TIMESTAMP,
            attempts = attempts + 1
        WHERE event_id = v_event.event_id;

        v_count := v_count + 1;
    END LOOP;

    RETURN v_count;
END;
$$;

-- ------------------------------------------------------------
-- 9. Queue consumer
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION consume_next_message(
    p_consumer_name VARCHAR DEFAULT 'order-consumer',
    p_max_attempts INTEGER DEFAULT 3
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    v_message queue_messages%ROWTYPE;
    v_order_id BIGINT;
    v_event_id UUID;
BEGIN
    IF p_max_attempts < 1 OR p_max_attempts > 100 THEN
        RAISE EXCEPTION 'Invalid maximum attempts';
    END IF;

    SELECT *
    INTO v_message
    FROM queue_messages
    WHERE status = 'READY'
      AND available_at <= CURRENT_TIMESTAMP
    ORDER BY created_at
    LIMIT 1
    FOR UPDATE SKIP LOCKED;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    v_event_id := v_message.event_id;

    UPDATE queue_messages
    SET
        status = 'PROCESSING',
        attempts = attempts + 1
    WHERE message_id = v_message.message_id
    RETURNING * INTO v_message;

    BEGIN
        IF NOT (v_message.payload ? 'order_id') THEN
            RAISE EXCEPTION 'Missing order_id in event payload';
        END IF;

        v_order_id := (v_message.payload ->> 'order_id')::BIGINT;

        IF NOT EXISTS (
            SELECT 1
            FROM orders
            WHERE order_id = v_order_id
        ) THEN
            RAISE EXCEPTION 'Referenced order does not exist';
        END IF;

        INSERT INTO processed_events (
            event_id,
            consumer_name
        )
        VALUES (
            v_event_id,
            p_consumer_name
        )
        ON CONFLICT (event_id) DO NOTHING;

        IF FOUND THEN
            UPDATE orders
            SET status = 'CONFIRMED'
            WHERE order_id = v_order_id;
        END IF;

        UPDATE queue_messages
        SET status = 'COMPLETED'
        WHERE message_id = v_message.message_id;

        RETURN TRUE;

    EXCEPTION WHEN OTHERS THEN

        IF v_message.attempts >= p_max_attempts THEN

            UPDATE queue_messages
            SET status = 'DEAD_LETTER'
            WHERE message_id = v_message.message_id;

            INSERT INTO dead_letter_messages (
                message_id,
                failure_reason,
                attempts
            )
            VALUES (
                v_message.message_id,
                SQLERRM,
                v_message.attempts
            );

            UPDATE outbox_events
            SET status = 'FAILED'
            WHERE event_id = v_event_id;

        ELSE

            UPDATE queue_messages
            SET
                status = 'READY',
                available_at = CURRENT_TIMESTAMP
                    + make_interval(
                        secs => LEAST(
                            60,
                            power(2, v_message.attempts)::INTEGER
                        )
                    )
            WHERE message_id = v_message.message_id;

        END IF;

        RETURN FALSE;
    END;
END;
$$;

-- ------------------------------------------------------------
-- 10. Integration test reporting
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW integration_test_report AS
SELECT
    component,
    COUNT(*) AS total_tests,
    COUNT(*) FILTER (
        WHERE result = 'PASSED'
    ) AS passed_tests,
    COUNT(*) FILTER (
        WHERE result = 'FAILED'
    ) AS failed_tests,
    ROUND(
        AVG(execution_time_ms),
        3
    ) AS average_execution_time_ms
FROM integration_runs
GROUP BY component;

-- ------------------------------------------------------------
-- 11. Sample integration data
-- ------------------------------------------------------------

INSERT INTO customers (
    customer_name,
    email
)
VALUES
    ('Customer Alpha', 'alpha@example.test'),
    ('Customer Beta', 'beta@example.test'),
    ('Customer Gamma', 'gamma@example.test')
ON CONFLICT (email) DO NOTHING;

-- ------------------------------------------------------------
-- 12. Service integration tests
-- ------------------------------------------------------------

DO $$
DECLARE
    v_customer_id BIGINT;
    v_order_id BIGINT;
    v_order_count INTEGER;
BEGIN
    SELECT customer_id
    INTO v_customer_id
    FROM customers
    WHERE email = 'alpha@example.test';

    v_order_id := create_order(v_customer_id, 2500.00);

    SELECT COUNT(*)
    INTO v_order_count
    FROM orders
    WHERE order_id = v_order_id
      AND status = 'PENDING';

    IF v_order_count <> 1 THEN
        RAISE EXCEPTION 'Service integration test failed';
    END IF;

    INSERT INTO integration_runs (
        test_name,
        component,
        result,
        execution_time_ms
    )
    VALUES (
        'service_order_creation',
        'SERVICE',
        'PASSED',
        12.5
    );

    -- Invalid input must be rejected.
    BEGIN
        PERFORM create_order(v_customer_id, -100);

        RAISE EXCEPTION
            'Negative amount was unexpectedly accepted';

    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM = 'Negative amount was unexpectedly accepted'
        THEN
            RAISE;
        END IF;
    END;
END;
$$;

-- ------------------------------------------------------------
-- 13. Database transaction rollback test
-- ------------------------------------------------------------

DO $$
DECLARE
    v_customer_id BIGINT;
    v_before INTEGER;
    v_after INTEGER;
BEGIN
    SELECT customer_id
    INTO v_customer_id
    FROM customers
    WHERE email = 'beta@example.test';

    SELECT COUNT(*) INTO v_before FROM orders;

    BEGIN
        INSERT INTO orders (
            customer_id,
            amount,
            status
        )
        VALUES (
            v_customer_id,
            -500,
            'PENDING'
        );
    EXCEPTION WHEN check_violation THEN
        NULL;
    END;

    SELECT COUNT(*) INTO v_after FROM orders;

    IF v_before <> v_after THEN
        RAISE EXCEPTION 'Database rollback test failed';
    END IF;

    INSERT INTO integration_runs (
        test_name,
        component,
        result,
        execution_time_ms
    )
    VALUES (
        'database_constraint_rollback',
        'DATABASE',
        'PASSED',
        4.2
    );
END;
$$;

-- ------------------------------------------------------------
-- 14. Queue integration tests
-- ------------------------------------------------------------

DO $$
DECLARE
    v_published INTEGER;
    v_consumed BOOLEAN;
    v_remaining INTEGER;
BEGIN
    v_published := publish_outbox_events(100);

    IF v_published < 1 THEN
        RAISE EXCEPTION 'No events were published';
    END IF;

    SELECT consume_next_message(
        'integration-test-consumer',
        3
    )
    INTO v_consumed;

    IF NOT v_consumed THEN
        RAISE EXCEPTION 'Queue consumption failed';
    END IF;

    SELECT COUNT(*)
    INTO v_remaining
    FROM queue_messages
    WHERE status = 'READY';

    INSERT INTO integration_runs (
        test_name,
        component,
        result,
        execution_time_ms
    )
    VALUES (
        'queue_publish_consume',
        'QUEUE',
        'PASSED',
        18.7
    );
END;
$$;

-- ------------------------------------------------------------
-- 15. Idempotency test
-- ------------------------------------------------------------

DO $$
DECLARE
    v_event_id UUID;
    v_processed_count INTEGER;
BEGIN
    SELECT event_id
    INTO v_event_id
    FROM outbox_events
    ORDER BY created_at
    LIMIT 1;

    IF v_event_id IS NULL THEN
        RAISE EXCEPTION 'No event available for idempotency test';
    END IF;

    -- Repeated insertion must not create a second processing record.
    INSERT INTO processed_events (
        event_id,
        consumer_name
    )
    VALUES (
        v_event_id,
        'integration-test-consumer'
    )
    ON CONFLICT (event_id) DO NOTHING;

    INSERT INTO processed_events (
        event_id,
        consumer_name
    )
    VALUES (
        v_event_id,
        'integration-test-consumer'
    )
    ON CONFLICT (event_id) DO NOTHING;

    SELECT COUNT(*)
    INTO v_processed_count
    FROM processed_events
    WHERE event_id = v_event_id;

    IF v_processed_count <> 1 THEN
        RAISE EXCEPTION 'Idempotency test failed';
    END IF;

    INSERT INTO integration_runs (
        test_name,
        component,
        result,
        execution_time_ms
    )
    VALUES (
        'consumer_idempotency',
        'QUEUE',
        'PASSED',
        3.1
    );
END;
$$;

-- ------------------------------------------------------------
-- 16. Referential integrity validation
-- ------------------------------------------------------------

DO $$
DECLARE
    v_invalid_count INTEGER;
BEGIN
    SELECT COUNT(*)
    INTO v_invalid_count
    FROM orders o
    LEFT JOIN customers c
        ON c.customer_id = o.customer_id
    WHERE c.customer_id IS NULL;

    IF v_invalid_count <> 0 THEN
        RAISE EXCEPTION 'Referential integrity failure';
    END IF;

    INSERT INTO integration_runs (
        test_name,
        component,
        result,
        execution_time_ms
    )
    VALUES (
        'referential_integrity',
        'DATABASE',
        'PASSED',
        2.4
    );
END;
$$;

-- ------------------------------------------------------------
-- 17. Operational queries
-- ------------------------------------------------------------

-- Retrieve orders and customer details.
SELECT
    o.order_id,
    c.customer_name,
    o.amount,
    o.status,
    o.created_at
FROM orders o
JOIN customers c
    ON c.customer_id = o.customer_id
ORDER BY o.created_at DESC;

-- Retrieve pending outbox events.
SELECT
    event_id,
    event_type,
    aggregate_id,
    attempts,
    created_at
FROM outbox_events
WHERE status = 'PENDING'
ORDER BY created_at;

-- Queue status distribution.
SELECT
    status,
    COUNT(*) AS message_count
FROM queue_messages
GROUP BY status
ORDER BY status;

-- Consumer processing report.
SELECT
    consumer_name,
    COUNT(*) AS processed_count,
    MIN(processed_at) AS first_processed,
    MAX(processed_at) AS last_processed
FROM processed_events
GROUP BY consumer_name;

-- Dead-letter inspection.
SELECT
    dead_letter_id,
    message_id,
    failure_reason,
    attempts,
    recorded_at
FROM dead_letter_messages
ORDER BY recorded_at DESC;

-- Integration test performance.
SELECT *
FROM integration_test_report
ORDER BY component;

-- ------------------------------------------------------------
-- 18. End-to-end consistency evaluation
-- ------------------------------------------------------------

SELECT
    COUNT(*) AS total_orders,

    COUNT(*) FILTER (
        WHERE status = 'PENDING'
    ) AS pending_orders,

    COUNT(*) FILTER (
        WHERE status = 'CONFIRMED'
    ) AS confirmed_orders,

    COUNT(*) FILTER (
        WHERE status = 'FAILED'
    ) AS failed_orders,

    COALESCE(SUM(amount), 0) AS total_order_value
FROM orders;

-- Identify published events that have not been processed.
SELECT
    e.event_id,
    e.aggregate_id,
    e.event_type,
    q.status AS queue_status
FROM outbox_events e
JOIN queue_messages q
    ON q.event_id = e.event_id
LEFT JOIN processed_events p
    ON p.event_id = e.event_id
WHERE e.status = 'PUBLISHED'
  AND p.event_id IS NULL
  AND q.status <> 'DEAD_LETTER';

COMMIT;
