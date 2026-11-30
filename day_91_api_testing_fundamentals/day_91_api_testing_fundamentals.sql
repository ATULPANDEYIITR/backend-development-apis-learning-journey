-- ============================================================
-- API TESTING FUNDAMENTALS
-- PostgreSQL test management and execution database.
--
-- Covers:
-- Unit tests, integration tests, endpoint tests,
-- test suites, assertions, executions, and reporting.
--
-- Compatible with PostgreSQL 15+
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS api_testing;

SET search_path TO api_testing, public;

-- ============================================================
-- 1. ENUM TYPES
-- ============================================================

CREATE TYPE test_category AS ENUM (
    'UNIT',
    'INTEGRATION',
    'ENDPOINT'
);

CREATE TYPE test_status AS ENUM (
    'PENDING',
    'RUNNING',
    'PASSED',
    'FAILED',
    'SKIPPED',
    'ERROR'
);

CREATE TYPE http_method AS ENUM (
    'GET',
    'POST',
    'PUT',
    'PATCH',
    'DELETE'
);

CREATE TYPE assertion_type AS ENUM (
    'STATUS_CODE',
    'RESPONSE_FIELD',
    'RESPONSE_TYPE',
    'RESPONSE_TIME',
    'HEADER',
    'SCHEMA'
);

-- ============================================================
-- 2. API PROJECTS
-- ============================================================

CREATE TABLE api_projects (
    project_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_name VARCHAR(150) NOT NULL UNIQUE,
    base_url TEXT NOT NULL,
    environment VARCHAR(30) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_environment
        CHECK (environment IN (
            'DEVELOPMENT',
            'TEST',
            'STAGING',
            'PRODUCTION'
        )),

    CONSTRAINT valid_base_url
        CHECK (base_url ~ '^https?://')
);

-- ============================================================
-- 3. ENDPOINT DEFINITIONS
-- ============================================================

CREATE TABLE api_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES api_projects(project_id)
        ON DELETE CASCADE,

    endpoint_name VARCHAR(120) NOT NULL,
    path TEXT NOT NULL,
    method http_method NOT NULL,
    expected_status INTEGER NOT NULL,
    description TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_expected_status
        CHECK (expected_status BETWEEN 100 AND 599),

    CONSTRAINT unique_endpoint
        UNIQUE (project_id, path, method)
);

CREATE INDEX idx_endpoints_project
ON api_endpoints(project_id);

CREATE INDEX idx_endpoints_method
ON api_endpoints(method);

-- ============================================================
-- 4. TEST SUITES
-- ============================================================

CREATE TABLE test_suites (
    suite_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES api_projects(project_id)
        ON DELETE CASCADE,

    suite_name VARCHAR(150) NOT NULL,
    category test_category NOT NULL,
    description TEXT,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(project_id, suite_name)
);

CREATE INDEX idx_test_suites_category
ON test_suites(category, enabled);

-- ============================================================
-- 5. TEST CASES
-- ============================================================

CREATE TABLE test_cases (
    test_case_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    suite_id BIGINT NOT NULL
        REFERENCES test_suites(suite_id)
        ON DELETE CASCADE,

    endpoint_id BIGINT
        REFERENCES api_endpoints(endpoint_id)
        ON DELETE SET NULL,

    test_name VARCHAR(180) NOT NULL,
    test_description TEXT,

    request_payload JSONB NOT NULL DEFAULT '{}'::JSONB,
    expected_status INTEGER,

    timeout_ms INTEGER NOT NULL DEFAULT 3000,
    priority INTEGER NOT NULL DEFAULT 3,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_timeout
        CHECK (timeout_ms BETWEEN 1 AND 120000),

    CONSTRAINT valid_priority
        CHECK (priority BETWEEN 1 AND 5),

    CONSTRAINT valid_case_status
        CHECK (
            expected_status IS NULL OR
            expected_status BETWEEN 100 AND 599
        ),

    UNIQUE(suite_id, test_name)
);

CREATE INDEX idx_test_cases_suite
ON test_cases(suite_id, enabled);

CREATE INDEX idx_test_cases_endpoint
ON test_cases(endpoint_id);

CREATE INDEX idx_test_cases_payload
ON test_cases USING GIN(request_payload);

-- ============================================================
-- 6. TEST ASSERTIONS
-- ============================================================

