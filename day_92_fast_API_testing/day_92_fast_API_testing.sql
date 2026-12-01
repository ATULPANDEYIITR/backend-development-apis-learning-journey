/*
 * FastAPI Testing: PostgreSQL Test Governance and Execution Database
 *
 * PostgreSQL 15+
 *
 * Models:
 *   - Test environments
 *   - API endpoints
 *   - Test cases
 *   - Authentication identities
 *   - Dependency override configurations
 *   - Test executions
 *   - Assertions
 *   - Test results
 *   - Test execution summaries
 *
 * Execute using:
 *   psql -U postgres -d postgres -f fastapi_testing.sql
 *
 * The script is repeatable and uses a dedicated schema.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS fastapi_test;

SET search_path TO fastapi_test, public;

-- ==========================================================
-- 1. ENUM TYPES
-- ==========================================================

CREATE TYPE test_environment_status AS ENUM (
    'ACTIVE',
    'INACTIVE',
    'MAINTENANCE'
);

CREATE TYPE test_category AS ENUM (
    'UNIT',
    'INTEGRATION',
    'AUTHENTICATION',
    'AUTHORIZATION',
    'CONTRACT',
    'VALIDATION',
    'ISOLATION'
);

CREATE TYPE test_status AS ENUM (
    'PENDING',
    'RUNNING',
    'PASSED',
    'FAILED',
    'SKIPPED',
    'ERROR'
);

CREATE TYPE identity_role AS ENUM (
    'ANONYMOUS',
    'USER',
    'ADMIN',
    'SERVICE'
);

CREATE TYPE override_type AS ENUM (
    'REPOSITORY',
    'AUTHENTICATION',
    'AUTHORIZATION',
    'EXTERNAL_SERVICE',
    'DATABASE'
);

CREATE TYPE assertion_type AS ENUM (
    'STATUS_CODE',
    'RESPONSE_BODY',
    'RESPONSE_HEADER',
    'AUTHENTICATION',
    'AUTHORIZATION',
    'VALIDATION',
    'STATE_ISOLATION'
);

-- ==========================================================
-- 2. TEST ENVIRONMENTS
-- ==========================================================

CREATE TABLE test_environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    environment_name VARCHAR(100) NOT NULL UNIQUE,

    base_url VARCHAR(500) NOT NULL,

    status test_environment_status
        NOT NULL DEFAULT 'ACTIVE',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_environment_url
        CHECK (
            base_url ~ '^https?://'
        )
);

-- ==========================================================
-- 3. API ENDPOINTS
-- ==========================================================

CREATE TABLE api_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    endpoint_path VARCHAR(255) NOT NULL,

    http_method VARCHAR(10) NOT NULL,

    requires_authentication BOOLEAN NOT NULL DEFAULT TRUE,

    required_role identity_role
        NOT NULL DEFAULT 'USER',

    description TEXT,

    CONSTRAINT unique_endpoint
        UNIQUE(endpoint_path, http_method),

    CONSTRAINT valid_http_method
        CHECK (
            http_method IN (
                'GET', 'POST', 'PUT',
                'PATCH', 'DELETE', 'OPTIONS'
            )
        )
);

-- ==========================================================
-- 4. TEST IDENTITIES
-- ==========================================================

CREATE TABLE test_identities (
    identity_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES test_environments(environment_id),

    username VARCHAR(100) NOT NULL,

    role identity_role NOT NULL,

    token_reference VARCHAR(150) NOT NULL,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_environment_identity
        UNIQUE(environment_id, username),

    CONSTRAINT unique_token_reference
        UNIQUE(environment_id, token_reference),

    CONSTRAINT valid_test_username
        CHECK (length(trim(username)) >= 2)
);

-- token_reference identifies a test credential.
-- Actual secrets must not be stored in this table.

-- ==========================================================
-- 5. DEPENDENCY OVERRIDE CONFIGURATIONS
-- ==========================================================

CREATE TABLE dependency_overrides (
    override_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES test_environments(environment_id),

    override_name VARCHAR(150) NOT NULL,

    dependency override_type NOT NULL,

    replacement_name VARCHAR(150) NOT NULL,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT unique_environment_override
        UNIQUE(environment_id, override_name)
);

-- ==========================================================
-- 6. TEST CASES
-- ==========================================================

CREATE TABLE test_cases (
    test_case_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    endpoint_id BIGINT
        REFERENCES api_endpoints(endpoint_id),

    test_name VARCHAR(200) NOT NULL UNIQUE,

    category test_category NOT NULL,

    description TEXT NOT NULL,

    expected_status SMALLINT,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    execution_timeout_ms INTEGER NOT NULL DEFAULT 5000,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_expected_status
        CHECK (
            expected_status IS NULL
            OR expected_status BETWEEN 100 AND 599
        ),

    CONSTRAINT valid_timeout
        CHECK (execution_timeout_ms BETWEEN 100 AND 300000)
);

-- ==========================================================
-- 7. TEST EXECUTION BATCHES
-- ==========================================================

CREATE TABLE test_executions (
    execution_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES test_environments(environment_id),

    execution_name VARCHAR(200) NOT NULL,

    execution_status test_status
        NOT NULL DEFAULT 'RUNNING',

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    completed_at TIMESTAMPTZ,

    initiated_by VARCHAR(100) NOT NULL,

    CONSTRAINT valid_execution_timing
        CHECK (
            completed_at IS NULL
            OR completed_at >= started_at
        )
);

-- ==========================================================
-- 8. INDIVIDUAL TEST RESULTS
-- ==========================================================

CREATE TABLE test_results (
    result_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    execution_id BIGINT NOT NULL
        REFERENCES test_executions(execution_id)
        ON DELETE CASCADE,

    test_case_id BIGINT NOT NULL
        REFERENCES test_cases(test_case_id),

    identity_id BIGINT
        REFERENCES test_identities(identity_id),

    status test_status NOT NULL DEFAULT 'PENDING',

    actual_status SMALLINT,

    response_time_ms NUMERIC(12,3),

    error_message TEXT,

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    CONSTRAINT unique_execution_test
        UNIQUE(execution_id, test_case_id),

    CONSTRAINT valid_actual_status
        CHECK (
            actual_status IS NULL
            OR actual_status BETWEEN 100 AND 599
        ),

    CONSTRAINT valid_response_time
        CHECK (
            response_time_ms IS NULL
            OR response_time_ms >= 0
        ),

    CONSTRAINT valid_result_timing
        CHECK (
            completed_at IS NULL
            OR started_at IS NULL
            OR completed_at >= started_at
        )
);

-- ==========================================================
-- 9. TEST ASSERTIONS
-- ==========================================================

CREATE TABLE test_assertions (
    assertion_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    result_id BIGINT NOT NULL
        REFERENCES test_results(result_id)
        ON DELETE CASCADE,

    assertion_name VARCHAR(200) NOT NULL,

    assertion_category assertion_type NOT NULL,

    expected_value TEXT,

    actual_value TEXT,

    passed BOOLEAN NOT NULL,

    failure_reason TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT assertion_failure_reason
        CHECK (
            passed = TRUE
            OR failure_reason IS NOT NULL
        )
);

-- ==========================================================
-- 10. INDEXES
-- ==========================================================

CREATE INDEX idx_test_cases_category
    ON test_cases(category, enabled);

CREATE INDEX idx_test_results_execution
    ON test_results(execution_id, status);

CREATE INDEX idx_test_results_case
    ON test_results(test_case_id);

CREATE INDEX idx_test_results_failures
    ON test_results(execution_id, completed_at DESC)
    WHERE status IN ('FAILED', 'ERROR');

CREATE INDEX idx_test_executions_environment
    ON test_executions(environment_id, started_at DESC);

CREATE INDEX idx_test_assertions_failures
    ON test_assertions(result_id)
    WHERE passed = FALSE;

CREATE INDEX idx_active_overrides
    ON dependency_overrides(environment_id, dependency)
    WHERE active = TRUE;

-- ==========================================================
-- 11. TEST EXECUTION VALIDATION TRIGGER
-- ==========================================================

CREATE OR REPLACE FUNCTION validate_test_result()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    parent_status test_status;
    parent_environment BIGINT;
    identity_environment BIGINT;
BEGIN
    SELECT execution_status, environment_id
    INTO parent_status, parent_environment
    FROM test_executions
    WHERE execution_id = NEW.execution_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Execution % does not exist',
            NEW.execution_id;
    END IF;

    IF parent_status <> 'RUNNING' THEN
        RAISE EXCEPTION
            'Cannot add test result to a non-running execution';
    END IF;

    IF NEW.identity_id IS NOT NULL THEN
        SELECT environment_id
        INTO identity_environment
        FROM test_identities
        WHERE identity_id = NEW.identity_id
        AND enabled = TRUE;

        IF NOT FOUND THEN
            RAISE EXCEPTION
                'Test identity is missing or disabled';
        END IF;

        IF identity_environment <> parent_environment THEN
            RAISE EXCEPTION
                'Test identity belongs to another environment';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_test_result
BEFORE INSERT ON test_results
FOR EACH ROW
EXECUTE FUNCTION validate_test_result();

-- ==========================================================
-- 12. EXECUTION COMPLETION VALIDATION
-- ==========================================================

CREATE OR REPLACE FUNCTION validate_execution_completion()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.execution_status IN (
        'PASSED',
        'FAILED',
        'SKIPPED',
        'ERROR'
    ) THEN

        IF NEW.completed_at IS NULL THEN
            RAISE EXCEPTION
                'Completed execution requires completed_at';
        END IF;

        IF EXISTS (
            SELECT 1
            FROM test_results
            WHERE execution_id = NEW.execution_id
            AND status IN ('PENDING', 'RUNNING')
        ) THEN
            RAISE EXCEPTION
                'Cannot complete execution with unfinished tests';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_execution_completion
BEFORE UPDATE OF execution_status ON test_executions
FOR EACH ROW
EXECUTE FUNCTION validate_execution_completion();

-- ==========================================================
-- 13. TEST EXECUTION PROCEDURE
-- ==========================================================

CREATE OR REPLACE PROCEDURE complete_test_execution(
    p_execution_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    total_count BIGINT;
    passed_count BIGINT;
    failed_count BIGINT;
    error_count BIGINT;
    skipped_count BIGINT;
    final_status test_status;
BEGIN

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE status = 'PASSED'),
        COUNT(*) FILTER (WHERE status = 'FAILED'),
        COUNT(*) FILTER (WHERE status = 'ERROR'),
        COUNT(*) FILTER (WHERE status = 'SKIPPED')
    INTO
        total_count,
        passed_count,
        failed_count,
        error_count,
        skipped_count
    FROM test_results
    WHERE execution_id = p_execution_id;

    IF total_count = 0 THEN
        RAISE EXCEPTION
            'Execution cannot be completed without test results';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM test_results
        WHERE execution_id = p_execution_id
        AND status IN ('PENDING', 'RUNNING')
    ) THEN
        RAISE EXCEPTION
            'Some tests have not completed';
    END IF;

    final_status :=
        CASE
            WHEN error_count > 0 THEN 'ERROR'::test_status
            WHEN failed_count > 0 THEN 'FAILED'::test_status
            WHEN passed_count = 0 AND skipped_count > 0
                THEN 'SKIPPED'::test_status
            ELSE 'PASSED'::test_status
        END;

    UPDATE test_executions
    SET
        execution_status = final_status,
        completed_at = NOW()
    WHERE execution_id = p_execution_id
    AND execution_status = 'RUNNING';

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Execution does not exist or is already completed';
    END IF;

END;
$$;

-- ==========================================================
-- 14. TEST ELIGIBILITY FUNCTION
-- ==========================================================

CREATE OR REPLACE FUNCTION is_test_eligible(
    p_test_case_id BIGINT,
    p_environment_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    eligible BOOLEAN;
BEGIN

    SELECT
        tc.enabled
        AND te.status = 'ACTIVE'
    INTO eligible
    FROM test_cases tc
    CROSS JOIN test_environments te
    WHERE tc.test_case_id = p_test_case_id
    AND te.environment_id = p_environment_id;

    RETURN COALESCE(eligible, FALSE);

END;
$$;

-- ==========================================================
-- 15. REPORTING VIEW
-- ==========================================================

CREATE OR REPLACE VIEW test_execution_summary AS
SELECT
    e.execution_id,
    e.execution_name,
    e.execution_status,
    e.started_at,
    e.completed_at,
    env.environment_name,

    COUNT(r.result_id) AS total_tests,

    COUNT(r.result_id) FILTER (
        WHERE r.status = 'PASSED'
    ) AS passed_tests,

    COUNT(r.result_id) FILTER (
        WHERE r.status = 'FAILED'
    ) AS failed_tests,

    COUNT(r.result_id) FILTER (
        WHERE r.status = 'ERROR'
    ) AS error_tests,

    COUNT(r.result_id) FILTER (
        WHERE r.status = 'SKIPPED'
    ) AS skipped_tests,

    ROUND(
        AVG(r.response_time_ms),
        3
    ) AS average_response_time_ms

FROM test_executions e

JOIN test_environments env
    ON env.environment_id = e.environment_id

LEFT JOIN test_results r
    ON r.execution_id = e.execution_id

GROUP BY
    e.execution_id,
    e.execution_name,
    e.execution_status,
    e.started_at,
    e.completed_at,
    env.environment_name;

-- ==========================================================
-- 16. SAMPLE ENVIRONMENTS
-- ==========================================================

INSERT INTO test_environments (
    environment_name,
    base_url,
    status
)
VALUES
(
    'LOCAL',
    'http://127.0.0.1:8000',
    'ACTIVE'
),
(
    'STAGING',
    'https://staging.example.test',
    'ACTIVE'
),
(
    'MAINTENANCE',
    'https://maintenance.example.test',
    'MAINTENANCE'
);

-- ==========================================================
-- 17. SAMPLE API ENDPOINTS
-- ==========================================================

INSERT INTO api_endpoints (
    endpoint_path,
    http_method,
    requires_authentication,
    required_role,
    description
)
VALUES
(
    '/health',
    'GET',
    FALSE,
    'ANONYMOUS',
    'Application health endpoint'
),
(
    '/items',
    'GET',
    TRUE,
    'USER',
    'Retrieve item collection'
),
(
    '/items',
    'POST',
    TRUE,
    'ADMIN',
    'Create an item'
),
(
    '/admin',
    'GET',
    TRUE,
    'ADMIN',
    'Administrator dashboard'
);

-- ==========================================================
-- 18. SAMPLE TEST IDENTITIES
-- ==========================================================

INSERT INTO test_identities (
    environment_id,
    username,
    role,
    token_reference
)
SELECT
    environment_id,
    identity.username,
    identity.role,
    identity.token_reference
FROM test_environments env
CROSS JOIN (
    VALUES
        (
            'test_user',
            'USER'::identity_role,
            'USER_TOKEN_REFERENCE'
        ),
        (
            'test_admin',
            'ADMIN'::identity_role,
            'ADMIN_TOKEN_REFERENCE'
        ),
        (
            'disabled_user',
            'USER'::identity_role,
            'DISABLED_TOKEN_REFERENCE'
        )
) AS identity(username, role, token_reference)
WHERE env.environment_name = 'LOCAL';

UPDATE test_identities
SET enabled = FALSE
WHERE username = 'disabled_user';

-- ==========================================================
-- 19. SAMPLE DEPENDENCY OVERRIDES
-- ==========================================================

INSERT INTO dependency_overrides (
    environment_id,
    override_name,
    dependency,
    replacement_name,
    active
)
SELECT
    environment_id,
    'isolated_repository',
    'REPOSITORY',
    'InMemoryItemRepository',
    TRUE
FROM test_environments
WHERE environment_name = 'LOCAL';

INSERT INTO dependency_overrides (
    environment_id,
    override_name,
    dependency,
    replacement_name,
    active
)
SELECT
    environment_id,
    'mock_authentication',
    'AUTHENTICATION',
    'TestAuthenticationProvider',
    TRUE
FROM test_environments
WHERE environment_name = 'LOCAL';

-- ==========================================================
-- 20. SAMPLE TEST CASES
-- ==========================================================

INSERT INTO test_cases (
    endpoint_id,
    test_name,
    category,
    description,
    expected_status
)
SELECT
    endpoint_id,
    test.test_name,
    test.category,
    test.description,
    test.expected_status
FROM api_endpoints endpoint
CROSS JOIN (
    VALUES
        (
            '/health',
            'GET',
            'health_returns_200',
            'CONTRACT'::test_category,
            'Health endpoint returns HTTP 200',
            200
        ),
        (
            '/items',
            'GET',
            'missing_token_returns_401',
            'AUTHENTICATION'::test_category,
            'Missing authentication must be rejected',
            401
        ),
        (
            '/items',
            'GET',
            'valid_user_returns_200',
            'AUTHENTICATION'::test_category,
            'Valid user retrieves items',
            200
        ),
        (
            '/admin',
            'GET',
            'regular_user_returns_403',
            'AUTHORIZATION'::test_category,
            'Regular user cannot access admin dashboard',
            403
        ),
        (
            '/admin',
            'GET',
            'admin_returns_200',
            'AUTHORIZATION'::test_category,
            'Administrator can access dashboard',
            200
        ),
        (
            '/items',
            'POST',
            'invalid_price_returns_422',
            'VALIDATION'::test_category,
            'Negative item price is rejected',
            422
        ),
        (
            '/items',
            'GET',
            'repository_override_is_isolated',
            'ISOLATION'::test_category,
            'Test repository does not share production state',
            200
        )
) AS test(
    endpoint_path,
    http_method,
    test_name,
    category,
    description,
    expected_status
)
WHERE endpoint.endpoint_path = test.endpoint_path
AND endpoint.http_method = test.http_method;

-- ==========================================================
-- 21. SAMPLE EXECUTION BATCH
-- ==========================================================

INSERT INTO test_executions (
    environment_id,
    execution_name,
    execution_status,
    initiated_by
)
SELECT
    environment_id,
    'LOCAL_INTEGRATION_RUN_001',
    'RUNNING',
    'test_engineer'
FROM test_environments
WHERE environment_name = 'LOCAL';

-- ==========================================================
-- 22. REGISTER TEST RESULTS
-- ==========================================================

INSERT INTO test_results (
    execution_id,
    test_case_id,
    identity_id,
    status,
    actual_status,
    response_time_ms,
    started_at,
    completed_at
)
SELECT
    execution.execution_id,
    test.test_case_id,
    identity.identity_id,
    sample.status,
    sample.actual_status,
    sample.response_time_ms,
    NOW() - INTERVAL '2 seconds',
    NOW()
FROM test_executions execution

JOIN test_environments environment
    ON environment.environment_id = execution.environment_id

CROSS JOIN (
    VALUES
        ('health_returns_200', 'PASSED'::test_status, 200, 4.2),
        ('missing_token_returns_401', 'PASSED'::test_status, 401, 3.1),
        ('valid_user_returns_200', 'PASSED'::test_status, 200, 8.5),
        ('regular_user_returns_403', 'PASSED'::test_status, 403, 5.4),
        ('admin_returns_200', 'PASSED'::test_status, 200, 6.8),
        ('invalid_price_returns_422', 'FAILED'::test_status, 500, 9.7),
        ('repository_override_is_isolated', 'PASSED'::test_status, 200, 2.9)
) AS sample(
    test_name,
    status,
    actual_status,
    response_time_ms
)

JOIN test_cases test
    ON test.test_name = sample.test_name

LEFT JOIN test_identities identity
    ON identity.environment_id = environment.environment_id
    AND identity.username =
        CASE
            WHEN sample.test_name = 'admin_returns_200'
                THEN 'test_admin'
            WHEN sample.test_name = 'regular_user_returns_403'
                THEN 'test_user'
            ELSE 'test_user'
        END

WHERE execution.execution_name = 'LOCAL_INTEGRATION_RUN_001';

-- ==========================================================
-- 23. ASSERTION RECORDS
-- ==========================================================

INSERT INTO test_assertions (
    result_id,
    assertion_name,
    assertion_category,
    expected_value,
    actual_value,
    passed,
    failure_reason
)
SELECT
    result_id,
    'HTTP status validation',
    'STATUS_CODE',
    expected.expected_status::TEXT,
    result.actual_status::TEXT,
    result.actual_status = expected.expected_status,

    CASE
        WHEN result.actual_status <> expected.expected_status
            THEN 'Unexpected HTTP status returned'
        ELSE NULL
    END

FROM test_results result

JOIN test_cases test
    ON test.test_case_id = result.test_case_id

CROSS JOIN LATERAL (
    SELECT test.expected_status
) expected;

-- ==========================================================
-- 24. COMPLETE EXECUTION
-- ==========================================================

CALL complete_test_execution(
    (
        SELECT execution_id
        FROM test_executions
        WHERE execution_name = 'LOCAL_INTEGRATION_RUN_001'
    )
);

-- ==========================================================
-- 25. QUERY: TEST CASE RETRIEVAL
-- ==========================================================

SELECT
    test_name,
    category,
    expected_status,
    execution_timeout_ms
FROM test_cases
WHERE enabled = TRUE
ORDER BY category, test_name;

-- ==========================================================
-- 26. QUERY: AUTHENTICATION TEST IDENTITIES
-- ==========================================================

SELECT
    username,
    role,
    enabled,
    token_reference
FROM test_identities
WHERE environment_id = (
    SELECT environment_id
    FROM test_environments
    WHERE environment_name = 'LOCAL'
)
ORDER BY role, username;

-- ==========================================================
-- 27. QUERY: ACTIVE DEPENDENCY OVERRIDES
-- ==========================================================

SELECT
    override_name,
    dependency,
    replacement_name,
    active
FROM dependency_overrides
WHERE active = TRUE
ORDER BY dependency;

-- ==========================================================
-- 28. QUERY: TEST EXECUTION REPORT
-- ==========================================================

SELECT *
FROM test_execution_summary
ORDER BY started_at DESC;

-- ==========================================================
-- 29. QUERY: FAILED TESTS
-- ==========================================================

SELECT
    execution.execution_name,
    test.test_name,
    result.status,
    result.actual_status,
    test.expected_status,
    result.response_time_ms,
    result.error_message
FROM test_results result

JOIN test_executions execution
    ON execution.execution_id = result.execution_id

JOIN test_cases test
    ON test.test_case_id = result.test_case_id

WHERE result.status IN ('FAILED', 'ERROR')
ORDER BY result.completed_at DESC;

-- ==========================================================
-- 30. QUERY: ASSERTION FAILURE DETAILS
-- ==========================================================

SELECT
    test.test_name,
    assertion.assertion_name,
    assertion.assertion_category,
    assertion.expected_value,
    assertion.actual_value,
    assertion.failure_reason
FROM test_assertions assertion

JOIN test_results result
    ON result.result_id = assertion.result_id

JOIN test_cases test
    ON test.test_case_id = result.test_case_id

WHERE assertion.passed = FALSE;

-- ==========================================================
-- 31. QUERY: TEST PERFORMANCE AGGREGATION
-- ==========================================================

SELECT
    test.category,
    COUNT(*) AS total_executions,

    ROUND(
        AVG(result.response_time_ms),
        3
    ) AS average_response_ms,

    ROUND(
        MAX(result.response_time_ms),
        3
    ) AS maximum_response_ms,

    COUNT(*) FILTER (
        WHERE result.status = 'PASSED'
    ) AS passed,

    COUNT(*) FILTER (
        WHERE result.status = 'FAILED'
    ) AS failed

FROM test_results result

JOIN test_cases test
    ON test.test_case_id = result.test_case_id

GROUP BY test.category
ORDER BY test.category;

-- ==========================================================
-- 32. QUERY: TEST ELIGIBILITY
-- ==========================================================

SELECT
    test.test_name,
    environment.environment_name,
    is_test_eligible(
        test.test_case_id,
        environment.environment_id
    ) AS eligible
FROM test_cases test

CROSS JOIN test_environments environment

ORDER BY environment.environment_name, test.test_name;

-- ==========================================================
-- 33. QUERY: AUTHENTICATION COVERAGE
-- ==========================================================

SELECT
    endpoint.endpoint_path,
    endpoint.http_method,
    endpoint.required_role,

    COUNT(identity.identity_id) FILTER (
        WHERE identity.role = 'USER'
        AND identity.enabled
    ) AS active_users,

    COUNT(identity.identity_id) FILTER (
        WHERE identity.role = 'ADMIN'
        AND identity.enabled
    ) AS active_admins

FROM api_endpoints endpoint

CROSS JOIN test_environments environment

LEFT JOIN test_identities identity
    ON identity.environment_id = environment.environment_id

WHERE environment.environment_name = 'LOCAL'
GROUP BY
    endpoint.endpoint_id,
    endpoint.endpoint_path,
    endpoint.http_method,
    endpoint.required_role
ORDER BY endpoint.endpoint_path;

-- ==========================================================
-- 34. QUERY: FAILED ASSERTION RATE
-- ==========================================================

SELECT
    assertion_category,
    COUNT(*) AS total_assertions,

    COUNT(*) FILTER (
        WHERE passed = TRUE
    ) AS passed_assertions,

    COUNT(*) FILTER (
        WHERE passed = FALSE
    ) AS failed_assertions,

    ROUND(
        100.0 * COUNT(*) FILTER (
            WHERE passed = FALSE
        ) / NULLIF(COUNT(*), 0),
        2
    ) AS failure_percentage

FROM test_assertions
GROUP BY assertion_category
ORDER BY failure_percentage DESC;

-- ==========================================================
-- 35. TRANSACTION FAILURE DEMONSTRATION
-- ==========================================================

-- The invalid test case demonstrates a failed validation.
-- A savepoint allows the transaction to recover.

SAVEPOINT before_invalid_test;

DO $$
BEGIN
    BEGIN
        INSERT INTO test_cases (
            test_name,
            category,
            description,
            expected_status,
            execution_timeout_ms
        )
        VALUES (
            'invalid_timeout_example',
            'VALIDATION',
            'Intentionally invalid timeout',
            200,
            0
        );

    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE
            'Invalid test case rejected by database constraint';
    END;
END;
$$;

RELEASE SAVEPOINT before_invalid_test;

-- ==========================================================
-- 36. DATA INTEGRITY VERIFICATION
-- ==========================================================

DO $$
DECLARE
    invalid_results BIGINT;
    invalid_assertions BIGINT;
BEGIN

    SELECT COUNT(*)
    INTO invalid_results
    FROM test_results result
    JOIN test_executions execution
        ON execution.execution_id = result.execution_id
    WHERE result.completed_at IS NOT NULL
    AND execution.completed_at IS NULL;

    IF invalid_results > 0 THEN
        RAISE EXCEPTION
            'Inconsistent completed test results detected';
    END IF;

    SELECT COUNT(*)
    INTO invalid_assertions
    FROM test_assertions
    WHERE passed = FALSE
    AND failure_reason IS NULL;

    IF invalid_assertions > 0 THEN
        RAISE EXCEPTION
            'Failed assertions without failure reasons detected';
    END IF;

    RAISE NOTICE
        'Test database integrity checks passed';

END;
$$;

COMMIT;
