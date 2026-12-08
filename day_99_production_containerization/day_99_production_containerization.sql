-- ============================================================
-- PRODUCTION CONTAINERIZATION DATABASE
-- PostgreSQL 15+
--
-- Multi-stage builds
-- Image optimization
-- Non-root execution
-- Health monitoring
-- Deployment lifecycle
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS container_platform;

SET search_path TO container_platform, public;


-- ============================================================
-- ENUM TYPES
-- ============================================================

CREATE TYPE stage_type AS ENUM (
    'BUILD',
    'TEST',
    'RUNTIME'
);

CREATE TYPE build_status AS ENUM (
    'PENDING',
    'RUNNING',
    'SUCCEEDED',
    'FAILED'
);

CREATE TYPE deployment_status AS ENUM (
    'CREATED',
    'VALIDATED',
    'BUILT',
    'DEPLOYING',
    'RUNNING',
    'FAILED',
    'STOPPED'
);

CREATE TYPE health_status AS ENUM (
    'STARTING',
    'HEALTHY',
    'UNHEALTHY'
);


-- ============================================================
-- APPLICATIONS
-- ============================================================

CREATE TABLE applications (
    application_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    application_name VARCHAR(100) NOT NULL UNIQUE,

    owner_team VARCHAR(100) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT application_name_not_empty
        CHECK (LENGTH(TRIM(application_name)) > 0)
);


-- ============================================================
-- CONTAINER REGISTRIES
-- ============================================================

CREATE TABLE registries (
    registry_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    registry_name VARCHAR(100) NOT NULL UNIQUE,

    registry_url TEXT NOT NULL UNIQUE,

    trusted BOOLEAN NOT NULL DEFAULT FALSE,

    enabled BOOLEAN NOT NULL DEFAULT TRUE
);


-- ============================================================
-- CONTAINER IMAGES
-- ============================================================

CREATE TABLE container_images (
    image_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    registry_id BIGINT NOT NULL
        REFERENCES registries(registry_id),

    image_name VARCHAR(150) NOT NULL,

    image_tag VARCHAR(100) NOT NULL,

    image_digest CHAR(64),

    image_size_mb NUMERIC(12, 2) NOT NULL,

    runtime_user VARCHAR(100) NOT NULL,

    exposed_port INTEGER NOT NULL,

    health_path TEXT NOT NULL,

    health_timeout_ms INTEGER NOT NULL DEFAULT 1000,

    non_root_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (registry_id, image_name, image_tag),

    CONSTRAINT positive_image_size
        CHECK (image_size_mb > 0),

    CONSTRAINT valid_port
        CHECK (exposed_port BETWEEN 1 AND 65535),

    CONSTRAINT valid_timeout
        CHECK (health_timeout_ms > 0),

    CONSTRAINT valid_runtime_user
        CHECK (
            LENGTH(TRIM(runtime_user)) > 0
            AND runtime_user NOT IN ('root', '0')
        ),

    CONSTRAINT valid_health_path
        CHECK (health_path LIKE '/%')
);


-- ============================================================
-- BUILD STAGES
-- ============================================================

CREATE TABLE build_stages (
    stage_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id)
        ON DELETE CASCADE,

    stage_name VARCHAR(100) NOT NULL,

    stage_type stage_type NOT NULL,

    base_image VARCHAR(200) NOT NULL,

    stage_order INTEGER NOT NULL,

    UNIQUE (image_id, stage_name),

    UNIQUE (image_id, stage_order),

    CHECK (stage_order >= 1)
);


-- ============================================================
-- STAGE PACKAGES
-- ============================================================

CREATE TABLE stage_packages (
    package_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    stage_id BIGINT NOT NULL
        REFERENCES build_stages(stage_id)
        ON DELETE CASCADE,

    package_name VARCHAR(150) NOT NULL,

    package_size_mb NUMERIC(12, 2) NOT NULL DEFAULT 0,

    is_build_dependency BOOLEAN NOT NULL DEFAULT FALSE,

    UNIQUE (stage_id, package_name),

    CHECK (package_size_mb >= 0)
);


-- ============================================================
-- BUILD ARTIFACTS
-- ============================================================