CREATE TABLE test_assertions (
    assertion_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    test_case_id BIGINT NOT NULL
        REFERENCES test_cases(test_case_id)
        ON DELETE CASCADE,

    assertion_name VARCHAR(150) NOT NULL,
    assertion_kind assertion_type NOT NULL,

    json_path TEXT,
    expected_value JSONB NOT NULL,

    required BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(test_case_id, assertion_name)
);

-- ============================================================
-- 7. TEST RUNS
-- ============================================================

CREATE TABLE test_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    project_id BIGINT NOT NULL
        REFERENCES api_projects(project_id),

    environment VARCHAR(30) NOT NULL,

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,

    status test_status NOT NULL DEFAULT 'RUNNING',

    triggered_by VARCHAR(120) NOT NULL,

    CONSTRAINT valid_run_environment
        CHECK (environment IN (
            'DEVELOPMENT',
            'TEST',
            'STAGING',
            'PRODUCTION'
        )),

    CONSTRAINT valid_run_completion
        CHECK (
            completed_at IS NULL OR
            completed_at >= started_at
        )
);

CREATE INDEX idx_test_runs_project_time
ON test_runs(project_id, started_at DESC);

CREATE INDEX idx_test_runs_status
ON test_runs(status);

-- ============================================================
-- 8. TEST EXECUTIONS
-- ============================================================

CREATE TABLE test_executions (
    execution_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    run_id BIGINT NOT NULL
        REFERENCES test_runs(run_id)
        ON DELETE CASCADE,

    test_case_id BIGINT NOT NULL
        REFERENCES test_cases(test_case_id),

    status test_status NOT NULL DEFAULT 'PENDING',

    actual_status INTEGER,
    response_time_ms NUMERIC(12, 3),

    request_id UUID DEFAULT gen_random_uuid(),

    executed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    error_message TEXT,

    CONSTRAINT valid_actual_status
        CHECK (
            actual_status IS NULL OR
            actual_status BETWEEN 100 AND 599
        ),

    CONSTRAINT valid_response_time
        CHECK (
            response_time_ms IS NULL OR
            response_time_ms >= 0
        ),

    UNIQUE(run_id, test_case_id)
);

CREATE INDEX idx_executions_run_status
ON test_executions(run_id, status);

CREATE INDEX idx_executions_case
ON test_executions(test_case_id);

-- ============================================================
-- 9. ASSERTION RESULTS
-- ============================================================

CREATE TABLE assertion_results (
    result_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    execution_id BIGINT NOT NULL
        REFERENCES test_executions(execution_id)
        ON DELETE CASCADE,

    assertion_id BIGINT NOT NULL
        REFERENCES test_assertions(assertion_id),

    passed BOOLEAN NOT NULL,
    actual_value JSONB,
    failure_message TEXT,

    evaluated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(execution_id, assertion_id)
);

CREATE INDEX idx_assertion_results_execution
ON assertion_results(execution_id, passed);

-- ============================================================
-- 10. TEST EXECUTION INTEGRITY
-- ============================================================

CREATE OR REPLACE FUNCTION validate_execution_case()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    execution_suite BIGINT;
    case_suite BIGINT;
BEGIN
    SELECT suite_id
    INTO execution_suite
    FROM test_cases
    WHERE test_case_id = NEW.test_case_id;

    SELECT project_id
    INTO STRICT execution_suite
    FROM test_runs
    WHERE run_id = NEW.run_id;

    SELECT project_id
    INTO case_suite
    FROM test_suites
    WHERE suite_id = (
        SELECT suite_id
        FROM test_cases
        WHERE test_case_id = NEW.test_case_id
    );

    IF execution_suite IS DISTINCT FROM case_suite THEN
        RAISE EXCEPTION
            'Test case and execution run belong to different projects';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_execution_case
BEFORE INSERT OR UPDATE OF run_id, test_case_id
ON test_executions
FOR EACH ROW
EXECUTE FUNCTION validate_execution_case();

-- ============================================================
-- 11. EXECUTION STATE VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_execution_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status IN ('PASSED', 'FAILED', 'SKIPPED', 'ERROR')
       AND NEW.status <> OLD.status THEN

        RAISE EXCEPTION
            'Completed executions cannot be modified';
    END IF;

    IF NEW.status IN ('PASSED', 'FAILED')
       AND NEW.actual_status IS NULL THEN

        RAISE EXCEPTION
            'Completed HTTP executions require actual status';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_execution_transition
