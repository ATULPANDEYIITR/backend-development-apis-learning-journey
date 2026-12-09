-- ============================================================
-- CI/CD PIPELINE AND REPOSITORY GOVERNANCE
-- PostgreSQL 15+
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS cicd;

SET search_path TO cicd, public;

-- ------------------------------------------------------------
-- Enumerated workflow states
-- ------------------------------------------------------------

CREATE TYPE pipeline_status AS ENUM (
    'queued', 'running', 'succeeded', 'failed', 'cancelled'
);

CREATE TYPE stage_status AS ENUM (
    'pending', 'running', 'passed', 'failed', 'skipped'
);

CREATE TYPE pr_status AS ENUM (
    'draft', 'open', 'merged', 'closed'
);

CREATE TYPE review_state AS ENUM (
    'approved', 'changes_requested', 'commented'
);

CREATE TYPE deployment_status AS ENUM (
    'pending', 'deploying', 'deployed', 'failed', 'rolled_back'
);

-- ------------------------------------------------------------
-- Repositories and identities
-- ------------------------------------------------------------

CREATE TABLE repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(150) NOT NULL UNIQUE,
    default_branch VARCHAR(100) NOT NULL DEFAULT 'main',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (name ~ '^[A-Za-z0-9_.-]+$')
);

CREATE TABLE repository_members (
    repository_id BIGINT NOT NULL REFERENCES repositories(repository_id)
        ON DELETE CASCADE,
    username VARCHAR(100) NOT NULL,
    role VARCHAR(20) NOT NULL
        CHECK (role IN ('developer', 'reviewer', 'maintainer', 'admin')),
    active BOOLEAN NOT NULL DEFAULT TRUE,
    PRIMARY KEY (repository_id, username)
);

-- ------------------------------------------------------------
-- Branches and commits
-- ------------------------------------------------------------

CREATE TABLE branches (
    branch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL REFERENCES repositories(repository_id)
        ON DELETE CASCADE,
    name VARCHAR(150) NOT NULL,
    is_protected BOOLEAN NOT NULL DEFAULT FALSE,
    is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (repository_id, name),
    UNIQUE (branch_id, repository_id)
);

CREATE TABLE commits (
    commit_id CHAR(40) PRIMARY KEY,
    repository_id BIGINT NOT NULL REFERENCES repositories(repository_id),
    author VARCHAR(100) NOT NULL,
    message TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (commit_id ~ '^[a-f0-9]{40}$'),
    CHECK (LENGTH(TRIM(message)) > 0),
    UNIQUE (commit_id, repository_id)
);

CREATE TABLE branch_commits (
    branch_id BIGINT NOT NULL REFERENCES branches(branch_id)
        ON DELETE CASCADE,
    commit_id CHAR(40) NOT NULL REFERENCES commits(commit_id),
    position INTEGER NOT NULL CHECK (position > 0),
    PRIMARY KEY (branch_id, commit_id),
    UNIQUE (branch_id, position)
);

CREATE INDEX idx_branch_commits_latest
    ON branch_commits(branch_id, position DESC);

-- ------------------------------------------------------------
-- Pull Requests
-- ------------------------------------------------------------

