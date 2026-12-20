/*
 Day 114 - Distributed Tracing
 PostgreSQL trace and span storage with parent-child relationships.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS tracing_lab;

CREATE TABLE IF NOT EXISTS tracing_lab.traces (
    trace_id UUID PRIMARY KEY,
    root_operation VARCHAR(160) NOT NULL,
    started_at TIMESTAMPTZ NOT NULL,
    completed_at TIMESTAMPTZ,
    outcome VARCHAR(12) NOT NULL CHECK (outcome IN ('success', 'error', 'unknown'))
);

CREATE TABLE IF NOT EXISTS tracing_lab.spans (
    span_id UUID PRIMARY KEY,
    trace_id UUID NOT NULL REFERENCES tracing_lab.traces(trace_id) ON DELETE CASCADE,
    parent_span_id UUID REFERENCES tracing_lab.spans(span_id) ON DELETE SET NULL,
    service_name VARCHAR(100) NOT NULL,
    operation_name VARCHAR(160) NOT NULL,
    started_at TIMESTAMPTZ NOT NULL,
    ended_at TIMESTAMPTZ,
    status VARCHAR(12) NOT NULL CHECK (status IN ('ok', 'error', 'unset')),
    attributes JSONB NOT NULL DEFAULT '{}'::jsonb,
    CONSTRAINT valid_span_duration CHECK (ended_at IS NULL OR ended_at >= started_at)
);

INSERT INTO tracing_lab.traces (trace_id, root_operation, started_at, completed_at, outcome)
VALUES ('20000000-0000-0000-0000-000000000001', 'POST /orders',
        CURRENT_TIMESTAMP - INTERVAL '60 milliseconds',
        CURRENT_TIMESTAMP, 'success')
ON CONFLICT (trace_id) DO NOTHING;

INSERT INTO tracing_lab.spans
    (span_id, trace_id, parent_span_id, service_name, operation_name,
     started_at, ended_at, status, attributes)
VALUES
    ('21000000-0000-0000-0000-000000000001',
     '20000000-0000-0000-0000-000000000001', NULL,
     'api-gateway', 'POST /orders',
     CURRENT_TIMESTAMP - INTERVAL '60 milliseconds', CURRENT_TIMESTAMP, 'ok', '{"http.method":"POST"}'),
    ('21000000-0000-0000-0000-000000000002',
     '20000000-0000-0000-0000-000000000001',
     '21000000-0000-0000-0000-000000000001',
     'identity', 'validate-token',
     CURRENT_TIMESTAMP - INTERVAL '58 milliseconds',
     CURRENT_TIMESTAMP - INTERVAL '52 milliseconds', 'ok', '{"auth.type":"bearer"}'),
    ('21000000-0000-0000-0000-000000000003',
     '20000000-0000-0000-0000-000000000001',
     '21000000-0000-0000-0000-000000000001',
     'inventory', 'reserve-stock',
     CURRENT_TIMESTAMP - INTERVAL '50 milliseconds',
     CURRENT_TIMESTAMP - INTERVAL '22 milliseconds', 'ok', '{"sku":"SKU-1001"}'),
    ('21000000-0000-0000-0000-000000000004',
     '20000000-0000-0000-0000-000000000001',
     '21000000-0000-0000-0000-000000000001',
     'orders', 'insert-order',
     CURRENT_TIMESTAMP - INTERVAL '20 milliseconds',
     CURRENT_TIMESTAMP - INTERVAL '5 milliseconds', 'ok', '{"database":"postgres"}')
ON CONFLICT (span_id) DO NOTHING;

-- Reconstruct the waterfall for one trace.
SELECT service_name, operation_name, parent_span_id,
       ROUND(EXTRACT(EPOCH FROM (ended_at - started_at)) * 1000, 2) AS duration_ms,
       status, attributes
FROM tracing_lab.spans
WHERE trace_id = '20000000-0000-0000-0000-000000000001'
ORDER BY started_at;

-- Identify slow spans and the service responsible for the longest operation.
SELECT trace_id, service_name, operation_name,
       EXTRACT(EPOCH FROM (ended_at - started_at)) * 1000 AS duration_ms
FROM tracing_lab.spans
WHERE ended_at IS NOT NULL
ORDER BY duration_ms DESC
LIMIT 10;

CREATE INDEX IF NOT EXISTS idx_spans_trace_start
ON tracing_lab.spans (trace_id, started_at);
CREATE INDEX IF NOT EXISTS idx_spans_attributes
ON tracing_lab.spans USING GIN (attributes);

COMMIT;