BEFORE UPDATE ON test_executions
FOR EACH ROW
EXECUTE FUNCTION validate_execution_transition();

-- ============================================================
-- 12. TEST RUN REPORT VIEW
-- ============================================================

CREATE OR REPLACE VIEW test_run_report AS
SELECT
    r.run_id,
    p.project_name,
    r.environment,
    r.status AS run_status,

    COUNT(e.execution_id) AS total_tests,

    COUNT(e.execution_id)
        FILTER (WHERE e.status = 'PASSED') AS passed_tests,

    COUNT(e.execution_id)
        FILTER (WHERE e.status = 'FAILED') AS failed_tests,

    COUNT(e.execution_id)
        FILTER (WHERE e.status = 'ERROR') AS error_tests,

    COUNT(e.execution_id)
        FILTER (WHERE e.status = 'SKIPPED') AS skipped_tests,

    ROUND(
        AVG(e.response_time_ms),
        2
    ) AS average_response_time_ms,

    ROUND(
        MAX(e.response_time_ms),
        2
    ) AS maximum_response_time_ms

FROM test_runs r
JOIN api_projects p
    ON p.project_id = r.project_id

LEFT JOIN test_executions e
    ON e.run_id = r.run_id

GROUP BY
    r.run_id,
    p.project_name,
    r.environment,
    r.status;

-- ============================================================
-- 13. ELIGIBILITY AND COMPLETION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION calculate_run_status(
    requested_run_id BIGINT
)
RETURNS test_status
LANGUAGE plpgsql
AS $$
DECLARE
    total_count BIGINT;
    pending_count BIGINT;
    failed_count BIGINT;
    error_count BIGINT;
    skipped_count BIGINT;
    result_status test_status;
BEGIN
    SELECT
        COUNT(*),
        COUNT(*) FILTER (
            WHERE status IN ('PENDING', 'RUNNING')
        ),
        COUNT(*) FILTER (
            WHERE status = 'FAILED'
        ),
        COUNT(*) FILTER (
            WHERE status = 'ERROR'
        ),
        COUNT(*) FILTER (
            WHERE status = 'SKIPPED'
        )
    INTO
        total_count,
        pending_count,
        failed_count,
        error_count,
        skipped_count
    FROM test_executions
    WHERE run_id = requested_run_id;

    IF total_count = 0 OR pending_count > 0 THEN
        result_status := 'RUNNING';

    ELSIF error_count > 0 THEN
        result_status := 'ERROR';

    ELSIF failed_count > 0 THEN
        result_status := 'FAILED';

    ELSIF skipped_count = total_count THEN
        result_status := 'SKIPPED';

    ELSE
        result_status := 'PASSED';
    END IF;

    UPDATE test_runs
    SET
        status = result_status,
        completed_at = CASE
            WHEN result_status = 'RUNNING' THEN NULL
            ELSE NOW()
        END
    WHERE run_id = requested_run_id;

    RETURN result_status;
END;
$$;

-- ============================================================
-- 14. EXECUTION PROCESSING PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE start_test_execution(
    requested_run_id BIGINT,
    requested_case_id BIGINT
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM test_runs
        WHERE run_id = requested_run_id
          AND status = 'RUNNING'
    ) THEN
        RAISE EXCEPTION
            'Test run is not active';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM test_cases
        WHERE test_case_id = requested_case_id
          AND enabled = TRUE
    ) THEN
        RAISE EXCEPTION
            'Test case does not exist or is disabled';
    END IF;

    INSERT INTO test_executions (
        run_id,
        test_case_id,
        status
    )
    VALUES (
        requested_run_id,
        requested_case_id,
        'RUNNING'
    )
    ON CONFLICT (run_id, test_case_id)
    DO NOTHING;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Test case has already been scheduled in this run';
    END IF;
END;
$$;

-- ============================================================
-- 15. SAMPLE PROJECT
-- ============================================================

INSERT INTO api_projects (
    project_name,
    base_url,
    environment
)
VALUES (
    'User Management API',
    'http://localhost:8000',
    'TEST'
);

-- ============================================================
-- 16. SAMPLE ENDPOINTS
-- ============================================================

