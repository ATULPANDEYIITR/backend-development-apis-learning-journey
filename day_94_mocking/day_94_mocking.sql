-- ============================================================
-- MOCKING, STUBS, PATCHES AND EXTERNAL API SIMULATION
-- PostgreSQL 14+
--
-- Models:
--   API providers
--   External API endpoints
--   Mock scenarios
--   Stub responses
--   Mock expectations
--   Patching sessions
--   API execution records
--   Recorded interactions
--   Assertions and verification
--   Retry policies
--   Test suites and execution results
--
-- Run as a database owner with schema creation privileges.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS mocking_lab;

SET search_path TO mocking_lab, public;

-- ------------------------------------------------------------
-- 1. Domain types
-- ------------------------------------------------------------

CREATE TYPE simulation_mode AS ENUM (
    'REAL',
    'STUB',
    'MOCK',
    'PATCH'
);

CREATE TYPE api_outcome AS ENUM (
    'SUCCESS',
    'FAILURE',
    'TIMEOUT',
    'RATE_LIMITED'
);

CREATE TYPE execution_state AS ENUM (
    'CREATED',
    'RUNNING',
    'COMPLETED',
    'FAILED'
);

CREATE TYPE test_result AS ENUM (
    'PASSED',
    'FAILED',
    'SKIPPED'
);

-- ------------------------------------------------------------
-- 2. External providers
-- ------------------------------------------------------------

CREATE TABLE api_providers (
    provider_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    provider_name VARCHAR(120) NOT NULL UNIQUE,

    base_url TEXT NOT NULL,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT valid_provider_url
        CHECK (base_url LIKE 'https://%')
);

CREATE TABLE api_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    provider_id BIGINT NOT NULL
        REFERENCES api_providers(provider_id),

    endpoint_path TEXT NOT NULL,

    http_method VARCHAR(10) NOT NULL,

    timeout_ms INTEGER NOT NULL DEFAULT 3000,

    CONSTRAINT unique_provider_endpoint
        UNIQUE (provider_id, endpoint_path, http_method),

    CONSTRAINT valid_method
        CHECK (http_method IN ('GET', 'POST', 'PUT', 'PATCH', 'DELETE')),

    CONSTRAINT valid_timeout
        CHECK (timeout_ms BETWEEN 1 AND 120000)
);

-- ------------------------------------------------------------
-- 3. Mock scenarios
-- ------------------------------------------------------------

CREATE TABLE mock_scenarios (
    scenario_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    endpoint_id BIGINT NOT NULL
        REFERENCES api_endpoints(endpoint_id),

    scenario_name VARCHAR(150) NOT NULL,

    mode simulation_mode NOT NULL,

    outcome api_outcome NOT NULL,

    response_status INTEGER NOT NULL,

    response_body JSONB NOT NULL DEFAULT '{}'::jsonb,

    simulated_latency_ms INTEGER NOT NULL DEFAULT 0,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT valid_response_status
        CHECK (response_status BETWEEN 100 AND 599),

    CONSTRAINT valid_latency
        CHECK (simulated_latency_ms BETWEEN 0 AND 300000),

    CONSTRAINT unique_scenario
        UNIQUE (endpoint_id, scenario_name)
);

CREATE INDEX idx_scenarios_endpoint_enabled
    ON mock_scenarios(endpoint_id, enabled);

CREATE INDEX idx_scenarios_response
    ON mock_scenarios(outcome, response_status);

-- ------------------------------------------------------------
-- 4. Stub configuration
-- ------------------------------------------------------------

CREATE TABLE api_stubs (
    stub_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    scenario_id BIGINT NOT NULL UNIQUE
        REFERENCES mock_scenarios(scenario_id),

    fixed_response JSONB NOT NULL,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    description TEXT NOT NULL
);

-- ------------------------------------------------------------
-- 5. Mock expectations
-- ------------------------------------------------------------

CREATE TABLE mock_expectations (
    expectation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    scenario_id BIGINT NOT NULL
        REFERENCES mock_scenarios(scenario_id),

    expected_method VARCHAR(10) NOT NULL,

    expected_path TEXT NOT NULL,

    expected_request JSONB NOT NULL DEFAULT '{}'::jsonb,

    expected_call_count INTEGER NOT NULL DEFAULT 1,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_expected_count
        CHECK (expected_call_count >= 0)
);

-- ------------------------------------------------------------
-- 6. Patching sessions
-- ------------------------------------------------------------

