/*
 Day 111 - Reliability Engineering
 PostgreSQL operational state for retry policies, circuit breakers, and incidents.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS reliability_lab;

CREATE TABLE IF NOT EXISTS reliability_lab.retry_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    dependency_name VARCHAR(100) NOT NULL UNIQUE,
    max_attempts INTEGER NOT NULL CHECK (max_attempts BETWEEN 1 AND 10),
    base_delay_ms INTEGER NOT NULL CHECK (base_delay_ms >= 0),
    max_delay_ms INTEGER NOT NULL CHECK (max_delay_ms >= base_delay_ms),
    jitter_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    retryable_statuses INTEGER[] NOT NULL DEFAULT ARRAY[408, 429, 500, 502, 503, 504]
);

CREATE TABLE IF NOT EXISTS reliability_lab.circuit_breakers (
    dependency_name VARCHAR(100) PRIMARY KEY,
    state VARCHAR(12) NOT NULL CHECK (state IN ('closed', 'open', 'half_open')),
    consecutive_failures INTEGER NOT NULL DEFAULT 0 CHECK (consecutive_failures >= 0),
    failure_threshold INTEGER NOT NULL CHECK (failure_threshold > 0),
    opened_at TIMESTAMPTZ,
    reset_timeout_seconds INTEGER NOT NULL CHECK (reset_timeout_seconds > 0),
    last_transition_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS reliability_lab.dependency_incidents (
    incident_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    dependency_name VARCHAR(100) NOT NULL,
    started_at TIMESTAMPTZ NOT NULL,
    ended_at TIMESTAMPTZ,
    failure_category VARCHAR(30) NOT NULL,
    requests_rejected BIGINT NOT NULL DEFAULT 0 CHECK (requests_rejected >= 0),
    fallback_used BIGINT NOT NULL DEFAULT 0 CHECK (fallback_used >= 0),
    CONSTRAINT valid_incident_window CHECK (ended_at IS NULL OR ended_at >= started_at)
);

INSERT INTO reliability_lab.retry_policies
    (dependency_name, max_attempts, base_delay_ms, max_delay_ms)
VALUES ('inventory-api', 4, 200, 3000),
       ('profile-cache', 3, 100, 1000)
ON CONFLICT (dependency_name) DO NOTHING;

INSERT INTO reliability_lab.circuit_breakers
    (dependency_name, state, consecutive_failures, failure_threshold, reset_timeout_seconds)
VALUES ('inventory-api', 'open', 5, 5, 30),
       ('profile-cache', 'closed', 0, 4, 10)
ON CONFLICT (dependency_name) DO NOTHING;

INSERT INTO reliability_lab.dependency_incidents
    (dependency_name, started_at, ended_at, failure_category, requests_rejected, fallback_used)
VALUES ('inventory-api', CURRENT_TIMESTAMP - INTERVAL '8 minutes',
        CURRENT_TIMESTAMP - INTERVAL '3 minutes', 'timeout', 120, 84);

-- Exponential delay ceiling before applying jitter.
SELECT dependency_name, attempt_number,
       LEAST(max_delay_ms, base_delay_ms * POWER(2, attempt_number - 1)) AS delay_ceiling_ms
FROM reliability_lab.retry_policies
CROSS JOIN generate_series(1, 5) AS attempt_number
ORDER BY dependency_name, attempt_number;

-- Current dependencies that are open and should reject calls until a trial is allowed.
SELECT dependency_name, state, consecutive_failures,
       opened_at + make_interval(secs => reset_timeout_seconds) AS next_trial_after
FROM reliability_lab.circuit_breakers
WHERE state = 'open';

-- Incident impact and fallback effectiveness.
SELECT dependency_name, failure_category,
       SUM(requests_rejected) AS rejected,
       SUM(fallback_used) AS fallback_responses,
       ROUND(100.0 * SUM(fallback_used) /
             NULLIF(SUM(requests_rejected), 0), 2) AS fallback_percent
FROM reliability_lab.dependency_incidents
GROUP BY dependency_name, failure_category;

-- Suggested operational review: repeated retries can amplify load during failure.
SELECT dependency_name, max_attempts, base_delay_ms, max_delay_ms, jitter_enabled
FROM reliability_lab.retry_policies
ORDER BY max_attempts DESC, dependency_name;

COMMIT;