INSERT INTO api_endpoints (
    project_id,
    endpoint_name,
    path,
    method,
    expected_status,
    description
)
VALUES
(
    1,
    'Create User',
    '/users',
    'POST',
    201,
    'Creates a user account'
),
(
    1,
    'List Users',
    '/users',
    'GET',
    200,
    'Returns all registered users'
),
(
    1,
    'Retrieve User',
    '/users/{id}',
    'GET',
    200,
    'Retrieves one user'
),
(
    1,
    'Delete User',
    '/users/{id}',
    'DELETE',
    204,
    'Deletes a user'
);

-- ============================================================
-- 17. SAMPLE TEST SUITES
-- ============================================================

INSERT INTO test_suites (
    project_id,
    suite_name,
    category,
    description
)
VALUES
(
    1,
    'User Service Unit Tests',
    'UNIT',
    'Tests business rules and validation'
),
(
    1,
    'User API Integration Tests',
    'INTEGRATION',
    'Tests interaction between application layers'
),
(
    1,
    'User Endpoint Tests',
    'ENDPOINT',
    'Tests HTTP request and response behavior'
);

-- ============================================================
-- 18. SAMPLE TEST CASES
-- ============================================================

INSERT INTO test_cases (
    suite_id,
    endpoint_id,
    test_name,
    test_description,
    request_payload,
    expected_status,
    timeout_ms,
    priority
)
VALUES
(
    1,
    NULL,
    'Validate email format',
    'Reject malformed email addresses',
    '{"email":"invalid"}',
    NULL,
    1000,
    1
),
(
    1,
    NULL,
    'Reject empty user name',
    'Reject blank names',
    '{"name":" "}',
    NULL,
    1000,
    1
),
(
    2,
    1,
    'Create and retrieve user',
    'Verify service and repository interaction',
    '{"name":"Atul","email":"atul@example.com"}',
    201,
    3000,
    1
),
(
    3,
    1,
    'POST valid user',
    'Verify successful HTTP resource creation',
    '{"name":"Endpoint User","email":"endpoint@example.com"}',
    201,
    3000,
    1
),
(
    3,
    2,
    'GET user collection',
    'Verify collection endpoint',
    '{}',
    200,
    3000,
    2
),
(
    3,
    3,
    'GET nonexistent user',
    'Verify not found behavior',
    '{}',
    404,
    3000,
    2
),
(
    3,
    1,
    'POST invalid user',
    'Verify validation error response',
    '{"name":"","email":"invalid"}',
    400,
    3000,
    1
);

-- ============================================================
-- 19. SAMPLE ASSERTIONS
-- ============================================================

INSERT INTO test_assertions (
    test_case_id,
    assertion_name,
    assertion_kind,
    json_path,
    expected_value
)
VALUES
(
    4,
    'Created status',
    'STATUS_CODE',
    NULL,
    '201'
),
(
    4,
    'Response contains ID',
    'RESPONSE_FIELD',
    '$.id',
    'true'
),
(
    4,
    'Response contains email',
    'RESPONSE_FIELD',
    '$.email',
    '"endpoint@example.com"'
),
(
    5,
    'Collection status',
    'STATUS_CODE',
    NULL,
    '200'
),
(
    6,
    'Missing resource status',
    'STATUS_CODE',
    NULL,
    '404'
),
(
    7,
    'Invalid request status',
    'STATUS_CODE',
    NULL,
    '400'
);

-- ============================================================
-- 20. SAMPLE TEST RUN
-- ============================================================

INSERT INTO test_runs (
    project_id,
    environment,
    status,
    triggered_by
)
VALUES (
    1,
    'TEST',
    'RUNNING',
    'automated-test-runner'
);

-- ============================================================
-- 21. SCHEDULE TEST EXECUTIONS
-- ============================================================

INSERT INTO test_executions (
    run_id,
    test_case_id,
    status
)
SELECT
    1,
    test_case_id,
    'RUNNING'
FROM test_cases
WHERE enabled = TRUE
ORDER BY priority, test_case_id;

-- ============================================================
-- 22. RECORD TEST RESULTS
-- ============================================================

UPDATE test_executions
SET
    status = 'PASSED',
    actual_status = 201,
    response_time_ms = 42.500
WHERE run_id = 1
  AND test_case_id = 4;

UPDATE test_executions
SET
    status = 'PASSED',
    actual_status = 200,
    response_time_ms = 18.200
