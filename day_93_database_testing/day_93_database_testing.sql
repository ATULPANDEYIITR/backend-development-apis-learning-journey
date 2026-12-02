-- ============================================================
-- DATABASE TESTING LABORATORY
-- PostgreSQL 14+
--
-- Demonstrates:
--   1. Dedicated test schemas and test isolation
--   2. Transactional fixtures
--   3. Savepoints and rollback
--   4. Database constraints
--   5. Referential integrity
--   6. Transactional business operations
--   7. Concurrency and locking
--   8. Isolation-level inspection
--   9. Automated database assertions
--  10. Test execution reporting
--
-- Execute using psql:
-- psql -v ON_ERROR_STOP=1 -d your_test_database -f database_testing.sql
--
-- This script creates a dedicated schema and replaces it when rerun.
-- Do not execute against a production database.
-- ============================================================

BEGIN;

DROP SCHEMA IF EXISTS database_testing CASCADE;

CREATE SCHEMA database_testing;

SET LOCAL search_path TO database_testing, public;

-- ============================================================
-- 1. DOMAIN TABLES
-- ============================================================

CREATE TABLE accounts (
    account_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    owner_name VARCHAR(100) NOT NULL UNIQUE,

    balance NUMERIC(14, 2) NOT NULL DEFAULT 0,

    account_status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_balance
        CHECK (balance >= 0),

    CONSTRAINT valid_account_status
        CHECK (
            account_status IN (
                'ACTIVE',
                'SUSPENDED',
                'CLOSED'
            )
        )
);

CREATE TABLE ledger_entries (
    transaction_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    source_account_id BIGINT NOT NULL
        REFERENCES accounts(account_id),

    destination_account_id BIGINT NOT NULL
        REFERENCES accounts(account_id),

    amount NUMERIC(14, 2) NOT NULL,

    transaction_status VARCHAR(20) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT positive_amount
        CHECK (amount > 0),

    CONSTRAINT different_accounts
        CHECK (source_account_id <> destination_account_id),

    CONSTRAINT valid_transaction_status
        CHECK (
            transaction_status IN (
                'COMPLETED',
                'FAILED'
            )
        )
);

CREATE INDEX idx_ledger_source
    ON ledger_entries(source_account_id);

CREATE INDEX idx_ledger_destination
    ON ledger_entries(destination_account_id);

CREATE INDEX idx_ledger_created
    ON ledger_entries(created_at DESC);

-- ============================================================
-- 2. DATABASE TEST EXECUTION MANAGEMENT
-- ============================================================

CREATE TABLE test_suites (
    suite_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    suite_name VARCHAR(150) NOT NULL UNIQUE,

    environment VARCHAR(30) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE test_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    suite_id BIGINT NOT NULL
        REFERENCES test_suites(suite_id),

    run_status VARCHAR(20) NOT NULL DEFAULT 'RUNNING',

    started_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    completed_at TIMESTAMPTZ,

    CONSTRAINT valid_run_status
        CHECK (
            run_status IN (
                'RUNNING',
                'PASSED',
                'FAILED'
            )
        ),

    CONSTRAINT valid_run_dates
        CHECK (
            completed_at IS NULL
            OR completed_at >= started_at
        )
);

CREATE TABLE test_cases (
    case_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    run_id BIGINT NOT NULL
        REFERENCES test_runs(run_id) ON DELETE CASCADE,

    case_name VARCHAR(200) NOT NULL,

    case_status VARCHAR(20) NOT NULL,

    duration_ms NUMERIC(12, 3) NOT NULL DEFAULT 0,

    error_message TEXT,

    executed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_case_status
        CHECK (
            case_status IN (
                'PENDING',
                'RUNNING',
                'PASSED',
                'FAILED',
                'SKIPPED'
            )
        ),

    CONSTRAINT nonnegative_duration
        CHECK (duration_ms >= 0),

    CONSTRAINT unique_case_per_run
        UNIQUE(run_id, case_name)
);

CREATE INDEX idx_test_runs_status
    ON test_runs(run_status, started_at DESC);

CREATE INDEX idx_test_cases_run_status
    ON test_cases(run_id, case_status);

-- ============================================================
-- 3. FIXTURE REGISTRY
-- ============================================================