CREATE TABLE patch_sessions (
    patch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    endpoint_id BIGINT NOT NULL
        REFERENCES api_endpoints(endpoint_id),

    patch_name VARCHAR(150) NOT NULL,

    replacement_scenario_id BIGINT NOT NULL
        REFERENCES mock_scenarios(scenario_id),

    active BOOLEAN NOT NULL DEFAULT TRUE,

    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    ended_at TIMESTAMPTZ,

    CONSTRAINT valid_patch_period
        CHECK (
            ended_at IS NULL OR ended_at >= started_at
        )
);

CREATE UNIQUE INDEX idx_one_active_patch_per_endpoint
    ON patch_sessions(endpoint_id)
    WHERE active = TRUE;

-- ------------------------------------------------------------
-- 7. Test executions
-- ------------------------------------------------------------

CREATE TABLE test_executions (
    execution_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    execution_name VARCHAR(150) NOT NULL,

    execution_state execution_state NOT NULL DEFAULT 'CREATED',

    environment VARCHAR(30) NOT NULL DEFAULT 'TEST',

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT valid_environment
        CHECK (environment IN ('TEST', 'STAGING', 'PRODUCTION')),

    CONSTRAINT valid_execution_period
        CHECK (
            completed_at IS NULL
            OR started_at IS NULL
            OR completed_at >= started_at
        )
);

-- ------------------------------------------------------------
-- 8. API interactions
-- ------------------------------------------------------------

CREATE TABLE api_interactions (
    interaction_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    execution_id BIGINT NOT NULL
        REFERENCES test_executions(execution_id),

    endpoint_id BIGINT NOT NULL
        REFERENCES api_endpoints(endpoint_id),

    scenario_id BIGINT
        REFERENCES mock_scenarios(scenario_id),

    patch_id BIGINT
        REFERENCES patch_sessions(patch_id),

    request_id UUID NOT NULL UNIQUE,

    request_payload JSONB NOT NULL DEFAULT '{}'::jsonb,

    response_payload JSONB NOT NULL DEFAULT '{}'::jsonb,

    outcome api_outcome NOT NULL,

    response_status INTEGER NOT NULL,

    duration_ms INTEGER NOT NULL DEFAULT 0,

    attempt_number INTEGER NOT NULL DEFAULT 1,

    executed_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT valid_interaction_status
        CHECK (response_status BETWEEN 100 AND 599),

    CONSTRAINT valid_duration
        CHECK (duration_ms >= 0),

    CONSTRAINT valid_attempt
        CHECK (attempt_number >= 1)
);

CREATE INDEX idx_interactions_execution
    ON api_interactions(execution_id, executed_at);

CREATE INDEX idx_interactions_endpoint
    ON api_interactions(endpoint_id, outcome);

CREATE INDEX idx_interactions_request_payload
    ON api_interactions USING GIN(request_payload);

-- ------------------------------------------------------------
-- 9. Test verification results
-- ------------------------------------------------------------