CREATE TABLE build_artifacts (
    artifact_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id)
        ON DELETE CASCADE,

    artifact_name VARCHAR(200) NOT NULL,

    source_stage_id BIGINT
        REFERENCES build_stages(stage_id),

    destination_path TEXT NOT NULL,

    artifact_size_mb NUMERIC(12, 2) NOT NULL,

    checksum CHAR(64),

    CHECK (artifact_size_mb > 0),

    UNIQUE (image_id, artifact_name)
);


-- ============================================================
-- BUILD EXECUTIONS
-- ============================================================

CREATE TABLE builds (
    build_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id),

    status build_status NOT NULL DEFAULT 'PENDING',

    started_at TIMESTAMPTZ,

    completed_at TIMESTAMPTZ,

    build_duration_seconds NUMERIC(12, 2),

    error_message TEXT,

    CHECK (
        completed_at IS NULL
        OR started_at IS NULL
        OR completed_at >= started_at
    ),

    CHECK (
        build_duration_seconds IS NULL
        OR build_duration_seconds >= 0
    )
);


-- ============================================================
-- IMAGE OPTIMIZATION REPORTS
-- ============================================================

CREATE TABLE optimization_reports (
    report_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id),

    original_size_mb NUMERIC(12, 2) NOT NULL,

    optimized_size_mb NUMERIC(12, 2) NOT NULL,

    removed_packages TEXT[] NOT NULL DEFAULT '{}',

    optimization_method VARCHAR(150) NOT NULL,

    generated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (original_size_mb > 0),

    CHECK (optimized_size_mb > 0),

    CHECK (optimized_size_mb <= original_size_mb)
);


-- ============================================================
-- PRODUCTION POLICIES
-- ============================================================

CREATE TABLE container_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    policy_name VARCHAR(150) NOT NULL UNIQUE,

    maximum_image_size_mb NUMERIC(12, 2) NOT NULL,

    require_multi_stage BOOLEAN NOT NULL DEFAULT TRUE,

    require_non_root BOOLEAN NOT NULL DEFAULT TRUE,

    require_health_check BOOLEAN NOT NULL DEFAULT TRUE,

    require_trusted_registry BOOLEAN NOT NULL DEFAULT TRUE,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (maximum_image_size_mb > 0)
);


-- ============================================================
-- DEPLOYMENTS
-- ============================================================

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id),

    policy_id BIGINT NOT NULL
        REFERENCES container_policies(policy_id),

    environment VARCHAR(50) NOT NULL,

    status deployment_status NOT NULL DEFAULT 'CREATED',

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    completed_at TIMESTAMPTZ,

    failure_reason TEXT,

    CHECK (
        completed_at IS NULL
        OR completed_at >= started_at
    )
);


-- ============================================================
-- HEALTH CHECK EVENTS
-- ============================================================

CREATE TABLE health_events (
    health_event_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,

    status health_status NOT NULL,

    response_time_ms NUMERIC(12, 2) NOT NULL,

    checked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    message TEXT,

    CHECK (response_time_ms >= 0)
);


-- ============================================================
-- HEALTH CHECK CONFIGURATION
-- ============================================================

CREATE TABLE health_check_config (
    config_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    image_id BIGINT NOT NULL UNIQUE
        REFERENCES container_images(image_id),

    interval_seconds INTEGER NOT NULL DEFAULT 30,

    timeout_seconds INTEGER NOT NULL DEFAULT 5,

    start_period_seconds INTEGER NOT NULL DEFAULT 10,

    retries INTEGER NOT NULL DEFAULT 3,

    CHECK (interval_seconds > 0),

    CHECK (timeout_seconds > 0),

    CHECK (start_period_seconds >= 0),

    CHECK (retries > 0)
);


-- ============================================================
-- INDEXES
-- ============================================================

CREATE INDEX idx_images_application
    ON container_images(application_id);

CREATE INDEX idx_builds_status
    ON builds(status, started_at DESC);

CREATE INDEX idx_build_stages_image
    ON build_stages(image_id, stage_order);

CREATE INDEX idx_deployments_status
    ON deployments(status, started_at DESC);

CREATE INDEX idx_health_deployment_time
    ON health_events(deployment_id, checked_at DESC);

CREATE INDEX idx_health_unhealthy
    ON health_events(checked_at DESC)
    WHERE status = 'UNHEALTHY';

CREATE INDEX idx_optimization_image
    ON optimization_reports(image_id, generated_at DESC);


-- ============================================================
-- FUNCTION: VALIDATE MULTI-STAGE IMAGE
-- ============================================================

