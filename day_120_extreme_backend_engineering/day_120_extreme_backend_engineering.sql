/*
 Day 120 - Extreme Backend Engineering
 PostgreSQL production-readiness controls, failure drills, and risk register.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS extreme_backend_lab;

CREATE TABLE IF NOT EXISTS extreme_backend_lab.readiness_controls (
    control_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    control_name VARCHAR(180) NOT NULL UNIQUE,
    category VARCHAR(40) NOT NULL,
    weight INTEGER NOT NULL CHECK (weight > 0),
    is_critical BOOLEAN NOT NULL DEFAULT FALSE,
    passed BOOLEAN NOT NULL DEFAULT FALSE,
    evidence_uri TEXT,
    assessed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    owner_team VARCHAR(100) NOT NULL
);

CREATE TABLE IF NOT EXISTS extreme_backend_lab.failure_drills (
    drill_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    scenario_name VARCHAR(160) NOT NULL,
    expected_result TEXT NOT NULL,
    observed_result TEXT NOT NULL,
    passed BOOLEAN GENERATED ALWAYS AS (expected_result = observed_result) STORED,
    executed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    environment VARCHAR(40) NOT NULL
);

CREATE TABLE IF NOT EXISTS extreme_backend_lab.risk_register (
    risk_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    risk_name VARCHAR(180) NOT NULL,
    category VARCHAR(40) NOT NULL,
    likelihood INTEGER NOT NULL CHECK (likelihood BETWEEN 1 AND 5),
    impact INTEGER NOT NULL CHECK (impact BETWEEN 1 AND 5),
    mitigation TEXT NOT NULL,
    owner_team VARCHAR(100) NOT NULL,
    status VARCHAR(20) NOT NULL CHECK (status IN ('open', 'mitigating', 'accepted', 'closed'))
);

CREATE TABLE IF NOT EXISTS extreme_backend_lab.recovery_tests (
    recovery_test_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    backup_reference TEXT NOT NULL,
    restore_started_at TIMESTAMPTZ NOT NULL,
    restore_completed_at TIMESTAMPTZ,
    target_rpo_minutes INTEGER NOT NULL CHECK (target_rpo_minutes >= 0),
    observed_rpo_minutes INTEGER,
    target_rto_minutes INTEGER NOT NULL CHECK (target_rto_minutes > 0),
    observed_rto_minutes INTEGER,
    restore_verified BOOLEAN NOT NULL DEFAULT FALSE,
    CHECK (restore_completed_at IS NULL OR restore_completed_at >= restore_started_at)
);

INSERT INTO extreme_backend_lab.readiness_controls
    (control_name, category, weight, is_critical, passed, owner_team)
VALUES
    ('Token validation and resource authorization', 'security', 10, TRUE, TRUE, 'Platform'),
    ('TLS and managed secret rotation', 'security', 10, TRUE, TRUE, 'Platform'),
    ('Input validation and rate limits', 'security', 8, FALSE, TRUE, 'API'),
    ('Capacity test at 3x expected peak', 'scalability', 8, FALSE, TRUE, 'Performance'),
    ('Database query and connection-pool limits', 'performance', 7, FALSE, TRUE, 'Data'),
    ('Timeouts, retries, breaker, and bulkheads', 'resilience', 8, TRUE, TRUE, 'Platform'),
    ('Logs, metrics, and distributed traces', 'observability', 7, TRUE, TRUE, 'SRE'),
    ('Backup restore test and measured recovery objective', 'recovery', 10, TRUE, FALSE, 'Data'),
    ('Dependency and container vulnerability review', 'security', 7, FALSE, TRUE, 'Security'),
    ('Rollback and deployment rehearsal', 'operations', 7, FALSE, TRUE, 'Release')
ON CONFLICT (control_name) DO NOTHING;

INSERT INTO extreme_backend_lab.failure_drills
    (scenario_name, expected_result, observed_result, environment)
VALUES
    ('API instance termination', 'traffic moved to healthy replica',
     'traffic moved to healthy replica', 'staging'),
    ('Database primary loss', 'fenced standby promoted',
     'standby promoted without fencing', 'staging'),
    ('Message broker outage', 'outbox retained and replayed',
     'outbox retained and replayed', 'staging');

INSERT INTO extreme_backend_lab.risk_register
    (risk_name, category, likelihood, impact, mitigation, owner_team, status)
VALUES
    ('Split-brain database promotion', 'availability', 3, 5,
     'Enforce fencing and rehearse promotion with the old primary isolated.', 'Data', 'mitigating'),
    ('Credential leakage through telemetry', 'security', 2, 5,
     'Redact secrets before log emission and restrict telemetry access.', 'Security', 'mitigating'),
    ('Unbounded retry amplification', 'reliability', 3, 4,
     'Use deadlines, exponential backoff, jitter, and retry budgets.', 'Platform', 'mitigating');

-- Weighted score: passing controls contribute their assigned weight.
WITH control_score AS (
    SELECT SUM(weight) AS total_weight,
           SUM(weight) FILTER (WHERE passed) AS earned_weight,
           BOOL_OR(is_critical AND NOT passed) AS critical_blocker
    FROM extreme_backend_lab.readiness_controls
),
drill_score AS (
    SELECT COUNT(*) AS total_drills,
           COUNT(*) FILTER (WHERE passed) AS passed_drills,
           COUNT(*) FILTER (WHERE NOT passed) AS failed_drills
    FROM extreme_backend_lab.failure_drills
)
SELECT ROUND(100.0 * COALESCE(earned_weight, 0) / NULLIF(total_weight, 0), 1)
           AS score_percent,
       total_weight, earned_weight, critical_blocker,
       total_drills, passed_drills, failed_drills,
       CASE
         WHEN critical_blocker OR failed_drills > 0 THEN 'NO-GO'
         WHEN 100.0 * earned_weight / NULLIF(total_weight, 0) >= 90
              THEN 'GO - subject to owner approval'
         ELSE 'CONDITIONAL - remediation required'
       END AS readiness_decision
FROM control_score CROSS JOIN drill_score;

-- Highest combined risk scores should be reviewed first.
SELECT risk_name, category, likelihood, impact,
       likelihood * impact AS risk_score, mitigation, owner_team, status
FROM extreme_backend_lab.risk_register
WHERE status <> 'closed'
ORDER BY risk_score DESC, risk_name;

-- Recovery evidence must be verified, not inferred from backup completion.
SELECT backup_reference, target_rpo_minutes, observed_rpo_minutes,
       target_rto_minutes, observed_rto_minutes, restore_verified
FROM extreme_backend_lab.recovery_tests
ORDER BY restore_started_at DESC;

COMMIT;