WHERE run_id = 1
  AND test_case_id = 5;

UPDATE test_executions
SET
    status = 'PASSED',
    actual_status = 404,
    response_time_ms = 12.800
WHERE run_id = 1
  AND test_case_id = 6;

UPDATE test_executions
SET
    status = 'FAILED',
    actual_status = 500,
    response_time_ms = 25.300,
    error_message = 'Expected HTTP 400 but received HTTP 500'
WHERE run_id = 1
  AND test_case_id = 7;

UPDATE test_executions
SET
    status = 'PASSED',
    response_time_ms = 1.200
WHERE run_id = 1
  AND test_case_id IN (1, 2);

-- ============================================================
-- 23. RECORD ASSERTION RESULTS
-- ============================================================

INSERT INTO assertion_results (
    execution_id,
    assertion_id,
    passed,
    actual_value,
    failure_message
)
SELECT
    e.execution_id,
    a.assertion_id,
    CASE
        WHEN e.actual_status::TEXT = a.expected_value #>> '{}' THEN TRUE
        ELSE FALSE
    END,
    to_jsonb(e.actual_status),
    CASE
        WHEN e.actual_status::TEXT = a.expected_value #>> '{}' THEN NULL
        ELSE 'HTTP status mismatch'
    END
FROM test_executions e
JOIN test_assertions a
    ON a.test_case_id = e.test_case_id
WHERE e.run_id = 1
  AND a.assertion_kind = 'STATUS_CODE';

-- ============================================================
-- 24. COMPLETE TEST RUN
-- ============================================================

SELECT calculate_run_status(1);

-- ============================================================
-- 25. RETRIEVAL QUERIES
-- ============================================================

-- Retrieve all endpoints for the project.
SELECT
    endpoint_name,
    method,
    path,
    expected_status
FROM api_endpoints
WHERE project_id = 1
ORDER BY endpoint_id;

-- Retrieve enabled test cases.
SELECT
    tc.test_case_id,
    ts.suite_name,
    tc.test_name,
    ts.category,
    tc.priority
FROM test_cases tc
JOIN test_suites ts
    ON ts.suite_id = tc.suite_id
WHERE tc.enabled = TRUE
ORDER BY tc.priority, tc.test_case_id;

-- ============================================================
-- 26. VALIDATION QUERIES
-- ============================================================

-- Detect cases without assertions.
SELECT
    tc.test_case_id,
    tc.test_name
FROM test_cases tc
LEFT JOIN test_assertions ta
    ON ta.test_case_id = tc.test_case_id
GROUP BY
    tc.test_case_id,
    tc.test_name
HAVING COUNT(ta.assertion_id) = 0;

-- Detect HTTP status mismatches.
SELECT
    e.execution_id,
    tc.test_name,
    tc.expected_status,
    e.actual_status
FROM test_executions e
JOIN test_cases tc
    ON tc.test_case_id = e.test_case_id
WHERE tc.expected_status IS NOT NULL
  AND e.actual_status IS DISTINCT FROM tc.expected_status;

-- ============================================================
-- 27. AGGREGATION AND PERFORMANCE REPORTING
-- ============================================================

SELECT
    ts.category,
    COUNT(e.execution_id) AS executed_tests,

    COUNT(*) FILTER (
        WHERE e.status = 'PASSED'
    ) AS passed,

    COUNT(*) FILTER (
        WHERE e.status = 'FAILED'
    ) AS failed,

    ROUND(
        AVG(e.response_time_ms),
        2
    ) AS average_response_time

FROM test_suites ts
JOIN test_cases tc
    ON tc.suite_id = ts.suite_id
LEFT JOIN test_executions e
    ON e.test_case_id = tc.test_case_id
   AND e.run_id = 1

GROUP BY ts.category
ORDER BY ts.category;

-- ============================================================
-- 28. COMMON FAILURE ANALYSIS
-- ============================================================

SELECT
    tc.test_name,
    e.actual_status,
    e.error_message,
    e.response_time_ms,
    e.executed_at
FROM test_executions e
JOIN test_cases tc
    ON tc.test_case_id = e.test_case_id
WHERE e.run_id = 1
  AND e.status IN ('FAILED', 'ERROR')
ORDER BY e.executed_at DESC;

-- ============================================================
-- 29. COMPLETE TEST RUN REPORT
-- ============================================================

SELECT *
FROM test_run_report
WHERE run_id = 1;

