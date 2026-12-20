/*
 Day 116 - Advanced API Performance
 PostgreSQL cache table, connection lease model, and batch-read examples.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS api_performance_lab;

CREATE TABLE IF NOT EXISTS api_performance_lab.api_cache (
    cache_key VARCHAR(240) PRIMARY KEY,
    response_payload JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expires_at TIMESTAMPTZ NOT NULL,
    hit_count BIGINT NOT NULL DEFAULT 0 CHECK (hit_count >= 0),
    CONSTRAINT cache_expiry_after_creation CHECK (expires_at > created_at)
);

CREATE TABLE IF NOT EXISTS api_performance_lab.connection_leases (
    connection_id INTEGER PRIMARY KEY CHECK (connection_id > 0),
    pool_name VARCHAR(100) NOT NULL,
    in_use BOOLEAN NOT NULL DEFAULT FALSE,
    leased_to VARCHAR(160),
    leased_at TIMESTAMPTZ,
    CONSTRAINT lease_consistency CHECK (
        (in_use AND leased_to IS NOT NULL AND leased_at IS NOT NULL)
        OR (NOT in_use AND leased_to IS NULL AND leased_at IS NULL)
    )
);

CREATE TABLE IF NOT EXISTS api_performance_lab.batch_requests (
    batch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    client_request_id UUID NOT NULL,
    item_ids BIGINT[] NOT NULL,
    batch_size INTEGER NOT NULL CHECK (batch_size BETWEEN 1 AND 500),
    requested_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO api_performance_lab.api_cache (cache_key, response_payload, expires_at)
VALUES ('product:SKU-1', '{"sku":"SKU-1","name":"Keyboard"}',
        CURRENT_TIMESTAMP + INTERVAL '10 minutes')
ON CONFLICT (cache_key) DO UPDATE
SET response_payload = EXCLUDED.response_payload, expires_at = EXCLUDED.expires_at;

INSERT INTO api_performance_lab.connection_leases
    (connection_id, pool_name, in_use, leased_to, leased_at)
VALUES (1, 'orders-db', TRUE, 'request-1001', CURRENT_TIMESTAMP),
       (2, 'orders-db', FALSE, NULL, NULL),
       (3, 'orders-db', FALSE, NULL, NULL)
ON CONFLICT (connection_id) DO UPDATE
SET in_use = EXCLUDED.in_use, leased_to = EXCLUDED.leased_to,
    leased_at = EXCLUDED.leased_at;

-- Only return unexpired cache values.
SELECT cache_key, response_payload, expires_at
FROM api_performance_lab.api_cache
WHERE cache_key = 'product:SKU-1'
  AND expires_at > CURRENT_TIMESTAMP;

-- Remove expired entries in bounded maintenance batches in production.
DELETE FROM api_performance_lab.api_cache
WHERE expires_at <= CURRENT_TIMESTAMP;

-- Observe available and leased connection capacity.
SELECT pool_name, COUNT(*) AS configured,
       COUNT(*) FILTER (WHERE in_use) AS leased,
       COUNT(*) FILTER (WHERE NOT in_use) AS available
FROM api_performance_lab.connection_leases
GROUP BY pool_name;

-- A local product catalogue keeps this lab independent from previous day folders.
CREATE TABLE IF NOT EXISTS api_performance_lab.product_catalog (
    sku VARCHAR(40) PRIMARY KEY,
    product_name VARCHAR(160) NOT NULL
);
INSERT INTO api_performance_lab.product_catalog (sku, product_name)
VALUES ('SKU-1', 'Keyboard'), ('SKU-2', 'Mouse'), ('SKU-3', 'Monitor'),
       ('SKU-4', 'Dock'), ('SKU-5', 'Webcam')
ON CONFLICT (sku) DO NOTHING;

-- Batch retrieval uses one set-oriented query rather than one query per item.
SELECT sku, product_name
FROM api_performance_lab.product_catalog
WHERE sku = ANY (ARRAY['SKU-1', 'SKU-2', 'SKU-3', 'SKU-4', 'SKU-5']::varchar[])
ORDER BY sku;

-- Record a batch request with a bounded batch size.
INSERT INTO api_performance_lab.batch_requests
    (client_request_id, item_ids, batch_size)
VALUES ('30000000-0000-0000-0000-000000000001',
        ARRAY[1, 2, 3, 4, 5]::bigint[], 5);

COMMIT;