CREATE OR REPLACE FUNCTION validate_container_image(
    p_image_id BIGINT,
    p_policy_id BIGINT
)
RETURNS TABLE (
    accepted BOOLEAN,
    validation_message TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_image container_images%ROWTYPE;
    v_policy container_policies%ROWTYPE;
    v_stage_count INTEGER;
    v_build_count INTEGER;
    v_runtime_count INTEGER;
    v_forbidden_count INTEGER;
    v_registry_trusted BOOLEAN;
    v_errors TEXT[] := ARRAY[]::TEXT[];
BEGIN
    SELECT *
    INTO v_image
    FROM container_images
    WHERE image_id = p_image_id;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Container image does not exist.';
        RETURN;
    END IF;

    SELECT *
    INTO v_policy
    FROM container_policies
    WHERE policy_id = p_policy_id
      AND active = TRUE;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Active production policy not found.';
        RETURN;
    END IF;

    SELECT trusted
    INTO v_registry_trusted
    FROM registries
    WHERE registry_id = v_image.registry_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        v_errors := array_append(
            v_errors,
            'Registry is disabled or missing.'
        );
    END IF;

    SELECT
        COUNT(*),
        COUNT(*) FILTER (WHERE stage_type = 'BUILD'),
        COUNT(*) FILTER (WHERE stage_type = 'RUNTIME')
    INTO
        v_stage_count,
        v_build_count,
        v_runtime_count
    FROM build_stages
    WHERE image_id = p_image_id;

    IF v_policy.require_multi_stage
       AND (
           v_stage_count < 2
           OR v_build_count = 0
           OR v_runtime_count = 0
       )
    THEN
        v_errors := array_append(
            v_errors,
            'Valid multi-stage build is required.'
        );
    END IF;

    IF v_policy.require_non_root
       AND (
           NOT v_image.non_root_enabled
           OR v_image.runtime_user IN ('root', '0')
       )
    THEN
        v_errors := array_append(
            v_errors,
            'Non-root execution is mandatory.'
        );
    END IF;

    IF v_image.image_size_mb >
       v_policy.maximum_image_size_mb
    THEN
        v_errors := array_append(
            v_errors,
            'Image exceeds maximum allowed size.'
        );
    END IF;

    IF v_policy.require_health_check
       AND v_image.health_path NOT LIKE '/%'
    THEN
        v_errors := array_append(
            v_errors,
            'Valid health endpoint is required.'
        );
    END IF;

    IF v_policy.require_trusted_registry
       AND NOT COALESCE(v_registry_trusted, FALSE)
    THEN
        v_errors := array_append(
            v_errors,
            'Trusted registry is mandatory.'
        );
    END IF;

    SELECT COUNT(*)
    INTO v_forbidden_count
    FROM build_stages s
    JOIN stage_packages p
      ON p.stage_id = s.stage_id
    WHERE s.image_id = p_image_id
      AND s.stage_type = 'RUNTIME'
      AND p.package_name IN (
          'gcc',
          'g++',
          'make',
          'git'
      );

    IF v_forbidden_count > 0 THEN
        v_errors := array_append(
            v_errors,
            'Build tools detected in runtime stage.'
        );
    END IF;

    RETURN QUERY
    SELECT
        CARDINALITY(v_errors) = 0,
        CASE
            WHEN CARDINALITY(v_errors) = 0
                THEN 'Image accepted.'
            ELSE ARRAY_TO_STRING(v_errors, '; ')
        END;
END;
$$;


-- ============================================================
-- FUNCTION: CALCULATE IMAGE OPTIMIZATION
-- ============================================================

CREATE OR REPLACE FUNCTION calculate_image_optimization(
    p_image_id BIGINT
)
RETURNS TABLE (
    current_size_mb NUMERIC,
    runtime_dependency_size_mb NUMERIC,
    removable_build_size_mb NUMERIC
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        i.image_size_mb,

        COALESCE(
            SUM(p.package_size_mb)
            FILTER (WHERE s.stage_type = 'RUNTIME'),
            0
        ),

        COALESCE(
            SUM(p.package_size_mb)
            FILTER (
                WHERE s.stage_type = 'RUNTIME'
                  AND p.is_build_dependency = TRUE
            ),
            0
        )

    FROM container_images i

    LEFT JOIN build_stages s
        ON s.image_id = i.image_id

    LEFT JOIN stage_packages p
        ON p.stage_id = s.stage_id

    WHERE i.image_id = p_image_id

    GROUP BY
        i.image_id,
        i.image_size_mb;
$$;


-- ============================================================
-- FUNCTION: DEPLOYMENT ELIGIBILITY
-- ============================================================

CREATE OR REPLACE FUNCTION deployment_eligibility(
    p_deployment_id BIGINT
)
RETURNS TABLE (
    eligible BOOLEAN,
    reason TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_deployment deployments%ROWTYPE;
    v_validation RECORD;
BEGIN
    SELECT *
    INTO v_deployment
    FROM deployments
    WHERE deployment_id = p_deployment_id;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Deployment does not exist.';
        RETURN;
    END IF;

    IF v_deployment.status NOT IN (
        'CREATED',
        'VALIDATED'
    ) THEN
        RETURN QUERY
        SELECT FALSE, 'Deployment is not eligible for validation.';
        RETURN;
    END IF;

    SELECT *
    INTO v_validation
    FROM validate_container_image(
        v_deployment.image_id,
        v_deployment.policy_id
    );

    RETURN QUERY
    SELECT
        v_validation.accepted,
        v_validation.validation_message;
END;
$$;


-- ============================================================
-- PROCEDURE: PROCESS DEPLOYMENT
-- ============================================================

CREATE OR REPLACE PROCEDURE process_deployment(
    p_deployment_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_deployment deployments%ROWTYPE;
    v_result RECORD;
BEGIN
    SELECT *
    INTO v_deployment
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment does not exist.';
    END IF;

    IF v_deployment.status <> 'CREATED' THEN
        RAISE EXCEPTION
            'Only CREATED deployments can be processed.';
    END IF;

    SELECT *
    INTO v_result
    FROM deployment_eligibility(p_deployment_id);

    IF NOT v_result.eligible THEN
        UPDATE deployments
        SET
            status = 'FAILED',
            failure_reason = v_result.reason,
            completed_at = NOW()
        WHERE deployment_id = p_deployment_id;

        RAISE EXCEPTION
            'Deployment rejected: %',
            v_result.reason;
    END IF;

    UPDATE deployments
    SET status = 'VALIDATED'
    WHERE deployment_id = p_deployment_id;

    UPDATE deployments
    SET status = 'BUILT'
    WHERE deployment_id = p_deployment_id;

    UPDATE deployments
    SET status = 'DEPLOYING'
    WHERE deployment_id = p_deployment_id;

    -- Runtime readiness is confirmed separately through health events.
END;
$$;


-- ============================================================
-- TRIGGER: PROTECT BUILD STAGE PACKAGE ASSIGNMENT
-- ============================================================

CREATE OR REPLACE FUNCTION enforce_runtime_package_policy()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_type stage_type;
BEGIN
    SELECT stage_type
    INTO v_type
    FROM build_stages
    WHERE stage_id = NEW.stage_id;

    IF v_type = 'RUNTIME'
       AND NEW.package_name IN (
           'gcc',
           'g++',
           'make',
           'git'
       )
    THEN
        RAISE EXCEPTION
            'Build package % cannot be installed in runtime stage.',
            NEW.package_name;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_runtime_package_policy
BEFORE INSERT OR UPDATE ON stage_packages
FOR EACH ROW
EXECUTE FUNCTION enforce_runtime_package_policy();


-- ============================================================
-- TRIGGER: PROTECT DEPLOYMENT STATE TRANSITIONS
-- ============================================================

CREATE OR REPLACE FUNCTION enforce_deployment_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status = NEW.status THEN
        RETURN NEW;
    END IF;

    IF NOT (
        (OLD.status = 'CREATED'
            AND NEW.status IN ('VALIDATED', 'FAILED'))

        OR

        (OLD.status = 'VALIDATED'
            AND NEW.status IN ('BUILT', 'FAILED'))

        OR

        (OLD.status = 'BUILT'
            AND NEW.status IN ('DEPLOYING', 'FAILED'))

        OR

        (OLD.status = 'DEPLOYING'
            AND NEW.status IN ('RUNNING', 'FAILED'))

        OR

        (OLD.status = 'RUNNING'
            AND NEW.status IN ('STOPPED', 'FAILED'))

        OR

        (OLD.status = 'FAILED'
            AND NEW.status = 'STOPPED')
    ) THEN
        RAISE EXCEPTION
            'Invalid deployment transition: % -> %',
            OLD.status,
            NEW.status;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_deployment_transition
BEFORE UPDATE OF status ON deployments
FOR EACH ROW
EXECUTE FUNCTION enforce_deployment_transition();


-- ============================================================
-- REPORTING VIEW
-- ============================================================

CREATE OR REPLACE VIEW container_production_report AS
SELECT
    a.application_name,
    i.image_name,
    i.image_tag,
    i.image_size_mb,
    i.runtime_user,
    i.exposed_port,
    i.health_path,
    d.environment,
    d.status AS deployment_status,

    COUNT(h.health_event_id) AS total_health_checks,

    COUNT(h.health_event_id)
        FILTER (WHERE h.status = 'HEALTHY')
        AS successful_health_checks,

    COUNT(h.health_event_id)
        FILTER (WHERE h.status = 'UNHEALTHY')
        AS failed_health_checks,

    MAX(h.checked_at) AS last_health_check

FROM container_images i

JOIN applications a
    ON a.application_id = i.application_id

LEFT JOIN deployments d
    ON d.image_id = i.image_id

LEFT JOIN health_events h
    ON h.deployment_id = d.deployment_id

GROUP BY
    a.application_name,
    i.image_id,
    i.image_name,
    i.image_tag,
    i.image_size_mb,
    i.runtime_user,
    i.exposed_port,
    i.health_path,
    d.environment,
    d.status;


-- ============================================================
-- SAMPLE DATA
-- ============================================================

INSERT INTO applications (
    application_name,
    owner_team
)
VALUES
    ('inventory-api', 'Platform Engineering'),
    ('payment-service', 'Payments Engineering'),
    ('reporting-api', 'Data Engineering');


INSERT INTO registries (
    registry_name,
    registry_url,
    trusted
)
VALUES
    ('production-registry',
     'registry.example.com',
     TRUE),

    ('untrusted-registry',
     'untrusted.example.com',
     FALSE);


INSERT INTO container_policies (
    policy_name,
    maximum_image_size_mb,
    require_multi_stage,
    require_non_root,
    require_health_check,
    require_trusted_registry
)
VALUES
    ('production-standard', 200, TRUE, TRUE, TRUE, TRUE),

    ('restricted-production', 100, TRUE, TRUE, TRUE, TRUE);


-- Valid inventory image.

INSERT INTO container_images (
    application_id,
    registry_id,
    image_name,
    image_tag,
    image_digest,
    image_size_mb,
    runtime_user,
    exposed_port,
    health_path
)
SELECT
    a.application_id,
    r.registry_id,
    'inventory-api',
    '1.0.0',
    REPEAT('a', 64),
    145,
    '10001',
    8080,
    '/health'
FROM applications a
CROSS JOIN registries r
WHERE a.application_name = 'inventory-api'
  AND r.registry_name = 'production-registry';


-- Valid payment image.

INSERT INTO container_images (
    application_id,
    registry_id,
    image_name,
    image_tag,
    image_size_mb,
    runtime_user,
    exposed_port,
    health_path
)
SELECT
    a.application_id,
    r.registry_id,
    'payment-service',
    '2.0.0',
    85,
    '10002',
    8081,
    '/health'
FROM applications a
CROSS JOIN registries r
WHERE a.application_name = 'payment-service'
  AND r.registry_name = 'production-registry';


-- Invalid policy case: oversized image.

INSERT INTO container_images (
    application_id,
    registry_id,
    image_name,
    image_tag,
    image_size_mb,
    runtime_user,
    exposed_port,
    health_path
)
SELECT
    a.application_id,
    r.registry_id,
    'reporting-api',
    '1.0.0',
    350,
    '10003',
    8082,
    '/health'
FROM applications a
CROSS JOIN registries r
WHERE a.application_name = 'reporting-api'
  AND r.registry_name = 'production-registry';


-- Multi-stage build records.

INSERT INTO build_stages (
    image_id,
    stage_name,
    stage_type,
    base_image,
    stage_order
)
SELECT
    image_id,
    'builder',
    'BUILD',
    'python:3.13-slim',
    1
FROM container_images
WHERE image_name = 'inventory-api';


INSERT INTO build_stages (
    image_id,
    stage_name,
    stage_type,
    base_image,
    stage_order
)
SELECT
    image_id,
    'runtime',
    'RUNTIME',
    'python:3.13-slim',
    2
FROM container_images
WHERE image_name = 'inventory-api';


INSERT INTO build_stages (
    image_id,
    stage_name,
    stage_type,
    base_image,
    stage_order
)
SELECT
    image_id,
    'builder',
    'BUILD',
    'eclipse-temurin:17-jdk',
    1
FROM container_images
WHERE image_name = 'payment-service';


INSERT INTO build_stages (
    image_id,
    stage_name,
    stage_type,
    base_image,
    stage_order
)
SELECT
    image_id,
    'runtime',
    'RUNTIME',
    'eclipse-temurin:17-jre',
    2
FROM container_images
WHERE image_name = 'payment-service';


-- Package records.

INSERT INTO stage_packages (
    stage_id,
    package_name,
    package_size_mb,
    is_build_dependency
)
SELECT
    stage_id,
    'gcc',
    35,
    TRUE
FROM build_stages
WHERE stage_name = 'builder'
  AND image_id = (
      SELECT image_id
      FROM container_images
      WHERE image_name = 'inventory-api'
  );


INSERT INTO stage_packages (
    stage_id,
    package_name,
    package_size_mb,
    is_build_dependency
)
SELECT
    stage_id,
    'python-runtime',
    45,
    FALSE
FROM build_stages
WHERE stage_name = 'runtime'
  AND image_id = (
      SELECT image_id
      FROM container_images
      WHERE image_name = 'inventory-api'
  );


-- Artifact transfer from builder to runtime.

INSERT INTO build_artifacts (
    image_id,
    artifact_name,
    source_stage_id,
    destination_path,
    artifact_size_mb,
    checksum
)
SELECT
    i.image_id,
    'application.whl',
    s.stage_id,
    '/opt/application/',
    12,
    REPEAT('b', 64)
FROM container_images i
JOIN build_stages s
    ON s.image_id = i.image_id
WHERE i.image_name = 'inventory-api'
  AND s.stage_name = 'builder';


-- Health check configuration.

INSERT INTO health_check_config (
    image_id,
    interval_seconds,
    timeout_seconds,
    start_period_seconds,
    retries
)
SELECT
    image_id,
    30,
    5,
    10,
    3
FROM container_images
WHERE image_name IN (
    'inventory-api',
    'payment-service'
);


-- Optimization report.

INSERT INTO optimization_reports (
    image_id,
    original_size_mb,
    optimized_size_mb,
    removed_packages,
    optimization_method
)
SELECT
    image_id,
    210,
    145,
    ARRAY['gcc', 'git', 'build-essential'],
    'Multi-stage build and dependency removal'
FROM container_images
WHERE image_name = 'inventory-api';


-- Build execution.

INSERT INTO builds (
    image_id,
    status,
    started_at,
    completed_at,
    build_duration_seconds
)
SELECT
    image_id,
    'SUCCEEDED',
    NOW() - INTERVAL '2 minutes',
    NOW(),
    45
FROM container_images
WHERE image_name = 'inventory-api';


-- Create deployment.

INSERT INTO deployments (
    image_id,
    policy_id,
    environment,
    status
)
SELECT
    i.image_id,
    p.policy_id,
    'production',
    'CREATED'
FROM container_images i
CROSS JOIN container_policies p
WHERE i.image_name = 'inventory-api'
  AND p.policy_name = 'production-standard';


-- ============================================================
-- QUERY 1: RETRIEVE IMAGE AND BUILD STAGES
-- ============================================================

SELECT
    i.image_name,
    i.image_tag,
    s.stage_name,
    s.stage_type,
    s.base_image,
    s.stage_order
FROM container_images i
JOIN build_stages s
    ON s.image_id = i.image_id
ORDER BY i.image_name, s.stage_order;


-- ============================================================
-- QUERY 2: VALIDATE IMAGE AGAINST POLICY
-- ============================================================

SELECT
    i.image_name,
    v.accepted,
    v.validation_message
FROM container_images i
CROSS JOIN LATERAL validate_container_image(
    i.image_id,
    (
        SELECT policy_id
        FROM container_policies
        WHERE policy_name = 'production-standard'
    )
) v
ORDER BY i.image_name;


-- ============================================================
-- QUERY 3: PACKAGE DISTRIBUTION
-- ============================================================

SELECT
    i.image_name,
    s.stage_type,
    COUNT(p.package_id) AS package_count,
    COALESCE(
        SUM(p.package_size_mb),
        0
    ) AS package_size_mb
FROM container_images i
JOIN build_stages s
    ON s.image_id = i.image_id
LEFT JOIN stage_packages p
    ON p.stage_id = s.stage_id
GROUP BY
    i.image_name,
    s.stage_type
ORDER BY i.image_name, s.stage_type;


-- ============================================================
-- QUERY 4: IMAGE OPTIMIZATION
-- ============================================================

SELECT
    i.image_name,
    o.original_size_mb,
    o.optimized_size_mb,
    ROUND(
        (
            (o.original_size_mb - o.optimized_size_mb)
            / o.original_size_mb
        ) * 100,
        2
    ) AS reduction_percentage
FROM optimization_reports o
JOIN container_images i
    ON i.image_id = o.image_id;


-- ============================================================
-- QUERY 5: DEPLOYMENT ELIGIBILITY
-- ============================================================

SELECT
    d.deployment_id,
    i.image_name,
    e.eligible,
    e.reason
FROM deployments d
JOIN container_images i
    ON i.image_id = d.image_id
CROSS JOIN LATERAL deployment_eligibility(
    d.deployment_id
) e;


-- ============================================================
-- QUERY 6: AGGREGATED BUILD PERFORMANCE
-- ============================================================

SELECT
    i.image_name,
    COUNT(b.build_id) AS total_builds,
    COUNT(*) FILTER (
        WHERE b.status = 'SUCCEEDED'
    ) AS successful_builds,
    COUNT(*) FILTER (
        WHERE b.status = 'FAILED'
    ) AS failed_builds,
    ROUND(
        AVG(b.build_duration_seconds),
        2
    ) AS average_build_seconds
FROM container_images i
LEFT JOIN builds b
    ON b.image_id = i.image_id
GROUP BY i.image_id, i.image_name;


-- ============================================================
-- QUERY 7: HEALTH MONITORING REPORT
-- ============================================================

SELECT
    d.deployment_id,
    d.environment,
    COUNT(h.health_event_id) AS total_checks,
    COUNT(*) FILTER (
        WHERE h.status = 'HEALTHY'
    ) AS healthy_checks,
    COUNT(*) FILTER (
        WHERE h.status = 'UNHEALTHY'
    ) AS unhealthy_checks,
    ROUND(
        AVG(h.response_time_ms),
        2
    ) AS average_latency_ms
FROM deployments d
LEFT JOIN health_events h
    ON h.deployment_id = d.deployment_id
GROUP BY d.deployment_id, d.environment;


-- ============================================================
-- QUERY 8: CTE FOR PRODUCTION IMAGE COMPLIANCE
-- ============================================================

WITH image_compliance AS (
    SELECT
        i.image_id,
        i.image_name,
        i.image_size_mb,
        i.runtime_user,
        COUNT(s.stage_id) AS stage_count,
        COUNT(*) FILTER (
            WHERE s.stage_type = 'BUILD'
        ) AS build_stage_count,
        COUNT(*) FILTER (
            WHERE s.stage_type = 'RUNTIME'
        ) AS runtime_stage_count
    FROM container_images i
    LEFT JOIN build_stages s
        ON s.image_id = i.image_id
    GROUP BY
        i.image_id,
        i.image_name,
        i.image_size_mb,
        i.runtime_user
)
SELECT
    *,
    (
        stage_count >= 2
        AND build_stage_count >= 1
        AND runtime_stage_count >= 1
        AND runtime_user NOT IN ('root', '0')
        AND image_size_mb <= 200
    ) AS structurally_compliant
FROM image_compliance;


-- ============================================================
-- QUERY 9: PRODUCTION DASHBOARD
-- ============================================================

SELECT *
FROM container_production_report
ORDER BY application_name;


-- ============================================================
-- TRANSACTION: PROCESS A DEPLOYMENT
-- ============================================================

-- Execute this transaction separately when operationally ready.
--
-- BEGIN;
-- CALL process_deployment(1);
-- COMMIT;
--
-- If processing fails, issue ROLLBACK.
-- The procedure intentionally stops at DEPLOYING.
-- A successful runtime health check must confirm RUNNING.


COMMIT;