-- ============================================================
-- 30. CTE-BASED TEST QUALITY REPORT
-- ============================================================

WITH execution_metrics AS (
    SELECT
        tc.test_case_id,
        tc.test_name,
        ts.category,
        COUNT(e.execution_id) AS executions,

        COUNT(*) FILTER (
            WHERE e.status = 'PASSED'
        ) AS passed,

        COUNT(*) FILTER (
            WHERE e.status = 'FAILED'
        ) AS failed

    FROM test_cases tc
    JOIN test_suites ts
        ON ts.suite_id = tc.suite_id
    LEFT JOIN test_executions e
        ON e.test_case_id = tc.test_case_id

    GROUP BY
        tc.test_case_id,
        tc.test_name,
        ts.category
)
SELECT
    test_name,
    category,
    executions,
    passed,
    failed,

    CASE
        WHEN executions = 0 THEN 0
        ELSE ROUND(
            100.0 * passed / executions,
            2
        )
    END AS pass_percentage

FROM execution_metrics
ORDER BY pass_percentage ASC, test_name;

-- ============================================================
-- 31. TRANSACTION FAILURE DEMONSTRATION
-- ============================================================

-- This transaction intentionally attempts an invalid execution.
-- The exception is caught by a PL/pgSQL block, and the changes
-- made inside the failed subtransaction are rolled back.

DO $$
BEGIN
    BEGIN
        INSERT INTO test_executions (
            run_id,
            test_case_id,
            status
        )
        VALUES (
            999999,
            999999,
            'RUNNING'
        );

    EXCEPTION
        WHEN foreign_key_violation THEN
            RAISE NOTICE
                'Invalid execution rejected by foreign key constraints';
    END;
END;
$$;

-- ============================================================
-- 32. ELIGIBILITY QUERY
-- ============================================================

-- Determine whether each suite has completed its enabled tests.
SELECT
    ts.suite_name,

    COUNT(tc.test_case_id) AS required_tests,

    COUNT(e.execution_id) FILTER (
        WHERE e.status = 'PASSED'
    ) AS passed_tests,

    COUNT(e.execution_id) FILTER (
        WHERE e.status IN ('FAILED', 'ERROR')
    ) AS unsuccessful_tests,

    CASE
        WHEN COUNT(tc.test_case_id) = 0 THEN 'NO_TESTS'
        WHEN COUNT(e.execution_id) < COUNT(tc.test_case_id)
            THEN 'INCOMPLETE'
        WHEN COUNT(e.execution_id) FILTER (
            WHERE e.status <> 'PASSED'
        ) > 0 THEN 'NOT_PASSED'
        ELSE 'PASSED'
    END AS suite_result

FROM test_suites ts
LEFT JOIN test_cases tc
    ON tc.suite_id = ts.suite_id
   AND tc.enabled = TRUE

LEFT JOIN test_executions e
    ON e.test_case_id = tc.test_case_id
   AND e.run_id = 1

GROUP BY ts.suite_id, ts.suite_name
ORDER BY ts.suite_id;

-- ============================================================
-- 33. TEST EXECUTION SECURITY AND DATA GOVERNANCE
-- ============================================================

-- Restrict application access through database roles.
-- Run these statements separately with an administrative account
-- when provisioning an application deployment.

-- CREATE ROLE api_test_reader NOLOGIN;
-- CREATE ROLE api_test_runner NOLOGIN;
--
-- GRANT USAGE ON SCHEMA api_testing
-- TO api_test_reader, api_test_runner;
--
-- GRANT SELECT ON ALL TABLES IN SCHEMA api_testing
-- TO api_test_reader;
--
-- GRANT SELECT, INSERT ON test_runs, test_executions,
-- assertion_results TO api_test_runner;
--
-- GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA api_testing
-- TO api_test_runner;
--
-- ALTER DEFAULT PRIVILEGES IN SCHEMA api_testing
-- GRANT SELECT ON TABLES TO api_test_reader;

-- ============================================================
-- 34. CLEANUP POLICY
-- ============================================================

-- Historical test runs should be retained according to an
-- explicit organizational retention policy.
--
-- Example controlled cleanup:
--
-- DELETE FROM test_runs
-- WHERE completed_at < NOW() - INTERVAL '180 days'
--   AND status <> 'RUNNING';

COMMIT;