CREATE TABLE pull_requests (
    pull_request_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL REFERENCES repositories(repository_id),
    source_branch_id BIGINT NOT NULL,
    target_branch_id BIGINT NOT NULL,
    author VARCHAR(100) NOT NULL,
    title VARCHAR(250) NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    status pr_status NOT NULL DEFAULT 'open',
    base_snapshot CHAR(40),
    merge_commit_id CHAR(40) REFERENCES commits(commit_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    merged_at TIMESTAMPTZ,

    FOREIGN KEY (source_branch_id, repository_id)
        REFERENCES branches(branch_id, repository_id),

    FOREIGN KEY (target_branch_id, repository_id)
        REFERENCES branches(branch_id, repository_id),

    CHECK (source_branch_id <> target_branch_id),
    CHECK (LENGTH(TRIM(title)) > 0),

    UNIQUE (pull_request_id, repository_id)
);

CREATE INDEX idx_pr_repository_status
    ON pull_requests(repository_id, status, created_at DESC);

CREATE INDEX idx_pr_source_target
    ON pull_requests(source_branch_id, target_branch_id);

-- ------------------------------------------------------------
-- Proposed changesets
-- ------------------------------------------------------------

CREATE TABLE pull_request_commits (
    pull_request_id BIGINT NOT NULL
        REFERENCES pull_requests(pull_request_id) ON DELETE CASCADE,
    commit_id CHAR(40) NOT NULL REFERENCES commits(commit_id),
    position INTEGER NOT NULL CHECK (position > 0),
    PRIMARY KEY (pull_request_id, commit_id),
    UNIQUE (pull_request_id, position)
);

-- ------------------------------------------------------------
-- Reviews and review conversations
-- ------------------------------------------------------------

CREATE TABLE reviews (
    review_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pull_request_id BIGINT NOT NULL
        REFERENCES pull_requests(pull_request_id) ON DELETE CASCADE,
    reviewer VARCHAR(100) NOT NULL,
    commit_id CHAR(40) NOT NULL REFERENCES commits(commit_id),
    decision review_state NOT NULL,
    dismissed BOOLEAN NOT NULL DEFAULT FALSE,
    submitted_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_reviews_current
    ON reviews(pull_request_id, reviewer, submitted_at DESC);

CREATE TABLE review_comments (
    comment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    review_id BIGINT NOT NULL REFERENCES reviews(review_id)
        ON DELETE CASCADE,
    file_path TEXT NOT NULL,
    line_number INTEGER NOT NULL CHECK (line_number > 0),
    message TEXT NOT NULL,
    resolved BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (LENGTH(TRIM(message)) > 0)
);

CREATE INDEX idx_comments_unresolved
    ON review_comments(review_id)
    WHERE resolved = FALSE;

-- ------------------------------------------------------------
-- CI/CD pipeline definitions
-- ------------------------------------------------------------

CREATE TABLE pipeline_definitions (
    pipeline_definition_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL REFERENCES repositories(repository_id)
        ON DELETE CASCADE,
    name VARCHAR(150) NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    configuration JSONB NOT NULL DEFAULT '{}'::JSONB,
    UNIQUE (repository_id, name),
    CHECK (jsonb_typeof(configuration) = 'object')
);

CREATE TABLE pipeline_runs (
    pipeline_run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline_definition_id BIGINT NOT NULL
        REFERENCES pipeline_definitions(pipeline_definition_id),
    repository_id BIGINT NOT NULL REFERENCES repositories(repository_id),
    commit_id CHAR(40) NOT NULL,
    pull_request_id BIGINT REFERENCES pull_requests(pull_request_id),
    status pipeline_status NOT NULL DEFAULT 'queued',
    trigger_type VARCHAR(30) NOT NULL
        CHECK (trigger_type IN (
            'push', 'pull_request', 'schedule', 'manual', 'release'
        )),
    started_at TIMESTAMPTZ,
    finished_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    FOREIGN KEY (commit_id, repository_id)
        REFERENCES commits(commit_id, repository_id),

    CHECK (
        finished_at IS NULL OR
        started_at IS NULL OR
        finished_at >= started_at
    )
);

CREATE INDEX idx_pipeline_repository_created
    ON pipeline_runs(repository_id, created_at DESC);

CREATE INDEX idx_pipeline_status
    ON pipeline_runs(status, created_at DESC);

CREATE TABLE pipeline_stages (
    stage_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline_run_id BIGINT NOT NULL
        REFERENCES pipeline_runs(pipeline_run_id) ON DELETE CASCADE,
    stage_name VARCHAR(100) NOT NULL,
    execution_order INTEGER NOT NULL CHECK (execution_order > 0),
    required BOOLEAN NOT NULL DEFAULT TRUE,
    status stage_status NOT NULL DEFAULT 'pending',
    duration_ms BIGINT CHECK (duration_ms >= 0),
    error_message TEXT,
    UNIQUE (pipeline_run_id, stage_name),
    UNIQUE (pipeline_run_id, execution_order)
);

CREATE INDEX idx_pipeline_stage_status
    ON pipeline_stages(pipeline_run_id, status);

-- ------------------------------------------------------------
-- Status checks attached to proposed commit revisions
-- ------------------------------------------------------------

CREATE TABLE status_checks (
    status_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pull_request_id BIGINT NOT NULL
        REFERENCES pull_requests(pull_request_id) ON DELETE CASCADE,
    commit_id CHAR(40) NOT NULL REFERENCES commits(commit_id),
    check_name VARCHAR(100) NOT NULL,
    status stage_status NOT NULL,
    details TEXT,
    completed_at TIMESTAMPTZ,
    UNIQUE (pull_request_id, commit_id, check_name)
);

CREATE INDEX idx_status_check_evaluation
    ON status_checks(pull_request_id, check_name, status);

-- ------------------------------------------------------------
-- Branch protection and approval requirements
-- ------------------------------------------------------------

CREATE TABLE branch_protection_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id BIGINT NOT NULL UNIQUE REFERENCES branches(branch_id)
        ON DELETE CASCADE,
    required_reviews INTEGER NOT NULL DEFAULT 2
        CHECK (required_reviews >= 0),
    require_conversations_resolved BOOLEAN NOT NULL DEFAULT TRUE,
    require_linear_history BOOLEAN NOT NULL DEFAULT TRUE,
    prohibit_direct_push BOOLEAN NOT NULL DEFAULT TRUE,
    prohibit_force_push BOOLEAN NOT NULL DEFAULT TRUE,
    prohibit_deletion BOOLEAN NOT NULL DEFAULT TRUE,
    allow_admin_bypass BOOLEAN NOT NULL DEFAULT FALSE,
    enabled BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE required_status_checks (
    policy_id BIGINT NOT NULL
        REFERENCES branch_protection_policies(policy_id) ON DELETE CASCADE,
    check_name VARCHAR(100) NOT NULL,
    PRIMARY KEY (policy_id, check_name)
);

CREATE TABLE approval_requirements (
    requirement_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    policy_id BIGINT NOT NULL
        REFERENCES branch_protection_policies(policy_id) ON DELETE CASCADE,
    reviewer_role VARCHAR(20) NOT NULL
        CHECK (reviewer_role IN ('reviewer', 'maintainer', 'admin')),
    required_count INTEGER NOT NULL CHECK (required_count >= 0),
    UNIQUE (policy_id, reviewer_role)
);

-- ------------------------------------------------------------
-- Deployment environments and release history
-- ------------------------------------------------------------

CREATE TABLE deployment_environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL REFERENCES repositories(repository_id),
    name VARCHAR(100) NOT NULL,
    requires_approval BOOLEAN NOT NULL DEFAULT FALSE,
    UNIQUE (repository_id, name)
);

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline_run_id BIGINT NOT NULL REFERENCES pipeline_runs(pipeline_run_id),
    environment_id BIGINT NOT NULL
        REFERENCES deployment_environments(environment_id),
    artifact_digest CHAR(64) NOT NULL,
    version VARCHAR(100) NOT NULL,
    status deployment_status NOT NULL DEFAULT 'pending',
    deployed_by VARCHAR(100) NOT NULL,
    previous_deployment_id BIGINT REFERENCES deployments(deployment_id),
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    finished_at TIMESTAMPTZ,
    CHECK (artifact_digest ~ '^[a-f0-9]{64}$')
);

