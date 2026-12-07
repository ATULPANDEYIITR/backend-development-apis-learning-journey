/*
 * Docker Compose Multi-Container Deployment Management
 *
 * PostgreSQL 15+
 *
 * Relational entities:
 *   Projects
 *   Services
 *   Dependencies
 *   Images
 *   Environment configurations
 *   Deployment profiles
 *   Port mappings
 *   Health checks
 *   Deployments
 *   Deployment service states
 *   Deployment events
 *   Dependency evaluation
 *   Restart policies
 *
 * All deployment metadata is stored separately from runtime secrets.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS compose_management;

SET search_path TO compose_management, public;

-- ============================================================
-- 1. DOMAIN TYPES
-- ============================================================

CREATE TYPE service_state AS ENUM (
    'created',
    'starting',
    'running',
    'healthy',
    'unhealthy',
    'failed',
    'stopping',
    'stopped'
);

CREATE TYPE dependency_condition AS ENUM (
    'service_started',
    'service_healthy',
    'service_completed_successfully'
);

CREATE TYPE restart_policy AS ENUM (
    'no',
    'always',
    'on-failure',
    'unless-stopped'
);

CREATE TYPE deployment_status AS ENUM (
    'pending',
    'running',
    'completed',
    'failed',
    'cancelled'
);

CREATE TYPE health_status AS ENUM (
    'none',
    'starting',
    'healthy',
    'unhealthy'
);

-- ============================================================
-- 2. PROJECTS
-- ============================================================

CREATE TABLE projects (
    project_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_name VARCHAR(100) NOT NULL UNIQUE,
    description TEXT NOT NULL DEFAULT '',
    compose_version VARCHAR(20) NOT NULL DEFAULT '3.9',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT project_name_valid
        CHECK (project_name ~ '^[a-zA-Z0-9_-]+$')
);

-- ============================================================
-- 3. DEPLOYMENT PROFILES
-- ============================================================

CREATE TABLE profiles (
    profile_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES projects(project_id) ON DELETE CASCADE,
    profile_name VARCHAR(100) NOT NULL,

    UNIQUE (project_id, profile_name)
);

-- ============================================================
-- 4. SERVICES
-- ============================================================

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES projects(project_id) ON DELETE CASCADE,

    service_name VARCHAR(100) NOT NULL,
    image_name VARCHAR(255) NOT NULL,
    image_tag VARCHAR(100) NOT NULL DEFAULT 'latest',

    command_text TEXT,
    working_directory TEXT,

    restart restart_policy NOT NULL DEFAULT 'no',

    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    is_one_shot BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (project_id, service_name),

    CONSTRAINT service_name_valid
        CHECK (service_name ~ '^[a-zA-Z0-9_-]+$'),

    CONSTRAINT image_name_not_empty
        CHECK (length(trim(image_name)) > 0)
);

CREATE INDEX idx_services_project
    ON services(project_id);

CREATE INDEX idx_services_image
    ON services(image_name, image_tag);

-- ============================================================
-- 5. SERVICE PROFILES
-- ============================================================

CREATE TABLE service_profiles (
    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,
    profile_id BIGINT NOT NULL
        REFERENCES profiles(profile_id) ON DELETE CASCADE,

    PRIMARY KEY (service_id, profile_id)
);

-- ============================================================
-- 6. SERVICE DEPENDENCIES
-- ============================================================

CREATE TABLE service_dependencies (
    dependency_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,

    depends_on_service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,

    condition dependency_condition NOT NULL DEFAULT 'service_started',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT no_self_dependency
        CHECK (service_id <> depends_on_service_id),

    UNIQUE (service_id, depends_on_service_id)
);

CREATE INDEX idx_dependencies_parent
    ON service_dependencies(depends_on_service_id);

CREATE INDEX idx_dependencies_child
    ON service_dependencies(service_id);

-- ============================================================
-- 7. PORT MAPPINGS
-- ============================================================

CREATE TABLE port_mappings (
    port_mapping_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,

    host_ip INET,
    host_port INTEGER NOT NULL,
    container_port INTEGER NOT NULL,
    protocol VARCHAR(10) NOT NULL DEFAULT 'tcp',

    UNIQUE (service_id, container_port, protocol),

    CHECK (host_port BETWEEN 1 AND 65535),
    CHECK (container_port BETWEEN 1 AND 65535),
    CHECK (protocol IN ('tcp', 'udp'))
);

-- Only one service may claim a given host IP and port.
-- A null host IP is represented by 0.0.0.0 for this model.
CREATE UNIQUE INDEX idx_unique_host_port
    ON port_mappings(
        COALESCE(host_ip, '0.0.0.0'::inet),
        host_port,
        protocol
    );

CREATE INDEX idx_port_service
    ON port_mappings(service_id);

-- ============================================================
-- 8. ENVIRONMENT CONFIGURATION
-- ============================================================

CREATE TABLE environment_variables (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,

    variable_name VARCHAR(150) NOT NULL,

    variable_value TEXT,

    is_required BOOLEAN NOT NULL DEFAULT FALSE,
    is_secret BOOLEAN NOT NULL DEFAULT FALSE,

    UNIQUE (service_id, variable_name),

    CHECK (
        variable_name ~ '^[A-Za-z_][A-Za-z0-9_]*$'
    ),

    CHECK (
        NOT is_required OR variable_value IS NOT NULL
    ),

    CHECK (
        NOT is_secret OR variable_value IS NULL
    )
);

CREATE INDEX idx_environment_service
    ON environment_variables(service_id);

-- Secret values are not stored in this table.
-- Store secret references in an external secret manager.

-- ============================================================
-- 9. HEALTH CHECK CONFIGURATION
-- ============================================================

CREATE TABLE health_checks (
    health_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL UNIQUE
        REFERENCES services(service_id) ON DELETE CASCADE,

    test_command TEXT NOT NULL,

    interval_seconds INTEGER NOT NULL DEFAULT 30,
    timeout_seconds INTEGER NOT NULL DEFAULT 10,
    retries INTEGER NOT NULL DEFAULT 3,
    start_period_seconds INTEGER NOT NULL DEFAULT 0,

    CHECK (interval_seconds > 0),
    CHECK (timeout_seconds > 0),
    CHECK (retries > 0),
    CHECK (start_period_seconds >= 0)
);

-- ============================================================
-- 10. DEPLOYMENTS
-- ============================================================

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    project_id BIGINT NOT NULL
        REFERENCES projects(project_id),

    deployment_number INTEGER NOT NULL,

    status deployment_status NOT NULL DEFAULT 'pending',

    requested_by VARCHAR(150) NOT NULL,

    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,

    failure_reason TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (project_id, deployment_number),

    CHECK (
        completed_at IS NULL OR
        started_at IS NOT NULL
    )
);

CREATE INDEX idx_deployment_project_status
    ON deployments(project_id, status, created_at DESC);

-- ============================================================
-- 11. DEPLOYMENT PROFILE SELECTION
-- ============================================================

CREATE TABLE deployment_profiles (
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id) ON DELETE CASCADE,

    profile_id BIGINT NOT NULL
        REFERENCES profiles(profile_id),

    PRIMARY KEY (deployment_id, profile_id)
);

-- ============================================================
-- 12. DEPLOYED SERVICE STATES
-- ============================================================

CREATE TABLE deployment_services (
    deployment_service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id) ON DELETE CASCADE,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id),

    state service_state NOT NULL DEFAULT 'created',

    health health_status NOT NULL DEFAULT 'none',

    started_at TIMESTAMPTZ,
    stopped_at TIMESTAMPTZ,

    failure_reason TEXT,

    UNIQUE (deployment_id, service_id)
);

CREATE INDEX idx_deployment_services_state
    ON deployment_services(deployment_id, state);

CREATE INDEX idx_deployment_services_service
    ON deployment_services(service_id, deployment_id);

-- ============================================================
-- 13. DEPLOYMENT EVENTS
-- ============================================================

CREATE TABLE deployment_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id) ON DELETE CASCADE,

    service_id BIGINT
        REFERENCES services(service_id),

    event_type VARCHAR(80) NOT NULL,

    event_message TEXT NOT NULL DEFAULT '',

    event_time TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_deployment_events_timeline
    ON deployment_events(deployment_id, event_time, event_id);

-- ============================================================
-- 14. SERVICE STATE VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_service_state_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.state = NEW.state THEN
        RETURN NEW;
    END IF;

    IF NOT (
        (OLD.state = 'created'
            AND NEW.state IN ('starting', 'stopped'))
        OR
        (OLD.state = 'starting'
            AND NEW.state IN ('running', 'failed'))
        OR
        (OLD.state = 'running'
            AND NEW.state IN (
                'healthy', 'unhealthy', 'failed', 'stopping'
            ))
        OR
        (OLD.state = 'healthy'
            AND NEW.state IN (
                'unhealthy', 'failed', 'stopping'
            ))
        OR
        (OLD.state = 'unhealthy'
            AND NEW.state IN (
                'healthy', 'failed', 'stopping'
            ))
        OR
        (OLD.state = 'failed'
            AND NEW.state IN (
                'starting', 'stopping', 'stopped'
            ))
        OR
        (OLD.state = 'stopping'
            AND NEW.state = 'stopped')
        OR
        (OLD.state = 'stopped'
            AND NEW.state = 'starting')
    ) THEN
        RAISE EXCEPTION
            'Invalid service state transition: % -> %',
            OLD.state,
            NEW.state;
    END IF;

    IF NEW.state = 'starting' THEN
        NEW.started_at = NOW();
    END IF;

    IF NEW.state = 'stopped' THEN
        NEW.stopped_at = NOW();
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_service_state
BEFORE UPDATE OF state
ON deployment_services
FOR EACH ROW
EXECUTE FUNCTION validate_service_state_transition();

-- ============================================================
-- 15. AUDIT EVENT TRIGGER
-- ============================================================

CREATE OR REPLACE FUNCTION log_service_state_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO deployment_events (
        deployment_id,
        service_id,
        event_type,
        event_message
    )
    VALUES (
        NEW.deployment_id,
        NEW.service_id,
        'service_state_changed',
        OLD.state::TEXT || ' -> ' || NEW.state::TEXT
    );

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_log_service_state
AFTER UPDATE OF state
ON deployment_services
FOR EACH ROW
WHEN (OLD.state IS DISTINCT FROM NEW.state)
EXECUTE FUNCTION log_service_state_change();

-- ============================================================
-- 16. DEPENDENCY CYCLE VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_dependency_graph(
    p_project_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    service_count BIGINT;
    visited_count BIGINT;
BEGIN
    SELECT COUNT(*)
    INTO service_count
    FROM services
    WHERE project_id = p_project_id
      AND is_enabled = TRUE;

    IF service_count = 0 THEN
        RETURN FALSE;
    END IF;

    WITH RECURSIVE graph AS (
        SELECT
            service_id AS root_id,
            service_id AS current_id,
            ARRAY[service_id] AS path,
            FALSE AS cycle
        FROM services
        WHERE project_id = p_project_id
          AND is_enabled = TRUE

        UNION ALL

        SELECT
            graph.root_id,
            dependency.depends_on_service_id,
            graph.path || dependency.depends_on_service_id,
            dependency.depends_on_service_id = ANY(graph.path)
        FROM graph
        JOIN service_dependencies dependency
          ON dependency.service_id = graph.current_id
        JOIN services parent
          ON parent.service_id = dependency.depends_on_service_id
        WHERE parent.project_id = p_project_id
          AND parent.is_enabled = TRUE
          AND NOT graph.cycle
    )
    SELECT COUNT(*)
    INTO visited_count
    FROM graph
    WHERE cycle = TRUE;

    IF visited_count > 0 THEN
        RAISE EXCEPTION
            'Circular dependency detected in project %',
            p_project_id;
    END IF;

    RETURN TRUE;
END;
$$;

-- ============================================================
-- 17. DEPLOYMENT ELIGIBILITY
-- ============================================================

CREATE OR REPLACE FUNCTION evaluate_deployment(
    p_deployment_id BIGINT
)
RETURNS TABLE (
    service_name VARCHAR,
    eligible BOOLEAN,
    reason TEXT
)
LANGUAGE sql
AS $$
    SELECT
        child.service_name::VARCHAR,

        CASE
            WHEN child.is_enabled = FALSE THEN FALSE

            WHEN EXISTS (
                SELECT 1
                FROM service_dependencies dependency
                LEFT JOIN services parent
                    ON parent.service_id =
                       dependency.depends_on_service_id
                WHERE dependency.service_id = child.service_id
                  AND parent.service_id IS NULL
            ) THEN FALSE

            WHEN EXISTS (
                SELECT 1
                FROM service_dependencies dependency
                JOIN services parent
                    ON parent.service_id =
                       dependency.depends_on_service_id
                WHERE dependency.service_id = child.service_id
                  AND parent.project_id <> child.project_id
            ) THEN FALSE

            ELSE TRUE
        END AS eligible,

        CASE
            WHEN child.is_enabled = FALSE
                THEN 'Service is disabled'

            WHEN EXISTS (
                SELECT 1
                FROM service_dependencies dependency
                LEFT JOIN services parent
                    ON parent.service_id =
                       dependency.depends_on_service_id
                WHERE dependency.service_id = child.service_id
                  AND parent.service_id IS NULL
            )
                THEN 'Dependency is missing'

            WHEN EXISTS (
                SELECT 1
                FROM service_dependencies dependency
                JOIN services parent
                    ON parent.service_id =
                       dependency.depends_on_service_id
                WHERE dependency.service_id = child.service_id
                  AND parent.project_id <> child.project_id
            )
                THEN 'Dependency belongs to another project'

            ELSE 'Configuration-level validation passed'
        END AS reason

    FROM deployment_services deployed
    JOIN services child
      ON child.service_id = deployed.service_id

    WHERE deployed.deployment_id = p_deployment_id;
$$;

-- ============================================================
-- 18. DEPLOYMENT CREATION PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE create_deployment(
    p_project_id BIGINT,
    p_requested_by VARCHAR,
    p_deployment_id OUT BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    next_number INTEGER;
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM projects
        WHERE project_id = p_project_id
    ) THEN
        RAISE EXCEPTION 'Project does not exist';
    END IF;

    IF p_requested_by IS NULL OR trim(p_requested_by) = '' THEN
        RAISE EXCEPTION 'Deployment requester is required';
    END IF;

    PERFORM validate_dependency_graph(p_project_id);

    SELECT COALESCE(MAX(deployment_number), 0) + 1
    INTO next_number
    FROM deployments
    WHERE project_id = p_project_id
    FOR UPDATE;

    INSERT INTO deployments (
        project_id,
        deployment_number,
        status,
        requested_by
    )
    VALUES (
        p_project_id,
        next_number,
        'pending',
        p_requested_by
    )
    RETURNING deployment_id INTO p_deployment_id;

    INSERT INTO deployment_services (
        deployment_id,
        service_id,
        state,
        health
    )
    SELECT
        p_deployment_id,
        service.service_id,
        'created',
        CASE
            WHEN health.health_check_id IS NULL THEN 'none'
            ELSE 'starting'
        END
    FROM services service
    LEFT JOIN health_checks health
      ON health.service_id = service.service_id
    WHERE service.project_id = p_project_id
      AND service.is_enabled = TRUE;

    INSERT INTO deployment_events (
        deployment_id,
        event_type,
        event_message
    )
    VALUES (
        p_deployment_id,
        'deployment_created',
        'Deployment metadata and service states initialized'
    );
END;
$$;

-- ============================================================
-- 19. DEPLOYMENT STATUS UPDATE
-- ============================================================

CREATE OR REPLACE FUNCTION validate_deployment_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status = NEW.status THEN
        RETURN NEW;
    END IF;

    IF NOT (
        (OLD.status = 'pending'
            AND NEW.status IN ('running', 'cancelled', 'failed'))
        OR
        (OLD.status = 'running'
            AND NEW.status IN ('completed', 'failed', 'cancelled'))
    ) THEN
        RAISE EXCEPTION
            'Invalid deployment transition: % -> %',
            OLD.status,
            NEW.status;
    END IF;

    IF NEW.status = 'running' THEN
        NEW.started_at = NOW();
    END IF;

    IF NEW.status IN ('completed', 'failed', 'cancelled') THEN
        NEW.completed_at = NOW();
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_deployment_transition
BEFORE UPDATE OF status
ON deployments
FOR EACH ROW
EXECUTE FUNCTION validate_deployment_transition();

-- ============================================================
-- 20. SERVICE STARTUP READINESS QUERY
-- ============================================================

CREATE OR REPLACE FUNCTION check_dependency_readiness(
    p_deployment_id BIGINT,
    p_service_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    all_ready BOOLEAN;
BEGIN
    SELECT NOT EXISTS (
        SELECT 1
        FROM service_dependencies dependency

        LEFT JOIN deployment_services parent
          ON parent.deployment_id = p_deployment_id
         AND parent.service_id = dependency.depends_on_service_id

        WHERE dependency.service_id = p_service_id

          AND (
              parent.deployment_service_id IS NULL

              OR (
                  dependency.condition = 'service_started'
                  AND parent.state NOT IN (
                      'starting', 'running', 'healthy'
                  )
              )

              OR (
                  dependency.condition = 'service_healthy'
                  AND parent.state <> 'healthy'
              )

              OR (
                  dependency.condition =
                      'service_completed_successfully'
                  AND parent.state <> 'stopped'
              )
          )
    )
    INTO all_ready;

    RETURN all_ready;
END;
$$;

-- ============================================================
-- 21. START SERVICE PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE start_service(
    p_deployment_id BIGINT,
    p_service_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    current_state service_state;
    deployment_state_value deployment_status;
BEGIN
    SELECT status
    INTO deployment_state_value
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment not found';
    END IF;

    IF deployment_state_value NOT IN ('pending', 'running') THEN
        RAISE EXCEPTION 'Deployment is not active';
    END IF;

    SELECT state
    INTO current_state
    FROM deployment_services
    WHERE deployment_id = p_deployment_id
      AND service_id = p_service_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service not registered in deployment';
    END IF;

    IF current_state NOT IN ('created', 'stopped') THEN
        RAISE EXCEPTION 'Service cannot be started from state %',
            current_state;
    END IF;

    IF NOT check_dependency_readiness(
        p_deployment_id,
        p_service_id
    ) THEN
        RAISE EXCEPTION
            'Service dependencies are not ready';
    END IF;

    UPDATE deployment_services
    SET state = 'starting'
    WHERE deployment_id = p_deployment_id
      AND service_id = p_service_id;

    UPDATE deployment_services
    SET state = 'running'
    WHERE deployment_id = p_deployment_id
      AND service_id = p_service_id;

    UPDATE deployments
    SET status = 'running'
    WHERE deployment_id = p_deployment_id
      AND status = 'pending';
END;
$$;

-- ============================================================
-- 22. HEALTH STATUS PROCESSING
-- ============================================================

CREATE OR REPLACE PROCEDURE mark_service_healthy(
    p_deployment_id BIGINT,
    p_service_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    current_state service_state;
BEGIN
    SELECT state
    INTO current_state
    FROM deployment_services
    WHERE deployment_id = p_deployment_id
      AND service_id = p_service_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment service not found';
    END IF;

    IF current_state <> 'running'
       AND current_state <> 'unhealthy' THEN
        RAISE EXCEPTION
            'Cannot mark service healthy from state %',
            current_state;
    END IF;

    UPDATE deployment_services
    SET state = 'healthy',
        health = 'healthy'
    WHERE deployment_id = p_deployment_id
      AND service_id = p_service_id;
END;
$$;

-- ============================================================
-- 23. SAMPLE PROJECT
-- ============================================================

INSERT INTO projects (
    project_name,
    description,
    compose_version
)
VALUES (
    'enterprise-platform',
    'Multi-container web platform with database, cache, API and worker',
    '3.9'
);

INSERT INTO profiles (project_id, profile_name)
SELECT project_id, 'background'
FROM projects
WHERE project_name = 'enterprise-platform';

-- ============================================================
-- 24. SAMPLE SERVICES
-- ============================================================

INSERT INTO services (
    project_id,
    service_name,
    image_name,
    image_tag,
    restart
)
SELECT
    project_id,
    sample.service_name,
    sample.image_name,
    sample.image_tag,
    sample.restart
FROM projects
CROSS JOIN (
    VALUES
        ('database', 'postgres', '18', 'unless-stopped'::restart_policy),
        ('cache', 'redis', '8', 'always'::restart_policy),
        ('api', 'enterprise-api', '1.0', 'on-failure'::restart_policy),
        ('web', 'nginx', 'alpine', 'unless-stopped'::restart_policy),
        ('worker', 'enterprise-worker', '1.0', 'on-failure'::restart_policy)
) AS sample(service_name, image_name, image_tag, restart)
WHERE project_name = 'enterprise-platform';

-- ============================================================
-- 25. SAMPLE DEPENDENCIES
-- ============================================================

INSERT INTO service_dependencies (
    service_id,
    depends_on_service_id,
    condition
)
SELECT child.service_id, parent.service_id, sample.condition
FROM (
    VALUES
        ('api', 'database', 'service_healthy'::dependency_condition),
        ('api', 'cache', 'service_healthy'::dependency_condition),
        ('web', 'api', 'service_healthy'::dependency_condition),
        ('worker', 'database', 'service_healthy'::dependency_condition),
        ('worker', 'cache', 'service_healthy'::dependency_condition)
) AS sample(child_name, parent_name, condition)
JOIN services child
  ON child.service_name = sample.child_name
JOIN services parent
  ON parent.service_name = sample.parent_name
 AND parent.project_id = child.project_id;

-- ============================================================
-- 26. PROFILE ASSIGNMENT
-- ============================================================

INSERT INTO service_profiles (service_id, profile_id)
SELECT service.service_id, profile.profile_id
FROM services service
JOIN profiles profile
  ON profile.project_id = service.project_id
WHERE service.service_name = 'worker'
  AND profile.profile_name = 'background';

-- ============================================================
-- 27. SAMPLE PORT MAPPINGS
-- ============================================================

INSERT INTO port_mappings (
    service_id,
    host_port,
    container_port,
    protocol
)
SELECT service_id, 5432, 5432, 'tcp'
FROM services
WHERE service_name = 'database'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

INSERT INTO port_mappings (
    service_id,
    host_port,
    container_port,
    protocol
)
SELECT service_id, 8000, 8000, 'tcp'
FROM services
WHERE service_name = 'api'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

INSERT INTO port_mappings (
    service_id,
    host_port,
    container_port,
    protocol
)
SELECT service_id, 8080, 80, 'tcp'
FROM services
WHERE service_name = 'web'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

-- ============================================================
-- 28. ENVIRONMENT VARIABLES
-- ============================================================

INSERT INTO environment_variables (
    service_id,
    variable_name,
    variable_value,
    is_required,
    is_secret
)
SELECT
    service_id,
    'POSTGRES_DB',
    'enterprise',
    TRUE,
    FALSE
FROM services
WHERE service_name = 'database'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

INSERT INTO environment_variables (
    service_id,
    variable_name,
    variable_value,
    is_required,
    is_secret
)
SELECT
    service_id,
    'POSTGRES_USER',
    'appuser',
    TRUE,
    FALSE
FROM services
WHERE service_name = 'database'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

INSERT INTO environment_variables (
    service_id,
    variable_name,
    variable_value,
    is_required,
    is_secret
)
SELECT
    service_id,
    'POSTGRES_PASSWORD',
    NULL,
    TRUE,
    TRUE
FROM services
WHERE service_name = 'database'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

INSERT INTO environment_variables (
    service_id,
    variable_name,
    variable_value
)
SELECT
    service_id,
    'REDIS_HOST',
    'cache'
FROM services
WHERE service_name = 'api'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

-- ============================================================
-- 29. HEALTH CHECKS
-- ============================================================

INSERT INTO health_checks (
    service_id,
    test_command,
    interval_seconds,
    timeout_seconds,
    retries,
    start_period_seconds
)
SELECT
    service_id,
    'pg_isready',
    5,
    3,
    5,
    10
FROM services
WHERE service_name = 'database'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

INSERT INTO health_checks (
    service_id,
    test_command,
    interval_seconds,
    timeout_seconds,
    retries,
    start_period_seconds
)
SELECT
    service_id,
    'redis-cli ping',
    5,
    2,
    3,
    5
FROM services
WHERE service_name = 'cache'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

INSERT INTO health_checks (
    service_id,
    test_command,
    interval_seconds,
    timeout_seconds,
    retries,
    start_period_seconds
)
SELECT
    service_id,
    'HTTP GET /health',
    10,
    5,
    3,
    15
FROM services
WHERE service_name = 'api'
  AND project_id = (
      SELECT project_id
      FROM projects
      WHERE project_name = 'enterprise-platform'
  );

-- ============================================================
-- 30. VIEWS
-- ============================================================

CREATE OR REPLACE VIEW service_configuration_view AS
SELECT
    project.project_name,
    service.service_id,
    service.service_name,
    service.image_name,
    service.image_tag,
    service.restart,
    service.is_enabled,
    service.is_one_shot,
    health.test_command,
    health.interval_seconds,
    health.retries
FROM services service
JOIN projects project
  ON project.project_id = service.project_id
LEFT JOIN health_checks health
  ON health.service_id = service.service_id;

CREATE OR REPLACE VIEW dependency_report_view AS
SELECT
    child.project_id,
    child.service_name AS service_name,
    parent.service_name AS dependency_name,
    dependency.condition
FROM service_dependencies dependency
JOIN services child
  ON child.service_id = dependency.service_id
JOIN services parent
  ON parent.service_id = dependency.depends_on_service_id;

CREATE OR REPLACE VIEW deployment_status_view AS
SELECT
    deployment.deployment_id,
    project.project_name,
    deployment.deployment_number,
    deployment.status AS deployment_status,
    service.service_name,
    deployed.state AS service_state,
    deployed.health,
    deployed.failure_reason
FROM deployments deployment
JOIN projects project
  ON project.project_id = deployment.project_id
JOIN deployment_services deployed
  ON deployed.deployment_id = deployment.deployment_id
JOIN services service
  ON service.service_id = deployed.service_id;

-- ============================================================
-- 31. CREATE A SAMPLE DEPLOYMENT
-- ============================================================

DO $$
DECLARE
    selected_project BIGINT;
    selected_deployment BIGINT;
    selected_profile BIGINT;
BEGIN
    SELECT project_id
    INTO selected_project
    FROM projects
    WHERE project_name = 'enterprise-platform';

    CALL create_deployment(
        selected_project,
        'deployment-operator',
        selected_deployment
    );

    SELECT profile_id
    INTO selected_profile
    FROM profiles
    WHERE project_id = selected_project
      AND profile_name = 'background';

    INSERT INTO deployment_profiles (
        deployment_id,
        profile_id
    )
    VALUES (
        selected_deployment,
        selected_profile
    );
END;
$$;

-- ============================================================
-- 32. RETRIEVAL QUERIES
-- ============================================================

SELECT *
FROM service_configuration_view
ORDER BY project_name, service_name;

SELECT *
FROM dependency_report_view
ORDER BY service_name, dependency_name;

-- ============================================================
-- 33. DEPENDENCY GRAPH EVALUATION USING A RECURSIVE CTE
-- ============================================================

WITH RECURSIVE dependency_tree AS (
    SELECT
        service.service_id,
        service.service_name,
        service.service_name AS path,
        0 AS depth
    FROM services service
    WHERE service.service_name = 'web'
      AND service.project_id = (
          SELECT project_id
          FROM projects
          WHERE project_name = 'enterprise-platform'
      )

    UNION ALL

    SELECT
        parent.service_id,
        parent.service_name,
        tree.path || ' -> ' || parent.service_name,
        tree.depth + 1
    FROM dependency_tree tree
    JOIN service_dependencies dependency
      ON dependency.service_id = tree.service_id
    JOIN services parent
      ON parent.service_id = dependency.depends_on_service_id
    WHERE tree.depth < 20
)
SELECT
    service_name,
    path,
    depth
FROM dependency_tree
ORDER BY depth DESC;

-- ============================================================
-- 34. VALIDATION QUERY
-- ============================================================

SELECT
    service.service_name,
    variable.variable_name,
    variable.is_required,
    variable.is_secret,
    CASE
        WHEN variable.is_required
         AND NOT variable.is_secret
         AND variable.variable_value IS NULL
            THEN 'INVALID: Required value missing'

        WHEN variable.is_secret
         AND variable.variable_value IS NULL
            THEN 'SECRET REFERENCE REQUIRED'

        ELSE 'CONFIGURED'
    END AS validation_result
FROM services service
JOIN environment_variables variable
  ON variable.service_id = service.service_id
ORDER BY service.service_name, variable.variable_name;

-- ============================================================
-- 35. DEPLOYMENT ELIGIBILITY QUERY
-- ============================================================

SELECT *
FROM evaluate_deployment(
    (
        SELECT MAX(deployment_id)
        FROM deployments
    )
)
ORDER BY service_name;

-- ============================================================
-- 36. AGGREGATION AND REPORTING
-- ============================================================

SELECT
    project.project_name,
    COUNT(DISTINCT service.service_id) AS total_services,
    COUNT(DISTINCT dependency.dependency_id) AS dependency_count,
    COUNT(DISTINCT health.health_check_id) AS health_check_count
FROM projects project
LEFT JOIN services service
  ON service.project_id = project.project_id
LEFT JOIN service_dependencies dependency
  ON dependency.service_id = service.service_id
LEFT JOIN health_checks health
  ON health.service_id = service.service_id
GROUP BY project.project_id, project.project_name;

SELECT
    deployment.status,
    COUNT(*) AS deployment_count
FROM deployments deployment
GROUP BY deployment.status
ORDER BY deployment.status;

-- ============================================================
-- 37. TRANSACTIONAL STARTUP DEMONSTRATION
-- ============================================================

-- Each service is started in a separate transaction.
-- The calling application must use dependency-aware ordering.

DO $$
DECLARE
    deployment_id_value BIGINT;
    database_id BIGINT;
    cache_id BIGINT;
    api_id BIGINT;
    web_id BIGINT;
BEGIN
    SELECT MAX(deployment_id)
    INTO deployment_id_value
    FROM deployments;

    SELECT service_id INTO database_id
    FROM services WHERE service_name = 'database';

    SELECT service_id INTO cache_id
    FROM services WHERE service_name = 'cache';

    SELECT service_id INTO api_id
    FROM services WHERE service_name = 'api';

    SELECT service_id INTO web_id
    FROM services WHERE service_name = 'web';

    -- Database and cache are independent.
    CALL start_service(deployment_id_value, database_id);
    CALL mark_service_healthy(deployment_id_value, database_id);

    CALL start_service(deployment_id_value, cache_id);
    CALL mark_service_healthy(deployment_id_value, cache_id);

    -- API requires both dependencies to be healthy.
    CALL start_service(deployment_id_value, api_id);
    CALL mark_service_healthy(deployment_id_value, api_id);

    -- Web requires a healthy API.
    CALL start_service(deployment_id_value, web_id);

    CALL mark_service_healthy(deployment_id_value, web_id);

    UPDATE deployments
    SET status = 'completed'
    WHERE deployment_id = deployment_id_value
      AND status = 'running';

    INSERT INTO deployment_events (
        deployment_id,
        event_type,
        event_message
    )
    VALUES (
        deployment_id_value,
        'deployment_completed',
        'Database, cache, API and web services are healthy'
    );
END;
$$;

-- ============================================================
-- 38. FINAL DEPLOYMENT REPORT
-- ============================================================

SELECT
    project_name,
    deployment_number,
    deployment_status,
    service_name,
    service_state,
    health,
    failure_reason
FROM deployment_status_view
ORDER BY deployment_id, service_name;

-- ============================================================
-- 39. EVENT HISTORY
-- ============================================================

SELECT
    event.event_id,
    event.event_type,
    service.service_name,
    event.event_message,
    event.event_time
FROM deployment_events event
LEFT JOIN services service
  ON service.service_id = event.service_id
ORDER BY event.event_time, event.event_id;

COMMIT;
