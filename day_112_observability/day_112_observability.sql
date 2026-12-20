/*
 Day 112 - Observability
 PostgreSQL model for structured log events and metric observations.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS observability_lab;

CREATE TABLE IF NOT EXISTS observability_lab.log_events (
    log_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    service_name VARCHAR(100) NOT NULL,
    environment VARCHAR(30) NOT NULL,
    severity VARCHAR(10) NOT NULL CHECK (severity IN ('DEBUG', 'INFO', 'WARN', 'ERROR')),
    event_name VARCHAR(120) NOT NULL,
    correlation_id UUID NOT NULL,
    trace_id VARCHAR(64),
    attributes JSONB NOT NULL DEFAULT '{}'::jsonb
);

CREATE TABLE IF NOT EXISTS observability_lab.metric_samples (
    sample_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sampled_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    service_name VARCHAR(100) NOT NULL,
    metric_name VARCHAR(120) NOT NULL,
    metric_type VARCHAR(12) NOT NULL CHECK (metric_type IN ('counter', 'gauge', 'histogram')),
    metric_value DOUBLE PRECISION NOT NULL,
    route VARCHAR(160),
    labels JSONB NOT NULL DEFAULT '{}'::jsonb,
    CONSTRAINT finite_metric_value CHECK (
        metric_value > '-Infinity'::float8 AND metric_value < 'Infinity'::float8
    )
);

INSERT INTO observability_lab.log_events
    (service_name, environment, severity, event_name, correlation_id, trace_id, attributes)
VALUES
    ('orders-api', 'development', 'INFO', 'order.accepted',
     '10000000-0000-0000-0000-000000000001', 'trace-7f2a',
     '{"order_id":"ORD-1001","status":201}'::jsonb),
    ('orders-api', 'development', 'WARN', 'authentication.rejected',
     '10000000-0000-0000-0000-000000000001', 'trace-7f2a',
     '{"reason":"expired token","authorization":"[REDACTED]"}'::jsonb);

INSERT INTO observability_lab.metric_samples
    (service_name, metric_name, metric_type, metric_value, route, labels)
VALUES
    ('orders-api', 'http_requests_total', 'counter', 1, '/orders', '{"status":"201"}'),
    ('orders-api', 'http_requests_total', 'counter', 1, '/orders', '{"status":"503"}'),
    ('orders-api', 'http_request_duration_ms', 'histogram', 185, '/orders', '{"status":"201"}');

-- Follow a single request across service logs using its correlation identifier.
SELECT occurred_at, service_name, severity, event_name, attributes
FROM observability_lab.log_events
WHERE correlation_id = '10000000-0000-0000-0000-000000000001'
ORDER BY occurred_at, log_id;

-- Group request outcomes without relying on free-form message text.
SELECT service_name, route,
       SUM(metric_value) FILTER (WHERE labels->>'status' = '201') AS successful,
       SUM(metric_value) FILTER (WHERE labels->>'status' = '503') AS unavailable
FROM observability_lab.metric_samples
WHERE metric_name = 'http_requests_total'
GROUP BY service_name, route;

-- High-severity event volume in the most recent hour.
SELECT service_name, severity, COUNT(*) AS event_count
FROM observability_lab.log_events
WHERE occurred_at >= CURRENT_TIMESTAMP - INTERVAL '1 hour'
GROUP BY service_name, severity
ORDER BY service_name, severity;

CREATE INDEX IF NOT EXISTS idx_log_correlation_time
ON observability_lab.log_events (correlation_id, occurred_at);
CREATE INDEX IF NOT EXISTS idx_log_attributes_gin
ON observability_lab.log_events USING GIN (attributes);

COMMIT;