CREATE INDEX idx_deployment_environment
    ON deployments(environment_id, started_at DESC);

-- ------------------------------------------------------------
-- Integrity trigger: prevent direct insertion of merged PRs
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_pull_request_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status = 'merged' AND OLD.status <> 'merged' THEN
        IF NEW.merge_commit_id IS NULL OR NEW.merged_at IS NULL THEN
            RAISE EXCEPTION
                'Merged Pull Request requires merge commit and timestamp';
        END IF;

        IF OLD.status <> 'open' THEN
            RAISE EXCEPTION
                'Only an open Pull Request can be merged';
        END IF;
    END IF;

    IF OLD.status = 'merged' AND NEW.status <> 'merged' THEN
        RAISE EXCEPTION 'Merged Pull Request state is immutable';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_pr_transition
BEFORE UPDATE ON pull_requests
FOR EACH ROW
EXECUTE FUNCTION validate_pull_request_transition();

-- ------------------------------------------------------------
-- Review submission validation
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_review_submission()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_author VARCHAR(100);
    v_status pr_status;
    v_reviewer_role VARCHAR(20);
BEGIN
    SELECT author, status
    INTO v_author, v_status
    FROM pull_requests
    WHERE pull_request_id = NEW.pull_request_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pull Request does not exist';
    END IF;

    IF NEW.reviewer = v_author THEN
        RAISE EXCEPTION 'Self-approval is prohibited';
    END IF;

    IF v_status <> 'open' THEN
        RAISE EXCEPTION 'Reviews require an open Pull Request';
    END IF;

    SELECT role INTO v_reviewer_role
    FROM repository_members rm
    JOIN pull_requests pr
      ON pr.repository_id = rm.repository_id
    WHERE pr.pull_request_id = NEW.pull_request_id
      AND rm.username = NEW.reviewer
      AND rm.active = TRUE;

    IF NOT FOUND OR v_reviewer_role NOT IN (
        'reviewer', 'maintainer', 'admin'
    ) THEN
        RAISE EXCEPTION 'Reviewer is not eligible';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_review_validation