CREATE TABLE verification_results (
    verification_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    execution_id BIGINT NOT NULL
        REFERENCES test_executions(execution_id),

    expectation_id BIGINT
        REFERENCES mock_expectations(expectation_id),

    test_name VARCHAR(150) NOT NULL,

    result test_result NOT NULL,

    expected_value JSONB,

    actual_value JSONB,

    error_message TEXT,

    verified_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ------------------------------------------------------------
-- 10. Audit log
-- ------------------------------------------------------------

CREATE TABLE simulation_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    execution_id BIGINT
        REFERENCES test_executions(execution_id),

    event_type VARCHAR(60) NOT NULL,

    event_data JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ------------------------------------------------------------
-- 11. Trigger: prevent changes to completed executions
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION protect_completed_execution()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    current_state execution_state;
BEGIN
    SELECT execution_state
    INTO current_state
    FROM test_executions
    WHERE execution_id = NEW.execution_id
    FOR UPDATE;

    IF current_state IN ('COMPLETED', 'FAILED') THEN
        RAISE EXCEPTION
            'Cannot add interactions to a finished execution';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_protect_completed_execution
BEFORE INSERT ON api_interactions
FOR EACH ROW
EXECUTE FUNCTION protect_completed_execution();

-- ------------------------------------------------------------
-- 12. Trigger: validate patch lifecycle
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_patch_lifecycle()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.active = FALSE AND NEW.ended_at IS NULL THEN
        NEW.ended_at := now();
    END IF;

    IF NEW.active = TRUE AND NEW.ended_at IS NOT NULL THEN
        RAISE EXCEPTION
            'An active patch cannot have an end timestamp';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_patch_lifecycle
BEFORE INSERT OR UPDATE ON patch_sessions
FOR EACH ROW
EXECUTE FUNCTION validate_patch_lifecycle();

-- ------------------------------------------------------------
-- 13. Resolve effective simulation scenario
--
-- An active patch takes precedence over a configured scenario.
-- The function never invokes a real external network request.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION resolve_scenario(
    p_endpoint_id BIGINT,
    p_default_scenario BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    resolved_id BIGINT;
BEGIN
    SELECT replacement_scenario_id
    INTO resolved_id
    FROM patch_sessions
    WHERE endpoint_id = p_endpoint_id
      AND active = TRUE;

    IF resolved_id IS NOT NULL THEN
        RETURN resolved_id;
    END IF;

    SELECT scenario_id
    INTO resolved_id
    FROM mock_scenarios
    WHERE scenario_id = p_default_scenario
      AND endpoint_id = p_endpoint_id
      AND enabled = TRUE;

    IF resolved_id IS NULL THEN
        RAISE EXCEPTION 'No valid simulation scenario found';
    END IF;

    RETURN resolved_id;
END;
$$;

-- ------------------------------------------------------------
-- 14. Execute simulated API request
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION simulate_api_request(
    p_execution_id BIGINT,
    p_endpoint_id BIGINT,
    p_scenario_id BIGINT,
    p_request JSONB,
    p_attempt INTEGER DEFAULT 1
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    selected_scenario BIGINT;
    selected_patch BIGINT;
    scenario_record RECORD;
    interaction_id BIGINT;
    request_identifier UUID := gen_random_uuid();
BEGIN
    IF p_request IS NULL
       OR jsonb_typeof(p_request) <> 'object' THEN
        RAISE EXCEPTION 'Request must be a JSON object';
    END IF;

    IF p_attempt < 1 THEN
        RAISE EXCEPTION 'Attempt number must be positive';
    END IF;

    PERFORM 1
    FROM test_executions
    WHERE execution_id = p_execution_id
      AND execution_state IN ('CREATED', 'RUNNING')
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Execution is missing or finished';
    END IF;

    selected_scenario := resolve_scenario(
        p_endpoint_id,
        p_scenario_id
    );

    SELECT patch_id
    INTO selected_patch
    FROM patch_sessions
    WHERE endpoint_id = p_endpoint_id
      AND active = TRUE;

    SELECT *
    INTO scenario_record
    FROM mock_scenarios
    WHERE scenario_id = selected_scenario
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Scenario unavailable';
    END IF;

    INSERT INTO api_interactions (
        execution_id,
        endpoint_id,
        scenario_id,
        patch_id,
        request_id,
        request_payload,
        response_payload,
        outcome,
        response_status,
        duration_ms,
        attempt_number
    )
    VALUES (
        p_execution_id,
        p_endpoint_id,
        selected_scenario,
        selected_patch,
        request_identifier,
        p_request,
        scenario_record.response_body,
        scenario_record.outcome,
        scenario_record.response_status,
        scenario_record.simulated_latency_ms,
        p_attempt
    )
    RETURNING interaction_id INTO interaction_id;

    INSERT INTO simulation_audit (
        execution_id,
        event_type,
        event_data
    )
    VALUES (
        p_execution_id,
        'API_SIMULATED',
        jsonb_build_object(
            'interaction_id', interaction_id,
            'scenario_id', selected_scenario,
            'outcome', scenario_record.outcome
        )
    );

    RETURN interaction_id;
END;
$$;

-- ------------------------------------------------------------
-- 15. Verify expected mock interactions
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION verify_mock_expectation(
    p_execution_id BIGINT,
    p_expectation_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    expectation RECORD;
    actual_count INTEGER;
    passed BOOLEAN;
BEGIN
    SELECT *
    INTO expectation
    FROM mock_expectations
    WHERE expectation_id = p_expectation_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Expectation not found or disabled';
    END IF;

    SELECT COUNT(*)
    INTO actual_count
    FROM api_interactions
    WHERE execution_id = p_execution_id
      AND endpoint_id = (
          SELECT endpoint_id
          FROM mock_scenarios
          WHERE scenario_id = expectation.scenario_id
      )
      AND request_payload @> expectation.expected_request;

    passed := actual_count = expectation.expected_call_count;

    INSERT INTO verification_results (
        execution_id,
        expectation_id,
        test_name,
        result,
        expected_value,
        actual_value,
        error_message
    )
    VALUES (
        p_execution_id,
        p_expectation_id,
        'Mock interaction count',
        CASE WHEN passed THEN 'PASSED'::test_result
             ELSE 'FAILED'::test_result
        END,
        jsonb_build_object(
            'expected_count',
            expectation.expected_call_count
        ),
        jsonb_build_object(
            'actual_count',
            actual_count
        ),
        CASE WHEN passed THEN NULL
             ELSE 'Interaction count mismatch'
        END
    );

    RETURN passed;
END;
$$;

-- ------------------------------------------------------------
-- 16. Execution lifecycle procedure
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE start_execution(
    p_execution_id BIGINT
)
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE test_executions
    SET execution_state = 'RUNNING',
        started_at = now()
    WHERE execution_id = p_execution_id
      AND execution_state = 'CREATED';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Execution cannot be started';
    END IF;
END;
$$;

CREATE OR REPLACE PROCEDURE finish_execution(
    p_execution_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    failed_count INTEGER;
BEGIN
    SELECT COUNT(*)
    INTO failed_count
    FROM verification_results
    WHERE execution_id = p_execution_id
      AND result = 'FAILED';

    UPDATE test_executions
    SET execution_state =
            CASE WHEN failed_count = 0
                 THEN 'COMPLETED'::execution_state
                 ELSE 'FAILED'::execution_state
            END,
        completed_at = now()
    WHERE execution_id = p_execution_id
      AND execution_state = 'RUNNING';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Execution cannot be completed';
    END IF;
END;
$$;

-- ------------------------------------------------------------
-- 17. Reporting view
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW simulation_execution_report AS
SELECT
    e.execution_id,
    e.execution_name,
    e.execution_state,
    COUNT(DISTINCT i.interaction_id) AS total_interactions,
    COUNT(i.interaction_id)
        FILTER (WHERE i.outcome = 'SUCCESS') AS successful_calls,
    COUNT(i.interaction_id)
        FILTER (WHERE i.outcome = 'FAILURE') AS failed_calls,
    COUNT(i.interaction_id)
        FILTER (WHERE i.outcome = 'TIMEOUT') AS timed_out_calls,
    COUNT(i.interaction_id)
        FILTER (WHERE i.outcome = 'RATE_LIMITED') AS rate_limited_calls,
    COUNT(DISTINCT v.verification_id)
        FILTER (WHERE v.result = 'PASSED') AS passed_assertions,
    COUNT(DISTINCT v.verification_id)
        FILTER (WHERE v.result = 'FAILED') AS failed_assertions
FROM test_executions e
LEFT JOIN api_interactions i
    ON e.execution_id = i.execution_id
LEFT JOIN verification_results v
    ON e.execution_id = v.execution_id
GROUP BY
    e.execution_id,
    e.execution_name,
    e.execution_state;

-- ------------------------------------------------------------
-- 18. Sample provider and endpoint
-- ------------------------------------------------------------

INSERT INTO api_providers (
    provider_name,
    base_url
)
VALUES (
    'Example Payment Provider',
    'https://payments.example.com'
);

INSERT INTO api_endpoints (
    provider_id,
    endpoint_path,
    http_method,
    timeout_ms
)
SELECT
    provider_id,
    '/v1/payments',
    'POST',
    3000
FROM api_providers
WHERE provider_name = 'Example Payment Provider';

-- ------------------------------------------------------------
-- 19. Sample simulation scenarios
-- ------------------------------------------------------------

INSERT INTO mock_scenarios (
    endpoint_id,
    scenario_name,
    mode,
    outcome,
    response_status,
    response_body,
    simulated_latency_ms
)
SELECT
    endpoint_id,
    scenario.scenario_name,
    scenario.mode,
    scenario.outcome,
    scenario.response_status,
    scenario.response_body::jsonb,
    scenario.latency
FROM api_endpoints endpoint
CROSS JOIN (
    VALUES
    (
        'Successful payment',
        'STUB'::simulation_mode,
        'SUCCESS'::api_outcome,
        200,
        '{"transaction_id":"TX-001","approved":true}',
        120
    ),
    (
        'Provider unavailable',
        'MOCK'::simulation_mode,
        'FAILURE'::api_outcome,
        503,
        '{"error":"Service unavailable"}',
        200
    ),
    (
        'Gateway timeout',
        'MOCK'::simulation_mode,
        'TIMEOUT'::api_outcome,
        504,
        '{"error":"Request timed out"}',
        3000
    ),
    (
        'Rate limited',
        'MOCK'::simulation_mode,
        'RATE_LIMITED'::api_outcome,
        429,
        '{"error":"Too many requests"}',
        50
    )
) AS scenario(
    scenario_name,
    mode,
    outcome,
    response_status,
    response_body,
    latency
);

-- ------------------------------------------------------------
-- 20. Sample stub configuration
-- ------------------------------------------------------------

INSERT INTO api_stubs (
    scenario_id,
    fixed_response,
    description
)
SELECT
    scenario_id,
    response_body,
    'Deterministic successful payment response'
FROM mock_scenarios
WHERE scenario_name = 'Successful payment';

-- ------------------------------------------------------------
-- 21. Sample mock expectation
-- ------------------------------------------------------------

INSERT INTO mock_expectations (
    scenario_id,
    expected_method,
    expected_path,
    expected_request,
    expected_call_count
)
SELECT
    scenario_id,
    'POST',
    '/v1/payments',
    '{"customer_id":"C101"}'::jsonb,
    1
FROM mock_scenarios
WHERE scenario_name = 'Successful payment';

-- ------------------------------------------------------------
-- 22. Create test execution
-- ------------------------------------------------------------

INSERT INTO test_executions (
    execution_name,
    environment
)
VALUES (
    'Payment API mocking test suite',
    'TEST'
);

COMMIT;

-- ------------------------------------------------------------
-- 23. Execute test workflow transactionally
-- ------------------------------------------------------------

BEGIN;

CALL start_execution(1);

-- Successful stub execution.
SELECT simulate_api_request(
    1,
    1,
    (
        SELECT scenario_id
        FROM mocking_lab.mock_scenarios
        WHERE scenario_name = 'Successful payment'
    ),
    '{"customer_id":"C101","amount":500}'::jsonb,
    1
);

-- Simulated provider failure.
SELECT simulate_api_request(
    1,
    1,
    (
        SELECT scenario_id
        FROM mocking_lab.mock_scenarios
        WHERE scenario_name = 'Provider unavailable'
    ),
    '{"customer_id":"C102","amount":750}'::jsonb,
    1
);

-- Simulated timeout.
SELECT simulate_api_request(
    1,
    1,
    (
        SELECT scenario_id
        FROM mocking_lab.mock_scenarios
        WHERE scenario_name = 'Gateway timeout'
    ),
    '{"customer_id":"C103","amount":1000}'::jsonb,
    1
);

-- Simulated rate limiting.
SELECT simulate_api_request(
    1,
    1,
    (
        SELECT scenario_id
        FROM mocking_lab.mock_scenarios
        WHERE scenario_name = 'Rate limited'
    ),
    '{"customer_id":"C104","amount":1500}'::jsonb,
    1
);

-- Verify expected interaction.
SELECT verify_mock_expectation(
    1,
    (
        SELECT expectation_id
        FROM mocking_lab.mock_expectations
        LIMIT 1
    )
);

CALL finish_execution(1);

COMMIT;

-- ------------------------------------------------------------
-- 24. Demonstrate patching in a separate execution
-- ------------------------------------------------------------

BEGIN;

INSERT INTO test_executions (
    execution_name,
    environment
)
VALUES (
    'Temporary API patch test',
    'TEST'
);

CALL start_execution(2);

INSERT INTO patch_sessions (
    endpoint_id,
    patch_name,
    replacement_scenario_id
)
SELECT
    endpoint.endpoint_id,
    'Temporary successful response override',
    scenario.scenario_id
FROM api_endpoints endpoint
CROSS JOIN mock_scenarios scenario
WHERE endpoint.endpoint_path = '/v1/payments'
  AND scenario.scenario_name = 'Successful payment';

-- The active patch replaces the default scenario.
SELECT simulate_api_request(
    2,
    1,
    (
        SELECT scenario_id
        FROM mocking_lab.mock_scenarios
        WHERE scenario_name = 'Provider unavailable'
    ),
    '{"customer_id":"C105","amount":2000}'::jsonb,
    1
);

UPDATE patch_sessions
SET active = FALSE
WHERE patch_name = 'Temporary successful response override';

CALL finish_execution(2);

COMMIT;

-- ------------------------------------------------------------
-- 25. Retrieval queries
-- ------------------------------------------------------------

SELECT
    provider_name,
    base_url,
    enabled
FROM api_providers;

SELECT
    endpoint_path,
    http_method,
    timeout_ms
FROM api_endpoints;

SELECT
    scenario_name,
    mode,
    outcome,
    response_status,
    response_body
FROM mock_scenarios
ORDER BY scenario_id;

-- ------------------------------------------------------------
-- 26. Validation queries
-- ------------------------------------------------------------

SELECT
    interaction_id,
    outcome,
    response_status,
    duration_ms,
    CASE
        WHEN outcome = 'SUCCESS' AND response_status BETWEEN 200 AND 299
            THEN 'VALID SUCCESS'
        WHEN outcome = 'TIMEOUT' AND response_status = 504
            THEN 'VALID TIMEOUT'
        WHEN outcome = 'RATE_LIMITED' AND response_status = 429
            THEN 'VALID RATE LIMIT'
        WHEN outcome = 'FAILURE'
            THEN 'PROVIDER FAILURE'
        ELSE 'CHECK RESPONSE CLASSIFICATION'
    END AS validation_status
FROM api_interactions;

-- ------------------------------------------------------------
-- 27. Aggregation and performance analysis
-- ------------------------------------------------------------

SELECT
    endpoint_id,
    outcome,
    COUNT(*) AS request_count,
    ROUND(AVG(duration_ms), 2) AS average_duration_ms,
    MAX(duration_ms) AS maximum_duration_ms
FROM api_interactions
GROUP BY endpoint_id, outcome
ORDER BY endpoint_id, outcome;

-- ------------------------------------------------------------
-- 28. Test result reporting
-- ------------------------------------------------------------

SELECT
    execution_id,
    execution_name,
    execution_state,
    total_interactions,
    successful_calls,
    failed_calls,
    timed_out_calls,
    rate_limited_calls,
    passed_assertions,
    failed_assertions
FROM simulation_execution_report
ORDER BY execution_id;

SELECT
    test_name,
    result,
    expected_value,
    actual_value,
    error_message
FROM verification_results
ORDER BY verification_id;

-- ------------------------------------------------------------
-- 29. Recorded mock interactions
-- ------------------------------------------------------------

SELECT
    i.request_id,
    e.execution_name,
    endpoint.endpoint_path,
    i.request_payload,
    i.response_payload,
    i.outcome,
    i.attempt_number,
    i.duration_ms
FROM api_interactions i
JOIN test_executions e
    ON e.execution_id = i.execution_id
JOIN api_endpoints endpoint
    ON endpoint.endpoint_id = i.endpoint_id
ORDER BY i.interaction_id;

-- ------------------------------------------------------------
-- 30. Active and historical patches
-- ------------------------------------------------------------

SELECT
    patch_name,
    endpoint_id,
    active,
    started_at,
    ended_at
FROM patch_sessions
ORDER BY started_at DESC;

-- ------------------------------------------------------------
-- 31. Retry analysis using a CTE
-- ------------------------------------------------------------

WITH retry_groups AS (
    SELECT
        execution_id,
        endpoint_id,
        request_payload,
        COUNT(*) AS attempts,
        COUNT(*) FILTER (
            WHERE outcome = 'SUCCESS'
        ) AS successful_attempts,
        COUNT(*) FILTER (
            WHERE outcome = 'TIMEOUT'
        ) AS timeout_attempts
    FROM api_interactions
    GROUP BY
        execution_id,
        endpoint_id,
        request_payload
)
SELECT
    execution_id,
    endpoint_id,
    attempts,
    successful_attempts,
    timeout_attempts,
    CASE
        WHEN successful_attempts > 0 THEN 'EVENTUALLY SUCCESSFUL'
        WHEN timeout_attempts > 0 THEN 'UNRESOLVED TIMEOUT'
        ELSE 'FAILED'
    END AS retry_result
FROM retry_groups;

-- ------------------------------------------------------------
-- 32. Operational audit
-- ------------------------------------------------------------

SELECT
    audit_id,
    execution_id,
    event_type,
    event_data,
    created_at
FROM simulation_audit
ORDER BY audit_id;

-- ------------------------------------------------------------
-- 33. Cleanup
--
-- Uncomment only when a fresh demonstration run is required.
-- ------------------------------------------------------------

-- DROP SCHEMA mocking_lab CASCADE;