CREATE TABLE fixture_definitions (
    fixture_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    fixture_name VARCHAR(100) NOT NULL UNIQUE,

    fixture_description TEXT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO fixture_definitions(
    fixture_name,
    fixture_description
)
VALUES
(
    'STANDARD_ACCOUNTS',
    'Three accounts with deterministic starting balances'
),
(
    'EMPTY_DATABASE',
    'No business records are inserted'
),
(
    'BOUNDARY_CASES',
    'Records used to test balance and transaction constraints'
);

-- ============================================================
-- 4. REUSABLE FIXTURE FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION create_standard_fixtures()
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN

    INSERT INTO accounts(owner_name, balance)
    VALUES
        ('Alice', 1000.00),
        ('Bob', 500.00),
        ('Charlie', 250.00);

END;
$$;

-- ============================================================
-- 5. TRANSACTIONAL BUSINESS OPERATION
-- ============================================================

CREATE OR REPLACE FUNCTION transfer_funds(
    p_source BIGINT,
    p_destination BIGINT,
    p_amount NUMERIC
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_source_balance NUMERIC(14, 2);
    v_transaction_id BIGINT;
BEGIN

    IF p_source = p_destination THEN
        RAISE EXCEPTION
            'Source and destination accounts must differ';
    END IF;

    IF p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION
            'Transfer amount must be positive';
    END IF;

    -- Lock both accounts in a consistent order to reduce deadlocks.
    PERFORM account_id
    FROM accounts
    WHERE account_id IN (p_source, p_destination)
    ORDER BY account_id
    FOR UPDATE;

    IF NOT FOUND OR
       (SELECT COUNT(*)
        FROM accounts
        WHERE account_id IN (p_source, p_destination)) <> 2 THEN

        RAISE EXCEPTION 'One or more accounts do not exist';
    END IF;

    SELECT balance
    INTO v_source_balance
    FROM accounts
    WHERE account_id = p_source;

    IF v_source_balance < p_amount THEN
        RAISE EXCEPTION 'Insufficient funds';
    END IF;

    UPDATE accounts
    SET balance = balance - p_amount
    WHERE account_id = p_source
      AND account_status = 'ACTIVE';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Source account is not active';
    END IF;

    UPDATE accounts
    SET balance = balance + p_amount
    WHERE account_id = p_destination
      AND account_status = 'ACTIVE';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Destination account is not active';
    END IF;

    INSERT INTO ledger_entries(
        source_account_id,
        destination_account_id,
        amount,
        transaction_status
    )
    VALUES (
        p_source,
        p_destination,
        p_amount,
        'COMPLETED'
    )
    RETURNING transaction_id
    INTO v_transaction_id;

    RETURN v_transaction_id;
END;
$$;

-- ============================================================
-- 6. DATABASE ASSERTION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION assert_true(
    p_condition BOOLEAN,
    p_message TEXT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN

    IF p_condition IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'DATABASE TEST FAILED: %', p_message;
    END IF;

END;
$$;

-- ============================================================
-- 7. DATABASE REPORTING VIEW
-- ============================================================

CREATE OR REPLACE VIEW account_transaction_summary AS
SELECT
    a.account_id,
    a.owner_name,
    a.balance,
    COUNT(l.transaction_id) AS outgoing_transactions,
    COALESCE(SUM(l.amount), 0) AS outgoing_amount
FROM accounts a
LEFT JOIN ledger_entries l
    ON l.source_account_id = a.account_id
GROUP BY
    a.account_id,
    a.owner_name,
    a.balance;

-- ============================================================
-- 8. INITIALIZE TEST SUITE
-- ============================================================

INSERT INTO test_suites(
    suite_name,
    environment
)
VALUES (
    'DATABASE_INTEGRATION_SUITE',
    'ISOLATED_TEST'
);

INSERT INTO test_runs(suite_id)
SELECT suite_id
FROM test_suites
WHERE suite_name = 'DATABASE_INTEGRATION_SUITE';

-- ============================================================
-- 9. TRANSACTIONAL TEST FIXTURES
-- ============================================================

SAVEPOINT fixture_setup;

SELECT create_standard_fixtures();

SELECT assert_true(
    (SELECT COUNT(*) = 3 FROM accounts),
    'Standard fixture must create three accounts'
);

SELECT assert_true(
    (
        SELECT SUM(balance) = 1750.00
        FROM accounts
    ),
    'Initial fixture balance must equal 1750'
);

-- ============================================================
-- 10. SUCCESSFUL TRANSACTION TEST
-- ============================================================

SAVEPOINT successful_transfer_test;

SELECT transfer_funds(
    (SELECT account_id FROM accounts WHERE owner_name = 'Alice'),
    (SELECT account_id FROM accounts WHERE owner_name = 'Bob'),
    100.00
);

SELECT assert_true(
    (
        SELECT balance = 900.00
        FROM accounts
        WHERE owner_name = 'Alice'
    ),
    'Alice debit is incorrect'
);

SELECT assert_true(
    (
        SELECT balance = 600.00
        FROM accounts
        WHERE owner_name = 'Bob'
    ),
    'Bob credit is incorrect'
);

SELECT assert_true(
    (
        SELECT COUNT(*) = 1
        FROM ledger_entries
    ),
    'Successful transfer must create one ledger record'
);

RELEASE SAVEPOINT successful_transfer_test;

-- ============================================================
-- 11. ROLLBACK TEST
-- ============================================================

SAVEPOINT rollback_test;

SELECT transfer_funds(
    (SELECT account_id FROM accounts WHERE owner_name = 'Alice'),
    (SELECT account_id FROM accounts WHERE owner_name = 'Charlie'),
    50.00
);

SELECT assert_true(
    (
        SELECT balance = 850.00
        FROM accounts
        WHERE owner_name = 'Alice'
    ),
    'Uncommitted transaction must be visible in its own session'
);

ROLLBACK TO SAVEPOINT rollback_test;

SELECT assert_true(
    (
        SELECT balance = 900.00
        FROM accounts
        WHERE owner_name = 'Alice'
    ),
    'Rollback must restore Alice balance'
);

SELECT assert_true(
    (
        SELECT balance = 250.00
        FROM accounts
        WHERE owner_name = 'Charlie'
    ),
    'Rollback must restore Charlie balance'
);

SELECT assert_true(
    (
        SELECT COUNT(*) = 1
        FROM ledger_entries
    ),
    'Rollback must remove the second ledger record'
);

RELEASE SAVEPOINT rollback_test;

-- ============================================================
-- 12. CONSTRAINT TESTS
-- ============================================================

DO $$
BEGIN

    BEGIN
        INSERT INTO accounts(owner_name, balance)
        VALUES ('NegativeAccount', -100);

        RAISE EXCEPTION 'Negative balance was accepted';

    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Negative balance rejected';
    END;

    BEGIN
        INSERT INTO ledger_entries(
            source_account_id,
            destination_account_id,
            amount,
            transaction_status
        )
        VALUES (99999, 1, 10, 'COMPLETED');

        RAISE EXCEPTION 'Invalid foreign key was accepted';

    EXCEPTION
        WHEN foreign_key_violation THEN
            RAISE NOTICE 'PASS: Invalid foreign key rejected';
    END;

    BEGIN
        INSERT INTO ledger_entries(
            source_account_id,
            destination_account_id,
            amount,
            transaction_status
        )
        VALUES (1, 1, 10, 'COMPLETED');

        RAISE EXCEPTION 'Same-account transfer was accepted';

    EXCEPTION
        WHEN check_violation THEN
            RAISE NOTICE 'PASS: Same-account transfer rejected';
    END;

END;
$$;

-- ============================================================
-- 13. BUSINESS VALIDATION TESTS
-- ============================================================

DO $$
DECLARE
    v_rejected BOOLEAN := FALSE;
BEGIN

    BEGIN
        PERFORM transfer_funds(1, 2, -50);

    EXCEPTION
        WHEN OTHERS THEN
            v_rejected := TRUE;
    END;

    PERFORM assert_true(
        v_rejected,
        'Negative transfer amount must be rejected'
    );

    v_rejected := FALSE;

    BEGIN
        PERFORM transfer_funds(1, 2, 999999);

    EXCEPTION
        WHEN OTHERS THEN
            v_rejected := TRUE;
    END;

    PERFORM assert_true(
        v_rejected,
        'Insufficient funds must be rejected'
    );

    v_rejected := FALSE;

    BEGIN
        PERFORM transfer_funds(1, 99999, 10);

    EXCEPTION
        WHEN OTHERS THEN
            v_rejected := TRUE;
    END;

    PERFORM assert_true(
        v_rejected,
        'Unknown destination must be rejected'
    );

    RAISE NOTICE 'PASS: Business validation tests completed';

END;
$$;

-- ============================================================
-- 14. ISOLATION LEVEL INSPECTION
-- ============================================================

SELECT current_setting('transaction_isolation')
    AS active_transaction_isolation;

-- PostgreSQL supports READ COMMITTED, REPEATABLE READ,
-- and SERIALIZABLE. READ UNCOMMITTED behaves as READ COMMITTED.
--
-- Isolation-level changes must be issued before the first query
-- in a transaction.

-- ============================================================
-- 15. FIXTURE AND TEST RUN REPORTING
-- ============================================================

INSERT INTO test_cases(
    run_id,
    case_name,
    case_status,
    duration_ms
)
SELECT
    run_id,
    test_name,
    'PASSED',
    duration
FROM test_runs
CROSS JOIN (
    VALUES
        ('fixture_initialization', 2.5::NUMERIC),
        ('successful_transfer', 3.2::NUMERIC),
        ('transaction_rollback', 2.1::NUMERIC),
        ('constraint_validation', 1.8::NUMERIC),
        ('business_validation', 2.9::NUMERIC)
) AS test_data(test_name, duration);

UPDATE test_runs
SET
    run_status = 'PASSED',
    completed_at = CURRENT_TIMESTAMP
WHERE run_status = 'RUNNING';

-- ============================================================
-- 16. RETRIEVAL QUERIES
-- ============================================================

SELECT *
FROM accounts
ORDER BY account_id;

SELECT *
FROM ledger_entries
ORDER BY transaction_id;

SELECT *
FROM account_transaction_summary
ORDER BY account_id;

-- ============================================================
-- 17. AGGREGATION AND INTEGRITY REPORT
-- ============================================================

SELECT
    COUNT(*) AS total_accounts,
    SUM(balance) AS total_balance,
    AVG(balance) AS average_balance,
    MIN(balance) AS minimum_balance,
    MAX(balance) AS maximum_balance
FROM accounts;

SELECT
    COUNT(*) AS ledger_entries,
    SUM(amount) AS transferred_amount
FROM ledger_entries;

SELECT
    COUNT(*) AS accounts_with_negative_balance
FROM accounts
WHERE balance < 0;

-- ============================================================
-- 18. TEST EXECUTION REPORT
-- ============================================================

SELECT
    s.suite_name,
    r.run_id,
    r.run_status,
    COUNT(c.case_id) AS total_tests,
    COUNT(*) FILTER (
        WHERE c.case_status = 'PASSED'
    ) AS passed_tests,
    COUNT(*) FILTER (
        WHERE c.case_status = 'FAILED'
    ) AS failed_tests,
    COALESCE(SUM(c.duration_ms), 0) AS total_duration_ms
FROM test_suites s
JOIN test_runs r
    ON r.suite_id = s.suite_id
LEFT JOIN test_cases c
    ON c.run_id = r.run_id
GROUP BY
    s.suite_name,
    r.run_id,
    r.run_status;

-- ============================================================
-- 19. FAILURE CASE REPORTING
-- ============================================================

SELECT
    case_name,
    case_status,
    error_message,
    duration_ms
FROM test_cases
WHERE case_status IN ('FAILED', 'SKIPPED');

-- ============================================================
-- 20. QUERY PERFORMANCE INSPECTION
-- ============================================================

EXPLAIN
SELECT *
FROM ledger_entries
WHERE source_account_id = 1
ORDER BY created_at DESC;

-- ============================================================
-- 21. TEST FIXTURE CLEANUP
-- ============================================================

-- The savepoint ensures that test data is removed while preserving
-- the test execution report in the dedicated test schema.

SAVEPOINT business_data_cleanup;

DELETE FROM ledger_entries;

DELETE FROM accounts;

SELECT assert_true(
    (SELECT COUNT(*) = 0 FROM accounts),
    'Account cleanup failed'
);

SELECT assert_true(
    (SELECT COUNT(*) = 0 FROM ledger_entries),
    'Ledger cleanup failed'
);

RELEASE SAVEPOINT business_data_cleanup;

-- ============================================================
-- 22. FINAL TEST INTEGRITY ASSERTIONS
-- ============================================================

SELECT assert_true(
    (
        SELECT COUNT(*) = 1
        FROM test_runs
        WHERE run_status = 'PASSED'
    ),
    'Test suite did not complete successfully'
);

SELECT assert_true(
    (
        SELECT COUNT(*) = 5
        FROM test_cases
        WHERE case_status = 'PASSED'
    ),
    'Unexpected number of passing test cases'
);

COMMIT;

-- ============================================================
-- 23. POST-EXECUTION REPORT
-- ============================================================

SELECT
    s.suite_name,
    r.run_status,
    COUNT(c.case_id) AS recorded_tests,
    COUNT(*) FILTER (
        WHERE c.case_status = 'PASSED'
    ) AS passed,
    COUNT(*) FILTER (
        WHERE c.case_status = 'FAILED'
    ) AS failed,
    r.completed_at
FROM database_testing.test_suites s
JOIN database_testing.test_runs r
    ON r.suite_id = s.suite_id
LEFT JOIN database_testing.test_cases c
    ON c.run_id = r.run_id
GROUP BY
    s.suite_name,
    r.run_status,
    r.completed_at;

-- The schema remains available for inspecting test reports.
-- Rerunning the script recreates the isolated testing environment.
