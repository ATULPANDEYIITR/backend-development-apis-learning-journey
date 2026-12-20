/*
 Day 115 - Performance Engineering
 PostgreSQL query-plan lab: compare scan and indexed lookup.
 The data is generated locally so that EXPLAIN ANALYZE has representative rows.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS performance_lab;

CREATE TABLE IF NOT EXISTS performance_lab.customers (
    customer_id BIGINT PRIMARY KEY,
    email TEXT NOT NULL UNIQUE,
    customer_name TEXT NOT NULL,
    region VARCHAR(40) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO performance_lab.customers
    (customer_id, email, customer_name, region)
SELECT id,
       'customer-' || id || '@example.test',
       'Customer ' || id,
       CASE WHEN id % 4 = 0 THEN 'north'
            WHEN id % 4 = 1 THEN 'south'
            WHEN id % 4 = 2 THEN 'east'
            ELSE 'west' END
FROM generate_series(1, 20000) AS id
ON CONFLICT (customer_id) DO NOTHING;

ANALYZE performance_lab.customers;

-- Inspect a selective lookup using the primary-key index.
EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
SELECT customer_id, email, customer_name
FROM performance_lab.customers
WHERE customer_id = 19999;

-- Inspect a non-selective query. PostgreSQL may correctly choose a sequential scan.
EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
SELECT customer_id, customer_name
FROM performance_lab.customers
WHERE region = 'north';

-- A composite index may support filtering and ordered retrieval together.
CREATE INDEX IF NOT EXISTS idx_customers_region_created
ON performance_lab.customers (region, created_at DESC);

EXPLAIN (ANALYZE, BUFFERS)
SELECT customer_id, customer_name, created_at
FROM performance_lab.customers
WHERE region = 'north'
ORDER BY created_at DESC
LIMIT 100;

-- Check relation size and index size before assuming an index is free.
SELECT
    pg_size_pretty(pg_relation_size('performance_lab.customers')) AS table_size,
    pg_size_pretty(pg_indexes_size('performance_lab.customers')) AS indexes_size;

COMMIT;
