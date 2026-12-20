/*
 Day 113 - Monitoring
 PostgreSQL metric samples, service objectives, and alert evaluation.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS monitoring_lab;

CREATE TABLE IF NOT EXISTS monitoring_lab.metric_samples (
    sample_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_name VARCHAR(100) NOT NULL,
    sampled_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    route_template VARCHAR(160) NOT NULL,
    latency_ms NUMERIC(12,3) NOT NULL CHECK (latency_ms >= 0),
    status_code INTEGER NOT NULL CHECK (status_code BETWEEN 100 AND 599),
    active_requests INTEGER NOT NULL CHECK (active_requests >= 0),
    request_capacity INTEGER NOT NULL CHECK (request_capacity > 0)
);

CREATE TABLE IF NOT EXISTS monitoring_lab.service_objectives (
    objective_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_name VARCHAR(100) NOT NULL,
    objective_name VARCHAR(120) NOT NULL,
    target_value NUMERIC(8,3) NOT NULL,
    unit VARCHAR(30) NOT NULL,
    measurement_window INTERVAL NOT NULL,
    UNIQUE (service_name, objective_name)
);

CREATE TABLE IF NOT EXISTS monitoring_lab.alert_events (
    alert_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_name VARCHAR(100) NOT NULL,
    alert_name VARCHAR(120) NOT NULL,
    severity VARCHAR(10) NOT NULL CHECK (severity IN ('warning', 'critical')),
    observed_value NUMERIC(12,3) NOT NULL,
    threshold_value NUMERIC(12,3) NOT NULL,
    fired_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    resolved_at TIMESTAMPTZ
);

INSERT INTO monitoring_lab.metric_samples
    (service_name, route_template, latency_ms, status_code, active_requests, request_capacity)
VALUES
    ('orders-api', '/orders', 80, 200, 30, 100),
    ('orders-api', '/orders', 120, 200, 45, 100),
    ('orders-api', '/orders', 640, 503, 92, 100),
    ('orders-api', '/orders', 510, 200, 88, 100),
    ('orders-api', '/orders', 95, 201, 70, 100),
    ('orders-api', '/orders', 720, 500, 96, 100);

INSERT INTO monitoring_lab.service_objectives
    (service_name, objective_name, target_value, unit, measurement_window)
VALUES
    ('orders-api', 'availability', 99.9, 'percent', INTERVAL '30 days'),
    ('orders-api', 'p95_latency', 500, 'milliseconds', INTERVAL '5 minutes'),
    ('orders-api', 'server_error_rate', 2, 'percent', INTERVAL '5 minutes')
ON CONFLICT (service_name, objective_name) DO UPDATE
SET target_value = EXCLUDED.target_value, unit = EXCLUDED.unit;

-- Calculate latency, throughput, error rate, and maximum concurrency saturation.
WITH ordered AS (
    SELECT *,
           PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY latency_ms)
               OVER (PARTITION BY service_name, route_template) AS p50_ms,
           PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY latency_ms)
               OVER (PARTITION BY service_name, route_template) AS p95_ms
    FROM monitoring_lab.metric_samples
)
SELECT service_name, route_template, COUNT(*) AS request_count,
       ROUND(COUNT(*) / 10.0, 2) AS requests_per_second,
       MAX(p50_ms) AS p50_latency_ms,
       MAX(p95_ms) AS p95_latency_ms,
       ROUND(100.0 * COUNT(*) FILTER (WHERE status_code >= 500) / COUNT(*), 2)
           AS error_rate_percent,
       ROUND(MAX(100.0 * active_requests / request_capacity), 2)
           AS max_saturation_percent
FROM ordered
GROUP BY service_name, route_template;

-- Store alert events from the current sample window.
INSERT INTO monitoring_lab.alert_events
    (service_name, alert_name, severity, observed_value, threshold_value)
SELECT service_name, 'HIGH_P95_LATENCY', 'warning', p95_ms, 500
FROM (
    SELECT service_name,
           PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY latency_ms) AS p95_ms
    FROM monitoring_lab.metric_samples
    GROUP BY service_name
) latency
WHERE p95_ms > 500;

SELECT service_name, alert_name, severity, observed_value, threshold_value, fired_at
FROM monitoring_lab.alert_events
WHERE resolved_at IS NULL
ORDER BY fired_at DESC;

COMMIT;
