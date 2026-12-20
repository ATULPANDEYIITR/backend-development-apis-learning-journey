/*
 Day 117 - High Availability
 PostgreSQL model for cluster members, replication health, backups, and failover.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS ha_lab;

CREATE TABLE IF NOT EXISTS ha_lab.cluster_nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(100) NOT NULL,
    node_name VARCHAR(100) NOT NULL,
    node_role VARCHAR(12) NOT NULL CHECK (node_role IN ('primary', 'standby')),
    region VARCHAR(80) NOT NULL,
    is_healthy BOOLEAN NOT NULL DEFAULT TRUE,
    replication_lag_seconds NUMERIC(10,3) NOT NULL DEFAULT 0
        CHECK (replication_lag_seconds >= 0),
    last_heartbeat TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (cluster_name, node_name)
);

CREATE TABLE IF NOT EXISTS ha_lab.failover_events (
    failover_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(100) NOT NULL,
    old_primary VARCHAR(100) NOT NULL,
    new_primary VARCHAR(100) NOT NULL,
    detected_at TIMESTAMPTZ NOT NULL,
    promoted_at TIMESTAMPTZ NOT NULL,
    estimated_rpo_seconds NUMERIC(10,3) NOT NULL CHECK (estimated_rpo_seconds >= 0),
    estimated_rto_seconds NUMERIC(10,3) NOT NULL CHECK (estimated_rto_seconds >= 0),
    outcome VARCHAR(12) NOT NULL CHECK (outcome IN ('success', 'failed', 'reverted'))
);

CREATE TABLE IF NOT EXISTS ha_lab.backup_runs (
    backup_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(100) NOT NULL,
    backup_type VARCHAR(20) NOT NULL CHECK (backup_type IN ('full', 'incremental', 'wal_archive')),
    started_at TIMESTAMPTZ NOT NULL,
    completed_at TIMESTAMPTZ,
    restore_tested_at TIMESTAMPTZ,
    storage_uri TEXT NOT NULL,
    CHECK (completed_at IS NULL OR completed_at >= started_at)
);

INSERT INTO ha_lab.cluster_nodes
    (cluster_name, node_name, node_role, region, is_healthy, replication_lag_seconds)
VALUES
    ('orders-db', 'db-primary', 'primary', 'ap-south-1a', FALSE, 0),
    ('orders-db', 'db-standby-a', 'standby', 'ap-south-1b', TRUE, 2.0),
    ('orders-db', 'db-standby-b', 'standby', 'ap-south-1c', TRUE, 0.5)
ON CONFLICT (cluster_name, node_name) DO UPDATE
SET node_role = EXCLUDED.node_role, is_healthy = EXCLUDED.is_healthy,
    replication_lag_seconds = EXCLUDED.replication_lag_seconds,
    last_heartbeat = CURRENT_TIMESTAMP;

-- Rank eligible standby candidates by health and replication lag.
SELECT node_name, region, replication_lag_seconds,
       ROW_NUMBER() OVER (ORDER BY replication_lag_seconds, node_name) AS promotion_rank
FROM ha_lab.cluster_nodes
WHERE cluster_name = 'orders-db'
  AND node_role = 'standby'
  AND is_healthy
  AND replication_lag_seconds <= 5;

-- Record a simulated successful promotion and its estimated recovery objectives.
INSERT INTO ha_lab.failover_events
    (cluster_name, old_primary, new_primary, detected_at, promoted_at,
     estimated_rpo_seconds, estimated_rto_seconds, outcome)
VALUES ('orders-db', 'db-primary', 'db-standby-b',
        CURRENT_TIMESTAMP - INTERVAL '12 seconds', CURRENT_TIMESTAMP,
        0.5, 12, 'success');

-- Review recent failover outcomes and measured RTO/RPO.
SELECT cluster_name, old_primary, new_primary, outcome,
       estimated_rpo_seconds, estimated_rto_seconds, detected_at, promoted_at
FROM ha_lab.failover_events
ORDER BY detected_at DESC;

-- Backup inventory with restore-test age.
SELECT cluster_name, backup_type, completed_at, restore_tested_at,
       CURRENT_TIMESTAMP - restore_tested_at AS time_since_restore_test
FROM ha_lab.backup_runs
ORDER BY completed_at DESC NULLS LAST;

COMMIT;
