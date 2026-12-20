/*
 Day 109 - Distributed Systems
 PostgreSQL replica-state and replication-event learning model.
 The tables record observed replica state; they do not configure physical replication.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS distributed_lab;

CREATE TABLE IF NOT EXISTS distributed_lab.replicas (
    replica_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    replica_name VARCHAR(80) NOT NULL UNIQUE,
    region VARCHAR(80) NOT NULL,
    is_available BOOLEAN NOT NULL DEFAULT TRUE,
    applied_version BIGINT NOT NULL DEFAULT 0 CHECK (applied_version >= 0),
    last_heartbeat TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS distributed_lab.replication_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    logical_key VARCHAR(160) NOT NULL,
    version BIGINT NOT NULL CHECK (version > 0),
    payload JSONB NOT NULL,
    committed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (logical_key, version)
);

INSERT INTO distributed_lab.replicas (replica_name, region, is_available, applied_version)
VALUES
    ('replica-a', 'ap-south-1a', TRUE, 2),
    ('replica-b', 'ap-south-1b', TRUE, 2),
    ('replica-c', 'ap-south-1c', FALSE, 1)
ON CONFLICT (replica_name) DO UPDATE
SET is_available = EXCLUDED.is_available,
    applied_version = EXCLUDED.applied_version,
    last_heartbeat = CURRENT_TIMESTAMP;

INSERT INTO distributed_lab.replication_events (logical_key, version, payload)
VALUES
    ('customer:1001', 1, '{"name":"Asha","tier":"standard"}'),
    ('customer:1001', 2, '{"name":"Asha","tier":"premium"}')
ON CONFLICT (logical_key, version) DO NOTHING;

-- Replica freshness and estimated replication lag in logical versions.
SELECT replica_name, region, is_available, applied_version,
       MAX(event.version) OVER () - applied_version AS version_lag
FROM distributed_lab.replicas replica
CROSS JOIN (SELECT COALESCE(MAX(version), 0) AS version
            FROM distributed_lab.replication_events
            WHERE logical_key = 'customer:1001') event
ORDER BY replica_name;

-- Determine whether a majority write quorum is currently reachable.
SELECT COUNT(*) FILTER (WHERE is_available) AS reachable_replicas,
       COUNT(*) AS configured_replicas,
       COUNT(*) FILTER (WHERE is_available) > COUNT(*) / 2.0 AS majority_reachable
FROM distributed_lab.replicas;

-- Latest known logical value. Consumers must still decide whether its freshness
-- meets their consistency requirement.
SELECT DISTINCT ON (logical_key)
       logical_key, version, payload, committed_at
FROM distributed_lab.replication_events
ORDER BY logical_key, version DESC;

-- Compare a strict freshness requirement with a best-effort local read policy.
SELECT replica_name,
       CASE
         WHEN NOT is_available THEN 'unavailable'
         WHEN applied_version >= 2 THEN 'eligible_for_version_2'
         ELSE 'stale_for_version_2'
       END AS read_eligibility
FROM distributed_lab.replicas
ORDER BY replica_name;

COMMIT;