BEFORE INSERT ON reviews
FOR EACH ROW
EXECUTE FUNCTION validate_review_submission();

-- ------------------------------------------------------------
-- Pipeline stage transition validation
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_stage_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status IN ('passed', 'failed', 'skipped')
       AND NEW.status <> OLD.status THEN
        RAISE EXCEPTION 'Completed pipeline stage is immutable';
    END IF;

    IF NEW.status = 'passed' AND NEW.error_message IS NOT NULL THEN
        RAISE EXCEPTION 'Passed stage cannot contain an error';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_stage_transition
BEFORE UPDATE ON pipeline_stages
FOR EACH ROW
EXECUTE FUNCTION validate_stage_transition();

-- ------------------------------------------------------------
-- Merge eligibility evaluation
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION evaluate_merge_eligibility(
    p_pull_request_id BIGINT
)
RETURNS TABLE (
    eligible BOOLEAN,
    reason TEXT,
    approval_count BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_pr pull_requests%ROWTYPE;
    v_target_head CHAR(40);
    v_source_head CHAR(40);
    v_policy branch_protection_policies%ROWTYPE;
    v_approvals BIGINT;
    v_reason TEXT;
BEGIN
    SELECT * INTO v_pr
    FROM pull_requests
    WHERE pull_request_id = p_pull_request_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pull Request % does not exist',
            p_pull_request_id;
    END IF;

    SELECT bc.commit_id INTO v_source_head
    FROM branch_commits bc
    WHERE bc.branch_id = v_pr.source_branch_id
    ORDER BY bc.position DESC
    LIMIT 1;

    SELECT bc.commit_id INTO v_target_head
    FROM branch_commits bc
    WHERE bc.branch_id = v_pr.target_branch_id
    ORDER BY bc.position DESC
    LIMIT 1;

    SELECT * INTO v_policy
    FROM branch_protection_policies
    WHERE branch_id = v_pr.target_branch_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        eligible := FALSE;
        reason := 'No active branch protection policy';
        approval_count := 0;
        RETURN NEXT;
        RETURN;
    END IF;

    SELECT COUNT(DISTINCT r.reviewer)
    INTO v_approvals
    FROM reviews r
    JOIN repository_members rm
      ON rm.repository_id = v_pr.repository_id
     AND rm.username = r.reviewer
     AND rm.active = TRUE
     AND rm.role IN ('reviewer', 'maintainer', 'admin')
    WHERE r.pull_request_id = p_pull_request_id
      AND r.decision = 'approved'
      AND r.dismissed = FALSE
      AND r.commit_id = v_source_head
      AND NOT EXISTS (
          SELECT 1
          FROM reviews newer
          WHERE newer.pull_request_id = r.pull_request_id
            AND newer.reviewer = r.reviewer
            AND newer.submitted_at > r.submitted_at
      );

    approval_count := v_approvals;

    IF v_pr.status <> 'open' THEN
        v_reason := 'Pull Request is not open';
    ELSIF v_source_head IS NULL THEN
        v_reason := 'Source branch has no commits';
    ELSIF v_target_head IS DISTINCT FROM v_pr.base_snapshot THEN
        v_reason := 'Target branch advanced; synchronize base';
    ELSIF v_approvals < v_policy.required_reviews THEN
        v_reason := 'Insufficient current approvals';
    ELSIF EXISTS (
        SELECT 1
        FROM reviews r
        WHERE r.pull_request_id = p_pull_request_id
          AND r.decision = 'changes_requested'
          AND r.dismissed = FALSE
          AND NOT EXISTS (
              SELECT 1
              FROM reviews newer
              WHERE newer.pull_request_id = r.pull_request_id
                AND newer.reviewer = r.reviewer
                AND newer.submitted_at > r.submitted_at
          )
    ) THEN
        v_reason := 'Active changes requested';
    ELSIF EXISTS (
        SELECT 1
        FROM required_status_checks required
        WHERE required.policy_id = v_policy.policy_id
          AND NOT EXISTS (
              SELECT 1
              FROM status_checks sc
              WHERE sc.pull_request_id = p_pull_request_id
                AND sc.commit_id = v_source_head
                AND sc.check_name = required.check_name
                AND sc.status = 'passed'
          )
    ) THEN
        v_reason := 'Required status checks incomplete';
    ELSIF v_policy.require_conversations_resolved AND EXISTS (
        SELECT 1
        FROM review_comments rc
        JOIN reviews r ON r.review_id = rc.review_id
        WHERE r.pull_request_id = p_pull_request_id
          AND rc.resolved = FALSE
    ) THEN
        v_reason := 'Unresolved review conversations';
    ELSE
        v_reason := NULL;
    END IF;

    eligible := v_reason IS NULL;
    reason := COALESCE(v_reason, 'All merge conditions satisfied');

    RETURN NEXT;
END;
$$;

-- ------------------------------------------------------------
-- Atomic merge operation
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE merge_pull_request(
    p_pull_request_id BIGINT,
    p_merge_commit_id CHAR(40),
    p_actor VARCHAR(100)
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_pr pull_requests%ROWTYPE;
    v_target_branch BIGINT;
    v_position INTEGER;
    v_eligibility RECORD;
BEGIN
    SELECT * INTO v_pr
    FROM pull_requests
    WHERE pull_request_id = p_pull_request_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pull Request not found';
    END IF;

    IF v_pr.status <> 'open' THEN
        RAISE EXCEPTION 'Pull Request is not open';
    END IF;

    SELECT * INTO v_eligibility
    FROM evaluate_merge_eligibility(p_pull_request_id);

    IF NOT v_eligibility.eligible THEN
        RAISE EXCEPTION 'Merge denied: %', v_eligibility.reason;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM commits
        WHERE commit_id = p_merge_commit_id
          AND repository_id = v_pr.repository_id
    ) THEN
        RAISE EXCEPTION 'Merge commit must exist in repository';
    END IF;

    SELECT branch_id INTO v_target_branch
    FROM branches
    WHERE branch_id = v_pr.target_branch_id
    FOR UPDATE;

    SELECT COALESCE(MAX(position), 0) + 1
    INTO v_position
    FROM branch_commits
    WHERE branch_id = v_target_branch;

    INSERT INTO branch_commits (
        branch_id,
        commit_id,
        position
    )
    VALUES (
        v_target_branch,
        p_merge_commit_id,
        v_position
    );

    UPDATE pull_requests
    SET status = 'merged',
        merge_commit_id = p_merge_commit_id,
        merged_at = NOW()
    WHERE pull_request_id = p_pull_request_id;

    RAISE NOTICE 'PR % merged by %',
        p_pull_request_id, p_actor;
END;
$$;

-- ------------------------------------------------------------
-- Reporting views
-- ------------------------------------------------------------

CREATE VIEW pipeline_run_summary AS
SELECT
    r.pipeline_run_id,
    r.repository_id,
    r.commit_id,
    r.status,
    r.trigger_type,
    r.created_at,
    COUNT(s.stage_id) AS total_stages,
    COUNT(s.stage_id) FILTER (
        WHERE s.status = 'passed'
    ) AS passed_stages,
    COUNT(s.stage_id) FILTER (
        WHERE s.status = 'failed'
    ) AS failed_stages,
    COALESCE(SUM(s.duration_ms), 0) AS total_duration_ms
FROM pipeline_runs r
LEFT JOIN pipeline_stages s
    ON s.pipeline_run_id = r.pipeline_run_id
GROUP BY
    r.pipeline_run_id,
    r.repository_id,
    r.commit_id,
    r.status,
    r.trigger_type,
    r.created_at;

CREATE VIEW deployment_history AS
SELECT
    d.deployment_id,
    r.name AS repository,
    e.name AS environment,
    d.version,
    d.status,
    d.started_at,
    d.finished_at,
    d.deployed_by
FROM deployments d
JOIN pipeline_runs pr
    ON pr.pipeline_run_id = d.pipeline_run_id
JOIN repositories r
    ON r.repository_id = pr.repository_id
JOIN deployment_environments e
    ON e.environment_id = d.environment_id;

-- ============================================================
-- SAMPLE DATA
-- ============================================================

INSERT INTO repositories (name)
VALUES ('enterprise-payment-platform');

INSERT INTO repository_members (
    repository_id, username, role
)
VALUES
    (1, 'developer', 'developer'),
    (1, 'alice', 'reviewer'),
    (1, 'bob', 'maintainer'),
    (1, 'carol', 'reviewer'),
    (1, 'admin', 'admin');

INSERT INTO branches (
    repository_id, name, is_protected
)
VALUES
    (1, 'main', TRUE),
    (1, 'feature/payment-validation', FALSE),
    (1, 'feature/security-hardening', FALSE);

INSERT INTO commits (
    commit_id, repository_id, author, message
)
VALUES
(
    'a111111111111111111111111111111111111111',
    1, 'developer', 'Implement payment validation'
),
(
    'b222222222222222222222222222222222222222',
    1, 'developer', 'Add payment integration tests'
),
(
    'c333333333333333333333333333333333333333',
    1, 'developer', 'Add security controls'
),
(
    'd444444444444444444444444444444444444444',
    1, 'developer', 'Add security scanning'
),
(
    'e555555555555555555555555555555555555555',
    1, 'developer', 'Build payment artifact'
),
(
    'f666666666666666666666666666666666666666',
    1, 'merge-service', 'Merge payment validation'
);

INSERT INTO branch_commits (
    branch_id, commit_id, position
)
VALUES
    (2, 'a111111111111111111111111111111111111111', 1),
    (2, 'b222222222222222222222222222222222222222', 2),
    (2, 'c333333333333333333333333333333333333333', 3),
    (2, 'd444444444444444444444444444444444444444', 4),
    (2, 'e555555555555555555555555555555555555555', 5);

INSERT INTO pull_requests (
    repository_id,
    source_branch_id,
    target_branch_id,
    author,
    title,
    description,
    status
)
VALUES (
    1, 2, 1, 'developer',
    'Payment validation',
    'Adds validation and automated integration coverage.',
    'open'
);

INSERT INTO pull_request_commits (
    pull_request_id, commit_id, position
)
VALUES
    (1, 'a111111111111111111111111111111111111111', 1),
    (1, 'b222222222222222222222222222222222222222', 2),
    (1, 'c333333333333333333333333333333333333333', 3),
    (1, 'd444444444444444444444444444444444444444', 4),
    (1, 'e555555555555555555555555555555555555555', 5);

UPDATE pull_requests
SET base_snapshot = NULL
WHERE pull_request_id = 1;

INSERT INTO reviews (
    pull_request_id, reviewer, commit_id, decision
)
VALUES
(
    1, 'alice',
    'e555555555555555555555555555555555555555',
    'approved'
),
(
    1, 'bob',
    'e555555555555555555555555555555555555555',
    'approved'
);

INSERT INTO pipeline_definitions (
    repository_id, name, configuration
)
VALUES (
    1,
    'main-ci',
    '{"timeout_seconds": 1800, "parallelism": 4}'::JSONB
);

INSERT INTO pipeline_runs (
    pipeline_definition_id,
    repository_id,
    commit_id,
    pull_request_id,
    status,
    trigger_type,
    started_at
)
VALUES (
    1,
    1,
    'e555555555555555555555555555555555555555',
    1,
    'succeeded',
    'pull_request',
    NOW() - INTERVAL '5 minutes'
);

INSERT INTO pipeline_stages (
    pipeline_run_id,
    stage_name,
    execution_order,
    status,
    duration_ms
)
VALUES
    (1, 'unit', 1, 'passed', 1200),
    (1, 'integration', 2, 'passed', 3500),
    (1, 'security', 3, 'passed', 900),
    (1, 'build', 4, 'passed', 2400);

INSERT INTO status_checks (
    pull_request_id,
    commit_id,
    check_name,
    status,
    details,
    completed_at
)
VALUES
(
    1,
    'e555555555555555555555555555555555555555',
    'unit', 'passed', 'Unit tests passed', NOW()
),
(
    1,
    'e555555555555555555555555555555555555555',
    'integration', 'passed', 'Integration tests passed', NOW()
),
(
    1,
    'e555555555555555555555555555555555555555',
    'security', 'passed', 'Security scan passed', NOW()
),
(
    1,
    'e555555555555555555555555555555555555555',
    'build', 'passed', 'Artifact built', NOW()
);

INSERT INTO branch_protection_policies (
    branch_id,
    required_reviews,
    require_conversations_resolved,
    require_linear_history,
    prohibit_direct_push,
    prohibit_force_push,
    prohibit_deletion
)
VALUES (
    1, 2, TRUE, TRUE, TRUE, TRUE, TRUE
);

INSERT INTO required_status_checks (
    policy_id, check_name
)
VALUES
    (1, 'unit'),
    (1, 'integration'),
    (1, 'security'),
    (1, 'build');

INSERT INTO approval_requirements (
    policy_id, reviewer_role, required_count
)
VALUES
    (1, 'reviewer', 1),
    (1, 'maintainer', 1);

INSERT INTO deployment_environments (
    repository_id, name, requires_approval
)
VALUES
    (1, 'staging', FALSE),
    (1, 'production', TRUE);

INSERT INTO deployments (
    pipeline_run_id,
    environment_id,
    artifact_digest,
    version,
    status,
    deployed_by,
    started_at,
    finished_at
)
VALUES (
    1,
    1,
    REPEAT('a', 64),
    '1.0.0',
    'deployed',
    'deployment-service',
    NOW() - INTERVAL '2 minutes',
    NOW()
);

-- ------------------------------------------------------------
-- Retrieval: inspect the Pull Request and proposed commits
-- ------------------------------------------------------------

SELECT
    pr.pull_request_id,
    pr.title,
    pr.status,
    pr.author,
    b1.name AS source_branch,
    b2.name AS target_branch,
    pc.position,
    c.commit_id,
    c.message
FROM pull_requests pr
JOIN branches b1 ON b1.branch_id = pr.source_branch_id
JOIN branches b2 ON b2.branch_id = pr.target_branch_id
JOIN pull_request_commits pc
    ON pc.pull_request_id = pr.pull_request_id
JOIN commits c ON c.commit_id = pc.commit_id
WHERE pr.pull_request_id = 1
ORDER BY pc.position;

-- ------------------------------------------------------------
-- Evaluation: determine current merge eligibility
-- ------------------------------------------------------------

SELECT *
FROM evaluate_merge_eligibility(1);

-- ------------------------------------------------------------
-- Aggregation: pipeline execution performance
-- ------------------------------------------------------------

SELECT
    r.name,
    COUNT(*) AS total_runs,
    COUNT(*) FILTER (
        WHERE p.status = 'succeeded'
    ) AS successful_runs,
    COUNT(*) FILTER (
        WHERE p.status = 'failed'
    ) AS failed_runs,
    ROUND(
        100.0 * COUNT(*) FILTER (
            WHERE p.status = 'succeeded'
        ) / NULLIF(COUNT(*), 0),
        2
    ) AS success_percentage
FROM pipeline_runs p
JOIN repositories r
    ON r.repository_id = p.repository_id
GROUP BY r.name;

-- ------------------------------------------------------------
-- Reporting: deployment activity
-- ------------------------------------------------------------

SELECT *
FROM deployment_history
ORDER BY started_at DESC;

-- ------------------------------------------------------------
-- Reporting: stage failures
-- ------------------------------------------------------------

SELECT
    pipeline_run_id,
    stage_name,
    status,
    error_message
FROM pipeline_stages
WHERE status = 'failed'
ORDER BY pipeline_run_id, execution_order;

-- ------------------------------------------------------------
-- Validation: stale approvals
-- ------------------------------------------------------------

WITH latest_commit AS (
    SELECT
        pr.pull_request_id,
        bc.commit_id AS current_head
    FROM pull_requests pr
    JOIN branch_commits bc
      ON bc.branch_id = pr.source_branch_id
    WHERE pr.pull_request_id = 1
    ORDER BY bc.position DESC
    LIMIT 1
),
latest_reviews AS (
    SELECT DISTINCT ON (reviewer)
        reviewer,
        commit_id,
        decision,
        dismissed
    FROM reviews
    WHERE pull_request_id = 1
    ORDER BY reviewer, submitted_at DESC
)
SELECT
    lr.reviewer,
    lr.decision,
    CASE
        WHEN lr.dismissed THEN 'dismissed'
        WHEN lr.commit_id <> lc.current_head THEN 'stale'
        ELSE 'current'
    END AS approval_status
FROM latest_reviews lr
CROSS JOIN latest_commit lc;

-- ------------------------------------------------------------
-- Workflow processing: atomically merge an eligible PR
-- The application supplies a valid merge commit ID.
-- ------------------------------------------------------------

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM evaluate_merge_eligibility(1)
        WHERE eligible = TRUE
    ) THEN
        CALL merge_pull_request(
            1,
            'f666666666666666666666666666666666666666',
            'admin'
        );
    ELSE
        RAISE NOTICE 'Merge blocked by repository governance';
    END IF;
END;
$$;

-- ------------------------------------------------------------
-- Failure-case inspection: invalid merge eligibility
-- ------------------------------------------------------------

SELECT
    pr.pull_request_id,
    pr.status,
    e.eligible,
    e.reason,
    e.approval_count
FROM pull_requests pr
CROSS JOIN LATERAL
    evaluate_merge_eligibility(pr.pull_request_id) e;

-- ------------------------------------------------------------
-- Pipeline run history with stage-level results
-- ------------------------------------------------------------

SELECT
    r.pipeline_run_id,
    r.status AS pipeline_status,
    s.stage_name,
    s.status AS stage_status,
    s.duration_ms
FROM pipeline_runs r
JOIN pipeline_stages s
    ON s.pipeline_run_id = r.pipeline_run_id
ORDER BY r.pipeline_run_id, s.execution_order;

COMMIT;
