/*
 * CONTRACT TESTING AND API GOVERNANCE
 *
 * PostgreSQL 15+
 *
 * Models:
 * 1. API providers and consumers
 * 2. API contract definitions and versions
 * 3. Consumer expectations and interactions
 * 4. Provider verification runs
 * 5. Compatibility analysis
 * 6. Repository and Pull Request governance
 * 7. Reviews, approvals, status checks
 * 8. Branch protection and merge eligibility
 *
 * Run in a dedicated development database.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS contract_platform;

SET search_path TO contract_platform, public;

-- ==========================================================
-- 1. ENUM TYPES
-- ==========================================================

CREATE TYPE contract_state AS ENUM (
    'draft',
    'published',
    'verified',
    'failed',
    'deprecated'
);

CREATE TYPE verification_state AS ENUM (
    'pending',
    'running',
    'passed',
    'failed',
    'error'
);

CREATE TYPE compatibility_state AS ENUM (
    'compatible',
    'breaking',
    'unknown'
);

CREATE TYPE field_type AS ENUM (
    'string',
    'integer',
    'number',
    'boolean',
    'object',
    'array'
);

CREATE TYPE review_state AS ENUM (
    'approved',
    'changes_requested',
    'commented'
);

CREATE TYPE check_state AS ENUM (
    'pending',
    'passed',
    'failed',
    'error'
);

CREATE TYPE pull_request_state AS ENUM (
    'open',
    'closed',
    'merged'
);

CREATE TYPE merge_strategy AS ENUM (
    'merge_commit',
    'squash',
    'rebase'
);

-- ==========================================================
-- 2. ORGANIZATIONS, USERS, PROVIDERS, CONSUMERS
-- ==========================================================

CREATE TABLE organizations (
    organization_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organization_name VARCHAR(150) NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE platform_users (
    user_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id),
    username VARCHAR(80) NOT NULL,
    email VARCHAR(255) NOT NULL,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (organization_id, username),
    UNIQUE (organization_id, email)
);

CREATE TABLE api_providers (
    provider_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id),
    provider_name VARCHAR(150) NOT NULL,
    base_url TEXT NOT NULL,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (organization_id, provider_name),
    CHECK (base_url ~ '^https?://')
);

CREATE TABLE api_consumers (
    consumer_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id),
    consumer_name VARCHAR(150) NOT NULL,
    description TEXT,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (organization_id, consumer_name)
);

-- ==========================================================
-- 3. API CONTRACTS
-- ==========================================================

CREATE TABLE api_contracts (
    contract_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    provider_id BIGINT NOT NULL
        REFERENCES api_providers(provider_id),

    consumer_id BIGINT NOT NULL
        REFERENCES api_consumers(consumer_id),

    contract_name VARCHAR(150) NOT NULL,

    endpoint TEXT NOT NULL,

    http_method VARCHAR(10) NOT NULL,

    contract_version VARCHAR(30) NOT NULL,

    expected_status SMALLINT NOT NULL DEFAULT 200,

    state contract_state NOT NULL DEFAULT 'draft',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    published_at TIMESTAMPTZ,

    UNIQUE (
        provider_id,
        consumer_id,
        contract_name,
        contract_version
    ),

    CHECK (endpoint LIKE '/%'),

    CHECK (
        http_method IN (
            'GET', 'POST', 'PUT', 'PATCH', 'DELETE'
        )
    ),

    CHECK (contract_version ~ '^[0-9]+\.[0-9]+\.[0-9]+$'),

    CHECK (expected_status BETWEEN 100 AND 599),

    CHECK (
        (state = 'draft' AND published_at IS NULL)
        OR
        (state <> 'draft' AND published_at IS NOT NULL)
    )
);

CREATE INDEX idx_contracts_provider_state
    ON api_contracts(provider_id, state);

CREATE INDEX idx_contracts_consumer
    ON api_contracts(consumer_id);

CREATE INDEX idx_contracts_endpoint
    ON api_contracts(endpoint, http_method);

-- ==========================================================
-- 4. CONTRACT REQUEST AND RESPONSE SCHEMAS
-- ==========================================================

CREATE TABLE contract_fields (
    field_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    contract_id BIGINT NOT NULL
        REFERENCES api_contracts(contract_id)
        ON DELETE CASCADE,

    direction VARCHAR(10) NOT NULL,

    field_name VARCHAR(150) NOT NULL,

    data_type field_type NOT NULL,

    required BOOLEAN NOT NULL DEFAULT TRUE,

    nullable BOOLEAN NOT NULL DEFAULT FALSE,

    description TEXT,

    allowed_values JSONB NOT NULL DEFAULT '[]'::jsonb,

    UNIQUE (contract_id, direction, field_name),

    CHECK (direction IN ('request', 'response')),

    CHECK (jsonb_typeof(allowed_values) = 'array'),

    CHECK (
        jsonb_array_length(allowed_values) = 0
        OR data_type = 'string'
    )
);

CREATE INDEX idx_contract_fields_contract
    ON contract_fields(contract_id, direction);

-- ==========================================================
-- 5. CONSUMER EXPECTED INTERACTIONS
-- ==========================================================

CREATE TABLE contract_interactions (
    interaction_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    contract_id BIGINT NOT NULL
        REFERENCES api_contracts(contract_id)
        ON DELETE CASCADE,

    interaction_name VARCHAR(150) NOT NULL,

    request_example JSONB NOT NULL DEFAULT '{}'::jsonb,

    expected_response JSONB NOT NULL DEFAULT '{}'::jsonb,

    expected_status SMALLINT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (contract_id, interaction_name),

    CHECK (jsonb_typeof(request_example) = 'object'),

    CHECK (jsonb_typeof(expected_response) = 'object'),

    CHECK (expected_status BETWEEN 100 AND 599)
);

-- ==========================================================
-- 6. PROVIDER VERIFICATION RUNS
-- ==========================================================

CREATE TABLE verification_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    contract_id BIGINT NOT NULL
        REFERENCES api_contracts(contract_id),

    provider_version VARCHAR(30) NOT NULL,

    state verification_state NOT NULL DEFAULT 'pending',

    executed_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    execution_environment VARCHAR(100),

    total_interactions INTEGER NOT NULL DEFAULT 0,

    passed_interactions INTEGER NOT NULL DEFAULT 0,

    failed_interactions INTEGER NOT NULL DEFAULT 0,

    error_message TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (total_interactions >= 0),

    CHECK (passed_interactions >= 0),

    CHECK (failed_interactions >= 0),

    CHECK (
        passed_interactions + failed_interactions <= total_interactions
    ),

    CHECK (
        completed_at IS NULL OR executed_at IS NOT NULL
    )
);

CREATE INDEX idx_verification_contract_time
    ON verification_runs(contract_id, created_at DESC);

CREATE INDEX idx_verification_state
    ON verification_runs(state, created_at DESC);

CREATE TABLE verification_results (
    result_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    run_id BIGINT NOT NULL
        REFERENCES verification_runs(run_id)
        ON DELETE CASCADE,

    interaction_id BIGINT NOT NULL
        REFERENCES contract_interactions(interaction_id),

    passed BOOLEAN NOT NULL,

    actual_status SMALLINT,

    actual_response JSONB,

    failure_details TEXT,

    duration_ms NUMERIC(12, 3),

    executed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (run_id, interaction_id),

    CHECK (actual_status IS NULL OR actual_status BETWEEN 100 AND 599),

    CHECK (duration_ms IS NULL OR duration_ms >= 0),

    CHECK (
        (passed = TRUE AND failure_details IS NULL)
        OR passed = FALSE
    )
);

CREATE INDEX idx_verification_results_run
    ON verification_results(run_id, passed);

-- ==========================================================
-- 7. COMPATIBILITY ANALYSIS
-- ==========================================================

CREATE TABLE compatibility_reports (
    report_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    old_contract_id BIGINT NOT NULL
        REFERENCES api_contracts(contract_id),

    new_contract_id BIGINT NOT NULL
        REFERENCES api_contracts(contract_id),

    classification compatibility_state NOT NULL,

    breaking_change_count INTEGER NOT NULL DEFAULT 0,

    analysis_details JSONB NOT NULL DEFAULT '[]'::jsonb,

    analyzed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (old_contract_id <> new_contract_id),

    CHECK (breaking_change_count >= 0),

    CHECK (jsonb_typeof(analysis_details) = 'array')
);

CREATE INDEX idx_compatibility_new_contract
    ON compatibility_reports(new_contract_id, analyzed_at DESC);

-- ==========================================================
-- 8. REPOSITORY DEVELOPMENT MODEL
-- ==========================================================

CREATE TABLE repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id),

    repository_name VARCHAR(150) NOT NULL,

    default_branch VARCHAR(100) NOT NULL DEFAULT 'main',

    private BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (organization_id, repository_name)
);

CREATE TABLE branches (
    branch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id)
        ON DELETE CASCADE,

    branch_name VARCHAR(150) NOT NULL,

    head_commit VARCHAR(64) NOT NULL,

    protected BOOLEAN NOT NULL DEFAULT FALSE,

    deleted_at TIMESTAMPTZ,

    UNIQUE (repository_id, branch_name),

    CHECK (length(head_commit) BETWEEN 7 AND 64)
);

CREATE INDEX idx_branches_repository
    ON branches(repository_id);

CREATE TABLE commits (
    commit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),

    commit_hash VARCHAR(64) NOT NULL,

    author_id BIGINT NOT NULL
        REFERENCES platform_users(user_id),

    message TEXT NOT NULL,

    parent_hash VARCHAR(64),

    committed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (repository_id, commit_hash),

    CHECK (length(commit_hash) BETWEEN 7 AND 64)
);

CREATE TABLE pull_requests (
    pull_request_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),

    source_branch_id BIGINT NOT NULL
        REFERENCES branches(branch_id),

    target_branch_id BIGINT NOT NULL
        REFERENCES branches(branch_id),

    author_id BIGINT NOT NULL
        REFERENCES platform_users(user_id),

    title VARCHAR(250) NOT NULL,

    description TEXT,

    state pull_request_state NOT NULL DEFAULT 'open',

    is_draft BOOLEAN NOT NULL DEFAULT FALSE,

    source_head_commit VARCHAR(64) NOT NULL,

    target_head_commit VARCHAR(64) NOT NULL,

    merge_method merge_strategy,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    merged_at TIMESTAMPTZ,

    UNIQUE (pull_request_id, repository_id),

    CHECK (source_branch_id <> target_branch_id),

    CHECK (
        (state = 'merged' AND merged_at IS NOT NULL AND merge_method IS NOT NULL)
        OR
        (state <> 'merged' AND merged_at IS NULL)
    )
);

CREATE INDEX idx_pull_requests_repository_state
    ON pull_requests(repository_id, state);

CREATE INDEX idx_pull_requests_author
    ON pull_requests(author_id, created_at DESC);

CREATE TABLE pull_request_commits (
    pull_request_id BIGINT NOT NULL
        REFERENCES pull_requests(pull_request_id)
        ON DELETE CASCADE,

    commit_id BIGINT NOT NULL
        REFERENCES commits(commit_id),

    PRIMARY KEY (pull_request_id, commit_id)
);

-- ==========================================================
-- 9. REVIEW DECISIONS AND COMMENTS
-- ==========================================================

CREATE TABLE reviews (
    review_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pull_request_id BIGINT NOT NULL
        REFERENCES pull_requests(pull_request_id)
        ON DELETE CASCADE,

    reviewer_id BIGINT NOT NULL
        REFERENCES platform_users(user_id),

    state review_state NOT NULL,

    dismissed BOOLEAN NOT NULL DEFAULT FALSE,

    review_body TEXT,

    submitted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (review_id, pull_request_id)
);

CREATE INDEX idx_reviews_pull_request
    ON reviews(pull_request_id, state, dismissed);

CREATE TABLE review_comments (
    comment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    review_id BIGINT NOT NULL
        REFERENCES reviews(review_id)
        ON DELETE CASCADE,

    file_path TEXT NOT NULL,

    line_number INTEGER NOT NULL,

    comment_body TEXT NOT NULL,

    resolved BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (line_number > 0),

    CHECK (length(comment_body) > 0)
);

CREATE INDEX idx_review_comments_resolution
    ON review_comments(review_id, resolved);

-- ==========================================================
-- 10. REQUIRED AUTOMATED CHECKS
-- ==========================================================

CREATE TABLE status_checks (
    status_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pull_request_id BIGINT NOT NULL
        REFERENCES pull_requests(pull_request_id)
        ON DELETE CASCADE,

    check_name VARCHAR(150) NOT NULL,

    state check_state NOT NULL DEFAULT 'pending',

    run_id BIGINT
        REFERENCES verification_runs(run_id),

    details JSONB NOT NULL DEFAULT '{}'::jsonb,

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    UNIQUE (pull_request_id, check_name),

    CHECK (jsonb_typeof(details) = 'object')
);

CREATE INDEX idx_status_checks_pr_state
    ON status_checks(pull_request_id, state);

-- ==========================================================
-- 11. BRANCH PROTECTION POLICIES
-- ==========================================================

CREATE TABLE branch_protection_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id)
        ON DELETE CASCADE,

    branch_pattern VARCHAR(150) NOT NULL,

    required_approvals INTEGER NOT NULL DEFAULT 1,

    require_resolved_conversations BOOLEAN NOT NULL DEFAULT TRUE,

    require_linear_history BOOLEAN NOT NULL DEFAULT FALSE,

    prohibit_direct_push BOOLEAN NOT NULL DEFAULT TRUE,

    prohibit_force_push BOOLEAN NOT NULL DEFAULT TRUE,

    prohibit_deletion BOOLEAN NOT NULL DEFAULT TRUE,

    administrator_bypass BOOLEAN NOT NULL DEFAULT FALSE,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (repository_id, branch_pattern),

    CHECK (required_approvals >= 0)
);

CREATE TABLE required_status_checks (
    policy_id BIGINT NOT NULL
        REFERENCES branch_protection_policies(policy_id)
        ON DELETE CASCADE,

    check_name VARCHAR(150) NOT NULL,

    PRIMARY KEY (policy_id, check_name)
);

-- ==========================================================
-- 12. CONTRACT VERIFICATION TRIGGER
-- ==========================================================

CREATE OR REPLACE FUNCTION enforce_verification_counts()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.passed_interactions + NEW.failed_interactions
       > NEW.total_interactions THEN
        RAISE EXCEPTION
            'Verification results exceed total interactions';
    END IF;

    IF NEW.state = 'passed'
       AND (
           NEW.failed_interactions > 0
           OR NEW.passed_interactions <> NEW.total_interactions
       ) THEN
        RAISE EXCEPTION
            'A passed run requires every interaction to pass';
    END IF;

    IF NEW.state = 'passed' AND NEW.completed_at IS NULL THEN
        RAISE EXCEPTION
            'Completed timestamp required for passed runs';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_verification_counts
BEFORE INSERT OR UPDATE ON verification_runs
FOR EACH ROW
EXECUTE FUNCTION enforce_verification_counts();

-- ==========================================================
-- 13. PROTECT REVIEWER INTEGRITY
-- ==========================================================

CREATE OR REPLACE FUNCTION prevent_author_self_approval()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    request_author BIGINT;
BEGIN
    SELECT author_id
    INTO request_author
    FROM pull_requests
    WHERE pull_request_id = NEW.pull_request_id;

    IF request_author IS NULL THEN
        RAISE EXCEPTION 'Pull Request does not exist';
    END IF;

    IF NEW.reviewer_id = request_author THEN
        RAISE EXCEPTION
            'Pull Request authors cannot approve their own changes';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_prevent_self_approval
BEFORE INSERT OR UPDATE ON reviews
FOR EACH ROW
EXECUTE FUNCTION prevent_author_self_approval();

-- ==========================================================
-- 14. APPROVAL COUNT FUNCTION
-- ==========================================================

CREATE OR REPLACE FUNCTION get_approval_count(
    p_pull_request_id BIGINT
)
RETURNS INTEGER
LANGUAGE sql
STABLE
AS $$
    SELECT COUNT(DISTINCT reviewer_id)::INTEGER
    FROM reviews
    WHERE pull_request_id = p_pull_request_id
      AND state = 'approved'
      AND dismissed = FALSE;
$$;

-- ==========================================================
-- 15. UNRESOLVED CONVERSATION COUNT
-- ==========================================================

CREATE OR REPLACE FUNCTION get_unresolved_conversation_count(
    p_pull_request_id BIGINT
)
RETURNS INTEGER
LANGUAGE sql
STABLE
AS $$
    SELECT COUNT(*)::INTEGER
    FROM review_comments rc
    JOIN reviews r
      ON r.review_id = rc.review_id
    WHERE r.pull_request_id = p_pull_request_id
      AND rc.resolved = FALSE;
$$;

-- ==========================================================
-- 16. MERGE ELIGIBILITY FUNCTION
-- ==========================================================

CREATE OR REPLACE FUNCTION evaluate_merge_eligibility(
    p_pull_request_id BIGINT
)
RETURNS TABLE (
    eligible BOOLEAN,
    failure_reason TEXT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    pr RECORD;
    policy RECORD;
    approval_count INTEGER;
    unresolved_count INTEGER;
    failed_check_count INTEGER;
    missing_check_count INTEGER;
BEGIN
    SELECT
        p.pull_request_id,
        p.repository_id,
        p.author_id,
        p.state,
        p.is_draft,
        p.source_branch_id,
        p.target_branch_id,
        p.source_head_commit,
        sb.head_commit AS current_source_head,
        tb.head_commit AS current_target_head,
        tb.branch_name AS target_branch_name
    INTO pr
    FROM pull_requests p
    JOIN branches sb ON sb.branch_id = p.source_branch_id
    JOIN branches tb ON tb.branch_id = p.target_branch_id
    WHERE p.pull_request_id = p_pull_request_id;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Pull Request not found'::TEXT;
        RETURN;
    END IF;

    IF pr.state <> 'open' THEN
        RETURN QUERY
        SELECT FALSE, 'Pull Request is not open'::TEXT;
        RETURN;
    END IF;

    IF pr.is_draft THEN
        RETURN QUERY
        SELECT FALSE, 'Draft Pull Request cannot merge'::TEXT;
        RETURN;
    END IF;

    IF pr.source_branch_id = pr.target_branch_id THEN
        RETURN QUERY
        SELECT FALSE, 'Source and target branches must differ'::TEXT;
        RETURN;
    END IF;

    IF pr.current_source_head <> pr.source_head_commit THEN
        RETURN QUERY
        SELECT FALSE, 'Source branch changed; synchronize Pull Request'::TEXT;
        RETURN;
    END IF;

    IF pr.current_target_head <> pr.target_head_commit THEN
        RETURN QUERY
        SELECT FALSE, 'Target branch changed; update Pull Request'::TEXT;
        RETURN;
    END IF;

    SELECT bp.*
    INTO policy
    FROM branch_protection_policies bp
    WHERE bp.repository_id = pr.repository_id
      AND bp.active = TRUE
      AND bp.branch_pattern = pr.target_branch_name;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'No active branch protection policy'::TEXT;
        RETURN;
    END IF;

    SELECT get_approval_count(p_pull_request_id)
    INTO approval_count;

    IF approval_count < policy.required_approvals THEN
        RETURN QUERY
        SELECT FALSE, 'Insufficient eligible approvals'::TEXT;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM reviews
        WHERE pull_request_id = p_pull_request_id
          AND state = 'changes_requested'
          AND dismissed = FALSE
    ) THEN
        RETURN QUERY
        SELECT FALSE, 'Active changes-requested review exists'::TEXT;
    END IF;

    IF policy.require_resolved_conversations THEN
        SELECT get_unresolved_conversation_count(p_pull_request_id)
        INTO unresolved_count;

        IF unresolved_count > 0 THEN
            RETURN QUERY
            SELECT FALSE, 'Unresolved review conversations exist'::TEXT;
        END IF;
    END IF;

    SELECT COUNT(*)
    INTO missing_check_count
    FROM required_status_checks required
    WHERE required.policy_id = policy.policy_id
      AND NOT EXISTS (
          SELECT 1
          FROM status_checks actual
          WHERE actual.pull_request_id = p_pull_request_id
            AND actual.check_name = required.check_name
            AND actual.state = 'passed'
      );

    IF missing_check_count > 0 THEN
        RETURN QUERY
        SELECT FALSE, 'Required status checks are missing or failed'::TEXT;
        RETURN;
    END IF;

    RETURN QUERY
    SELECT TRUE, 'All merge requirements satisfied'::TEXT;
END;
$$;

-- ==========================================================
-- 17. REPORTING VIEWS
-- ==========================================================

CREATE VIEW contract_verification_summary AS
SELECT
    c.contract_id,
    c.contract_name,
    c.contract_version,
    c.state,
    COUNT(v.run_id) AS total_runs,
    COUNT(v.run_id) FILTER (
        WHERE v.state = 'passed'
    ) AS successful_runs,
    COUNT(v.run_id) FILTER (
        WHERE v.state = 'failed'
    ) AS failed_runs,
    MAX(v.created_at) AS latest_verification
FROM api_contracts c
LEFT JOIN verification_runs v
    ON v.contract_id = c.contract_id
GROUP BY
    c.contract_id,
    c.contract_name,
    c.contract_version,
    c.state;

CREATE VIEW pull_request_governance_summary AS
SELECT
    p.pull_request_id,
    p.title,
    p.state,
    p.is_draft,
    get_approval_count(p.pull_request_id) AS approval_count,
    get_unresolved_conversation_count(
        p.pull_request_id
    ) AS unresolved_conversations,
    COUNT(sc.status_check_id) FILTER (
        WHERE sc.state = 'passed'
    ) AS passed_checks,
    COUNT(sc.status_check_id) FILTER (
        WHERE sc.state IN ('failed', 'error')
    ) AS failed_checks
FROM pull_requests p
LEFT JOIN status_checks sc
    ON sc.pull_request_id = p.pull_request_id
GROUP BY
    p.pull_request_id,
    p.title,
    p.state,
    p.is_draft;

-- ==========================================================
-- 18. SAMPLE DATA
-- ==========================================================

INSERT INTO organizations (organization_name)
VALUES ('Enterprise API Engineering');

INSERT INTO platform_users (
    organization_id,
    username,
    email
)
VALUES
    (1, 'atul', 'atul@example.com'),
    (1, 'reviewer_one', 'reviewer1@example.com'),
    (1, 'reviewer_two', 'reviewer2@example.com');

INSERT INTO api_providers (
    organization_id,
    provider_name,
    base_url
)
VALUES (
    1,
    'UserService',
    'https://api.example.com'
);

INSERT INTO api_consumers (
    organization_id,
    consumer_name,
    description
)
VALUES
    (1, 'OrderService', 'Reads user information'),
    (1, 'RegistrationService', 'Creates user records');

INSERT INTO api_contracts (
    provider_id,
    consumer_id,
    contract_name,
    endpoint,
    http_method,
    contract_version,
    expected_status,
    state,
    published_at
)
VALUES
(
    1, 1, 'GetUser',
    '/users/101', 'GET',
    '1.0.0', 200, 'published', NOW()
),
(
    1, 2, 'CreateUser',
    '/users', 'POST',
    '1.0.0', 201, 'published', NOW()
),
(
    1, 1, 'GetUserV2',
    '/users/101', 'GET',
    '2.0.0', 200, 'draft', NULL
);

INSERT INTO contract_fields (
    contract_id,
    direction,
    field_name,
    data_type,
    required,
    nullable,
    allowed_values
)
VALUES
    (1, 'response', 'id', 'integer', TRUE, FALSE, '[]'),
    (1, 'response', 'name', 'string', TRUE, FALSE, '[]'),
    (1, 'response', 'email', 'string', TRUE, FALSE, '[]'),
    (1, 'response', 'status', 'string', TRUE, FALSE,
        '["active","inactive"]'),

    (2, 'request', 'name', 'string', TRUE, FALSE, '[]'),
    (2, 'request', 'email', 'string', TRUE, FALSE, '[]'),
    (2, 'response', 'id', 'integer', TRUE, FALSE, '[]'),
    (2, 'response', 'name', 'string', TRUE, FALSE, '[]'),
    (2, 'response', 'email', 'string', TRUE, FALSE, '[]'),
    (2, 'response', 'status', 'string', TRUE, FALSE, '[]'),

    (3, 'response', 'id', 'integer', TRUE, FALSE, '[]'),
    (3, 'response', 'name', 'string', TRUE, FALSE, '[]');

INSERT INTO contract_interactions (
    contract_id,
    interaction_name,
    request_example,
    expected_response,
    expected_status
)
VALUES
(
    1,
    'Retrieve existing user',
    '{}',
    '{
        "id": 101,
        "name": "Ananya Sharma",
        "email": "ananya@example.com",
        "status": "active"
    }',
    200
),
(
    2,
    'Create valid user',
    '{
        "name": "Meera Singh",
        "email": "meera@example.com"
    }',
    '{
        "id": 103,
        "name": "Meera Singh",
        "email": "meera@example.com",
        "status": "active"
    }',
    201
);

INSERT INTO verification_runs (
    contract_id,
    provider_version,
    state,
    executed_at,
    completed_at,
    total_interactions,
    passed_interactions,
    failed_interactions
)
VALUES
    (1, '1.0.0', 'passed', NOW(), NOW(), 1, 1, 0),
    (2, '1.0.0', 'passed', NOW(), NOW(), 1, 1, 0),
    (1, '1.1.0', 'failed', NOW(), NOW(), 1, 0, 1);

INSERT INTO verification_results (
    run_id,
    interaction_id,
    passed,
    actual_status,
    actual_response,
    failure_details,
    duration_ms
)
VALUES
(
    1, 1, TRUE, 200,
    '{"id":101,"name":"Ananya Sharma","email":"ananya@example.com","status":"active"}',
    NULL,
    12.5
),
(
    2, 2, TRUE, 201,
    '{"id":103,"name":"Meera Singh","email":"meera@example.com","status":"active"}',
    NULL,
    18.2
),
(
    3, 1, FALSE, 200,
    '{"id":"101","name":"Ananya Sharma","email":"ananya@example.com","status":"active"}',
    'Field id has an incompatible data type',
    15.8
);

INSERT INTO compatibility_reports (
    old_contract_id,
    new_contract_id,
    classification,
    breaking_change_count,
    analysis_details
)
VALUES (
    1,
    3,
    'breaking',
    1,
    '[
        {
            "field": "email",
            "change": "removed",
            "classification": "breaking"
        }
    ]'
);

INSERT INTO repositories (
    organization_id,
    repository_name,
    default_branch
)
VALUES (
    1,
    'user-service-api',
    'main'
);

INSERT INTO branches (
    repository_id,
    branch_name,
    head_commit,
    protected
)
VALUES
    (1, 'main', 'abcdef1234567890', TRUE),
    (1, 'feature/contract-tests', 'fedcba9876543210', FALSE);

INSERT INTO commits (
    repository_id,
    commit_hash,
    author_id,
    message
)
VALUES
    (1, 'abcdef1234567890', 1, 'Initial API release'),
    (1, 'fedcba9876543210', 1, 'Add consumer contract tests');

INSERT INTO pull_requests (
    repository_id,
    source_branch_id,
    target_branch_id,
    author_id,
    title,
    state,
    is_draft,
    source_head_commit,
    target_head_commit
)
VALUES
(
    1, 2, 1, 1,
    'Add consumer-driven API contracts',
    'open',
    FALSE,
    'fedcba9876543210',
    'abcdef1234567890'
);

INSERT INTO pull_request_commits (
    pull_request_id,
    commit_id
)
VALUES (1, 2);

INSERT INTO reviews (
    pull_request_id,
    reviewer_id,
    state,
    review_body
)
VALUES
    (1, 2, 'approved', 'Contract definitions reviewed'),
    (1, 3, 'approved', 'Compatibility checks reviewed');

INSERT INTO review_comments (
    review_id,
    file_path,
    line_number,
    comment_body,
    resolved
)
VALUES
(
    1,
    'contracts/user.json',
    15,
    'Response schema is consistent with consumer expectations.',
    TRUE
);

INSERT INTO status_checks (
    pull_request_id,
    check_name,
    state,
    run_id,
    details,
    started_at,
    completed_at
)
VALUES
(
    1,
    'contract-tests',
    'passed',
    1,
    '{"passed": 1, "failed": 0}',
    NOW(),
    NOW()
),
(
    1,
    'security-tests',
    'passed',
    NULL,
    '{"result": "clean"}',
    NOW(),
    NOW()
);

INSERT INTO branch_protection_policies (
    repository_id,
    branch_pattern,
    required_approvals,
    require_resolved_conversations,
    require_linear_history,
    prohibit_direct_push,
    prohibit_force_push,
    prohibit_deletion
)
VALUES (
    1,
    'main',
    2,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    TRUE
);

INSERT INTO required_status_checks (
    policy_id,
    check_name
)
VALUES
    (1, 'contract-tests'),
    (1, 'security-tests');

-- ==========================================================
-- 19. QUERY: RETRIEVE PUBLISHED CONTRACTS
-- ==========================================================

SELECT
    c.contract_name,
    c.contract_version,
    c.endpoint,
    c.http_method,
    p.provider_name,
    consumer.consumer_name
FROM api_contracts c
JOIN api_providers p
    ON p.provider_id = c.provider_id
JOIN api_consumers consumer
    ON consumer.consumer_id = c.consumer_id
WHERE c.state = 'published'
ORDER BY c.contract_name;

-- ==========================================================
-- 20. QUERY: RETRIEVE CONTRACT SCHEMAS
-- ==========================================================

SELECT
    c.contract_name,
    f.direction,
    f.field_name,
    f.data_type,
    f.required,
    f.nullable,
    f.allowed_values
FROM api_contracts c
JOIN contract_fields f
    ON f.contract_id = c.contract_id
WHERE c.contract_id = 1
ORDER BY f.direction, f.field_name;

-- ==========================================================
-- 21. QUERY: VALIDATE REQUIRED RESPONSE FIELDS
-- ==========================================================

SELECT
    f.field_name,
    f.data_type,
    f.required
FROM contract_fields f
WHERE f.contract_id = 1
  AND f.direction = 'response'
  AND f.required = TRUE;

-- ==========================================================
-- 22. QUERY: VERIFICATION AGGREGATION
-- ==========================================================

SELECT
    contract_id,
    COUNT(*) AS total_runs,
    COUNT(*) FILTER (WHERE state = 'passed') AS passed_runs,
    COUNT(*) FILTER (WHERE state = 'failed') AS failed_runs,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE state = 'passed')
        / NULLIF(COUNT(*), 0),
        2
    ) AS success_percentage
FROM verification_runs
GROUP BY contract_id
ORDER BY contract_id;

-- ==========================================================
-- 23. QUERY: COMPATIBILITY REPORT
-- ==========================================================

SELECT
    old_contract.contract_name AS previous_contract,
    old_contract.contract_version AS previous_version,
    new_contract.contract_name AS updated_contract,
    new_contract.contract_version AS updated_version,
    report.classification,
    report.breaking_change_count,
    report.analysis_details
FROM compatibility_reports report
JOIN api_contracts old_contract
    ON old_contract.contract_id = report.old_contract_id
JOIN api_contracts new_contract
    ON new_contract.contract_id = report.new_contract_id;

-- ==========================================================
-- 24. QUERY: PROVIDER CONTRACT HEALTH
-- ==========================================================

SELECT
    provider.provider_name,
    COUNT(DISTINCT contract.contract_id) AS contracts,
    COUNT(run.run_id) AS verification_runs,
    COUNT(run.run_id) FILTER (
        WHERE run.state = 'failed'
    ) AS failures
FROM api_providers provider
LEFT JOIN api_contracts contract
    ON contract.provider_id = provider.provider_id
LEFT JOIN verification_runs run
    ON run.contract_id = contract.contract_id
GROUP BY provider.provider_id, provider.provider_name;

-- ==========================================================
-- 25. QUERY: PULL REQUEST GOVERNANCE
-- ==========================================================

SELECT *
FROM pull_request_governance_summary
ORDER BY pull_request_id;

-- ==========================================================
-- 26. QUERY: MERGE ELIGIBILITY
-- ==========================================================

SELECT *
FROM evaluate_merge_eligibility(1);

-- ==========================================================
-- 27. PROCEDURE: RECORD A VERIFICATION RESULT
-- ==========================================================

CREATE OR REPLACE PROCEDURE record_verification(
    p_contract_id BIGINT,
    p_provider_version VARCHAR,
    p_passed BOOLEAN,
    p_total INTEGER,
    p_passed_count INTEGER,
    p_failed_count INTEGER
)
LANGUAGE plpgsql
AS $$
DECLARE
    new_run_id BIGINT;
BEGIN
    IF p_total < 0
       OR p_passed_count < 0
       OR p_failed_count < 0
       OR p_passed_count + p_failed_count <> p_total THEN
        RAISE EXCEPTION 'Invalid verification counts';
    END IF;

    IF p_passed AND p_failed_count <> 0 THEN
        RAISE EXCEPTION
            'Successful verification cannot contain failed interactions';
    END IF;

    IF NOT p_passed AND p_failed_count = 0 THEN
        RAISE EXCEPTION
            'Failed verification requires at least one failed interaction';
    END IF;

    INSERT INTO verification_runs (
        contract_id,
        provider_version,
        state,
        executed_at,
        completed_at,
        total_interactions,
        passed_interactions,
        failed_interactions
    )
    VALUES (
        p_contract_id,
        p_provider_version,
        CASE WHEN p_passed THEN 'passed'::verification_state
             ELSE 'failed'::verification_state END,
        NOW(),
        NOW(),
        p_total,
        p_passed_count,
        p_failed_count
    )
    RETURNING run_id INTO new_run_id;

    UPDATE api_contracts
    SET state = CASE
        WHEN p_passed THEN 'verified'::contract_state
        ELSE 'failed'::contract_state
    END
    WHERE contract_id = p_contract_id;

    RAISE NOTICE 'Created verification run %', new_run_id;
END;
$$;

-- ==========================================================
-- 28. TRANSACTIONAL VERIFICATION EXAMPLE
-- ==========================================================

SAVEPOINT before_new_verification;

CALL record_verification(
    1,
    '1.2.0',
    TRUE,
    1,
    1,
    0
);

-- The procedure records the run and updates contract state
-- within the same transaction.

ROLLBACK TO SAVEPOINT before_new_verification;

-- ==========================================================
-- 29. FAILURE CASE: INVALID VERIFICATION COUNTS
-- ==========================================================

DO $$
BEGIN
    BEGIN
        INSERT INTO verification_runs (
            contract_id,
            provider_version,
            state,
            total_interactions,
            passed_interactions,
            failed_interactions
        )
        VALUES (
            1,
            'invalid',
            'passed',
            1,
            0,
            1
        );

        RAISE EXCEPTION
            'Integrity test failed: invalid verification was accepted';

    EXCEPTION
        WHEN check_violation OR raise_exception THEN
            RAISE NOTICE
                'Expected verification integrity failure detected';
    END;
END;
$$;

-- ==========================================================
-- 30. PERFORMANCE AND GOVERNANCE QUERY
-- ==========================================================

EXPLAIN
SELECT
    c.contract_id,
    c.contract_name,
    v.state,
    v.created_at
FROM api_contracts c
JOIN verification_runs v
    ON v.contract_id = c.contract_id
WHERE c.provider_id = 1
  AND v.state = 'failed'
ORDER BY v.created_at DESC;

COMMIT;
