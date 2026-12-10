/*
 * Linux for Backend Engineers
 *
 * PostgreSQL operational inventory and audit platform.
 *
 * Models:
 *   Linux hosts
 *   Processes and process snapshots
 *   Users and file permissions
 *   Systemd services and dependencies
 *   Log events
 *   Network endpoints and connectivity checks
 *   Shell automation executions
 *   Operational policies
 *   Deployment eligibility
 *
 * Target: PostgreSQL 15+
 *
 * Run using a database where the executing role has schema,
 * table, function, trigger and sequence creation privileges.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS linux_ops;

SET search_path TO linux_ops, public;

-- ================================================================
-- ENUM TYPES
-- ================================================================

CREATE TYPE service_state AS ENUM (
    'active',
    'inactive',
    'failed',
    'activating',
    'deactivating',
    'unknown'
);

CREATE TYPE process_state AS ENUM (
    'running',
    'sleeping',
    'stopped',
    'zombie',
    'unknown'
);

CREATE TYPE log_severity AS ENUM (
    'debug',
    'info',
    'warning',
    'error',
    'critical'
);

CREATE TYPE check_state AS ENUM (
    'passed',
    'failed',
    'pending'
);

CREATE TYPE permission_action AS ENUM (
    'read',
    'write',
    'execute'
);

CREATE TYPE execution_status AS ENUM (
    'success',
    'failed',
    'timeout',
    'rejected'
);

-- ================================================================
-- HOST INVENTORY
-- ================================================================

CREATE TABLE hosts (
    host_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    hostname VARCHAR(253) NOT NULL UNIQUE,

    environment VARCHAR(30) NOT NULL
        CHECK (
            environment IN (
                'development',
                'testing',
                'staging',
                'production'
            )
        ),

    operating_system VARCHAR(100) NOT NULL DEFAULT 'Linux',

    kernel_version VARCHAR(100) NOT NULL,

    architecture VARCHAR(30) NOT NULL,

    cpu_cores INTEGER NOT NULL
        CHECK (cpu_cores > 0),

    total_memory_mb BIGINT NOT NULL
        CHECK (total_memory_mb > 0),

    last_seen_at TIMESTAMPTZ,

    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_hosts_environment
    ON hosts(environment, is_enabled);

-- ================================================================
-- LINUX USERS AND GROUPS
-- ================================================================

CREATE TABLE system_users (
    user_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    host_id BIGINT NOT NULL REFERENCES hosts(host_id)
        ON DELETE CASCADE,

    username VARCHAR(64) NOT NULL,

    uid INTEGER NOT NULL CHECK (uid >= 0),

    primary_gid INTEGER NOT NULL CHECK (primary_gid >= 0),

    is_system_user BOOLEAN NOT NULL DEFAULT FALSE,

    is_privileged BOOLEAN NOT NULL DEFAULT FALSE,

    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(host_id, username),

    UNIQUE(host_id, uid)
);

CREATE TABLE system_groups (
    group_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    host_id BIGINT NOT NULL REFERENCES hosts(host_id)
        ON DELETE CASCADE,

    group_name VARCHAR(64) NOT NULL,

    gid INTEGER NOT NULL CHECK (gid >= 0),

    UNIQUE(host_id, group_name),

    UNIQUE(host_id, gid)
);

CREATE TABLE user_group_memberships (
    user_id BIGINT NOT NULL REFERENCES system_users(user_id)
        ON DELETE CASCADE,

    group_id BIGINT NOT NULL REFERENCES system_groups(group_id)
        ON DELETE CASCADE,

    PRIMARY KEY(user_id, group_id)
);

-- ================================================================
-- PROCESS INVENTORY
-- ================================================================

CREATE TABLE processes (
    process_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    host_id BIGINT NOT NULL REFERENCES hosts(host_id)
        ON DELETE CASCADE,

    pid INTEGER NOT NULL CHECK (pid > 1),

    parent_pid INTEGER CHECK (
        parent_pid IS NULL OR parent_pid >= 0
    ),

    process_name VARCHAR(256) NOT NULL,

    executable_path TEXT,

    owner_uid INTEGER NOT NULL CHECK (owner_uid >= 0),

    state process_state NOT NULL DEFAULT 'unknown',

    started_at TIMESTAMPTZ,

    last_observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(host_id, pid)
);

CREATE INDEX idx_processes_host_state
    ON processes(host_id, state);

CREATE INDEX idx_processes_name
    ON processes(process_name);

CREATE TABLE process_snapshots (
    snapshot_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    process_id BIGINT NOT NULL REFERENCES processes(process_id)
        ON DELETE CASCADE,

    captured_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    cpu_percent NUMERIC(7,3) NOT NULL
        CHECK (cpu_percent BETWEEN 0 AND 100),

    memory_kb BIGINT NOT NULL
        CHECK (memory_kb >= 0),

    thread_count INTEGER NOT NULL
        CHECK (thread_count >= 0),

    open_file_descriptors INTEGER NOT NULL
        CHECK (open_file_descriptors >= 0),

    UNIQUE(process_id, captured_at)
);

CREATE INDEX idx_process_snapshots_time
    ON process_snapshots(captured_at DESC);

CREATE INDEX idx_process_snapshots_memory
    ON process_snapshots(memory_kb DESC);

-- ================================================================
-- FILE AND DIRECTORY PERMISSIONS
-- ================================================================

CREATE TABLE filesystem_objects (
    filesystem_object_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    host_id BIGINT NOT NULL REFERENCES hosts(host_id)
        ON DELETE CASCADE,

    absolute_path TEXT NOT NULL,

    object_type VARCHAR(20) NOT NULL
        CHECK (
            object_type IN (
                'file',
                'directory',
                'symlink',
                'socket',
                'device',
                'other'
            )
        ),

    owner_uid INTEGER NOT NULL CHECK (owner_uid >= 0),

    group_gid INTEGER NOT NULL CHECK (group_gid >= 0),

    permission_mode INTEGER NOT NULL
        CHECK (permission_mode BETWEEN 0 AND 4095),

    is_sensitive BOOLEAN NOT NULL DEFAULT FALSE,

    inspected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(host_id, absolute_path)
);

CREATE INDEX idx_filesystem_sensitive
    ON filesystem_objects(host_id, is_sensitive)
    WHERE is_sensitive = TRUE;

CREATE TABLE permission_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    filesystem_object_id BIGINT NOT NULL
        REFERENCES filesystem_objects(filesystem_object_id)
        ON DELETE CASCADE,

    user_id BIGINT REFERENCES system_users(user_id),

    action permission_action NOT NULL,

    permitted BOOLEAN NOT NULL,

    reason TEXT NOT NULL,

    checked_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_permission_audit_object_time
    ON permission_audit(filesystem_object_id, checked_at DESC);

-- ================================================================
-- SYSTEMD SERVICES
-- ================================================================

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    host_id BIGINT NOT NULL REFERENCES hosts(host_id)
        ON DELETE CASCADE,

    service_name VARCHAR(128) NOT NULL,

    description TEXT,

    state service_state NOT NULL DEFAULT 'unknown',

    enabled_at_boot BOOLEAN NOT NULL DEFAULT FALSE,

    restart_count INTEGER NOT NULL DEFAULT 0
        CHECK (restart_count >= 0),

    last_started_at TIMESTAMPTZ,

    last_observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(host_id, service_name)
);

CREATE INDEX idx_services_host_state
    ON services(host_id, state);

CREATE TABLE service_dependencies (
    service_id BIGINT NOT NULL REFERENCES services(service_id)
        ON DELETE CASCADE,

    dependency_service_id BIGINT NOT NULL
        REFERENCES services(service_id)
        ON DELETE CASCADE,

    PRIMARY KEY(service_id, dependency_service_id),

    CHECK(service_id <> dependency_service_id)
);

CREATE INDEX idx_service_dependencies_reverse
    ON service_dependencies(dependency_service_id);

CREATE TABLE service_state_history (
    history_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL REFERENCES services(service_id)
        ON DELETE CASCADE,

    previous_state service_state,

    current_state service_state NOT NULL,

    changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    change_reason TEXT
);

CREATE INDEX idx_service_history
    ON service_state_history(service_id, changed_at DESC);

-- ================================================================
-- LOG EVENTS
-- ================================================================

CREATE TABLE log_events (
    log_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    host_id BIGINT NOT NULL REFERENCES hosts(host_id)
        ON DELETE CASCADE,

    service_id BIGINT REFERENCES services(service_id)
        ON DELETE SET NULL,

    event_timestamp TIMESTAMPTZ NOT NULL,

    severity log_severity NOT NULL,

    source VARCHAR(100) NOT NULL,

    message TEXT NOT NULL
        CHECK (length(message) <= 10000),

    error_code VARCHAR(100),

    trace_id VARCHAR(128)
);

CREATE INDEX idx_log_host_time
    ON log_events(host_id, event_timestamp DESC);

CREATE INDEX idx_log_severity_time
    ON log_events(severity, event_timestamp DESC)
    WHERE severity IN ('error', 'critical');

CREATE INDEX idx_log_service_time
    ON log_events(service_id, event_timestamp DESC);

-- ================================================================
-- NETWORK ENDPOINTS
-- ================================================================

CREATE TABLE network_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    host_id BIGINT NOT NULL REFERENCES hosts(host_id)
        ON DELETE CASCADE,

    endpoint_name VARCHAR(253) NOT NULL,

    ip_address INET,

    port INTEGER NOT NULL CHECK (port BETWEEN 1 AND 65535),

    protocol VARCHAR(10) NOT NULL
        CHECK (protocol IN ('tcp', 'udp')),

    endpoint_type VARCHAR(30) NOT NULL
        CHECK (
            endpoint_type IN (
                'internal_service',
                'database',
                'cache',
                'external_api',
                'listener'
            )
        ),

    is_required BOOLEAN NOT NULL DEFAULT TRUE,

    UNIQUE(host_id, endpoint_name, port, protocol)
);

CREATE INDEX idx_network_host_required
    ON network_endpoints(host_id, is_required);

CREATE TABLE network_checks (
    network_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    endpoint_id BIGINT NOT NULL
        REFERENCES network_endpoints(endpoint_id)
        ON DELETE CASCADE,

    checked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    dns_resolved BOOLEAN NOT NULL,

    tcp_reachable BOOLEAN NOT NULL,

    latency_ms NUMERIC(12,3)
        CHECK (latency_ms IS NULL OR latency_ms >= 0),

    error_message TEXT
);

CREATE INDEX idx_network_checks_recent
    ON network_checks(endpoint_id, checked_at DESC);

-- ================================================================
-- SHELL SCRIPT EXECUTION AUDIT
-- ================================================================

CREATE TABLE shell_scripts (
    script_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    host_id BIGINT NOT NULL REFERENCES hosts(host_id)
        ON DELETE CASCADE,

    script_name VARCHAR(255) NOT NULL,

    script_path TEXT NOT NULL,

    owner_uid INTEGER NOT NULL CHECK (owner_uid >= 0),

    permission_mode INTEGER NOT NULL
        CHECK (permission_mode BETWEEN 0 AND 4095),

    checksum_sha256 CHAR(64) NOT NULL
        CHECK (checksum_sha256 ~ '^[0-9a-f]{64}$'),

    is_approved BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(host_id, script_path)
);

CREATE TABLE script_executions (
    execution_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    script_id BIGINT NOT NULL REFERENCES shell_scripts(script_id)
        ON DELETE RESTRICT,

    executed_by_uid INTEGER NOT NULL CHECK (executed_by_uid >= 0),

    status execution_status NOT NULL,

    exit_code INTEGER,

    duration_ms BIGINT NOT NULL CHECK (duration_ms >= 0),

    output_excerpt TEXT,

    executed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (
        status <> 'success'
        OR exit_code = 0
    )
);

CREATE INDEX idx_script_executions_time
    ON script_executions(executed_at DESC);

-- ================================================================
-- OPERATIONAL GOVERNANCE POLICIES
-- ================================================================

CREATE TABLE operational_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    policy_name VARCHAR(150) NOT NULL UNIQUE,

    require_active_services BOOLEAN NOT NULL DEFAULT TRUE,

    require_network_connectivity BOOLEAN NOT NULL DEFAULT TRUE,

    prohibit_critical_logs BOOLEAN NOT NULL DEFAULT TRUE,

    maximum_memory_percent NUMERIC(5,2) NOT NULL
        CHECK (maximum_memory_percent BETWEEN 1 AND 100),

    maximum_failed_services INTEGER NOT NULL DEFAULT 0
        CHECK (maximum_failed_services >= 0),

    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE operational_evaluations (
    evaluation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    host_id BIGINT NOT NULL REFERENCES hosts(host_id)
        ON DELETE CASCADE,

    policy_id BIGINT NOT NULL
        REFERENCES operational_policies(policy_id),

    evaluated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    eligible BOOLEAN NOT NULL,

    passed_checks INTEGER NOT NULL DEFAULT 0
        CHECK (passed_checks >= 0),

    failed_checks INTEGER NOT NULL DEFAULT 0
        CHECK (failed_checks >= 0),

    report JSONB NOT NULL DEFAULT '{}'::JSONB
);

CREATE INDEX idx_evaluations_host_time
    ON operational_evaluations(host_id, evaluated_at DESC);

-- ================================================================
-- AUTOMATIC SERVICE STATE HISTORY
-- ================================================================

CREATE OR REPLACE FUNCTION record_service_state_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.state IS DISTINCT FROM NEW.state THEN
        INSERT INTO service_state_history (
            service_id,
            previous_state,
            current_state,
            change_reason
        )
        VALUES (
            NEW.service_id,
            OLD.state,
            NEW.state,
            'Automatic service-state audit'
        );
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_service_state_history
AFTER UPDATE OF state ON services
FOR EACH ROW
EXECUTE FUNCTION record_service_state_change();

-- ================================================================
-- VALIDATE SERVICE DEPENDENCIES
-- ================================================================

CREATE OR REPLACE FUNCTION validate_service_dependency_host()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    source_host BIGINT;
    target_host BIGINT;
BEGIN
    SELECT host_id
    INTO source_host
    FROM services
    WHERE service_id = NEW.service_id;

    SELECT host_id
    INTO target_host
    FROM services
    WHERE service_id = NEW.dependency_service_id;

    IF source_host IS NULL OR target_host IS NULL THEN
        RAISE EXCEPTION 'Referenced service does not exist';
    END IF;

    IF source_host <> target_host THEN
        RAISE EXCEPTION
            'Service dependencies must belong to the same host';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_service_dependency
BEFORE INSERT OR UPDATE ON service_dependencies
FOR EACH ROW
EXECUTE FUNCTION validate_service_dependency_host();

-- ================================================================
-- PERMISSION EVALUATION FUNCTION
-- ================================================================

CREATE OR REPLACE FUNCTION check_file_permission(
    p_filesystem_object_id BIGINT,
    p_uid INTEGER,
    p_primary_gid INTEGER,
    p_action permission_action
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    file_record filesystem_objects%ROWTYPE;
    requested_bit INTEGER;
    selected_permissions INTEGER;
BEGIN
    IF p_uid < 0 OR p_primary_gid < 0 THEN
        RAISE EXCEPTION 'Invalid user identity';
    END IF;

    SELECT *
    INTO file_record
    FROM filesystem_objects
    WHERE filesystem_object_id = p_filesystem_object_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Filesystem object not found';
    END IF;

    requested_bit := CASE p_action
        WHEN 'read' THEN 4
        WHEN 'write' THEN 2
        WHEN 'execute' THEN 1
    END;

    IF p_uid = 0 THEN
        RETURN TRUE;
    END IF;

    IF p_uid = file_record.owner_uid THEN
        selected_permissions :=
            (file_record.permission_mode / 64) % 8;

    ELSIF p_primary_gid = file_record.group_gid THEN
        selected_permissions :=
            (file_record.permission_mode / 8) % 8;

    ELSE
        selected_permissions :=
            file_record.permission_mode % 8;
    END IF;

    RETURN (selected_permissions & requested_bit) <> 0;
END;
$$;

-- ================================================================
-- PROCESS MEMORY REPORT
-- ================================================================

CREATE OR REPLACE VIEW process_memory_report AS
SELECT
    h.hostname,
    p.pid,
    p.process_name,
    p.state,
    COALESCE(latest.memory_kb, 0) AS memory_kb,
    COALESCE(latest.cpu_percent, 0) AS cpu_percent,
    latest.captured_at
FROM processes p
JOIN hosts h
    ON h.host_id = p.host_id
LEFT JOIN LATERAL (
    SELECT
        ps.memory_kb,
        ps.cpu_percent,
        ps.captured_at
    FROM process_snapshots ps
    WHERE ps.process_id = p.process_id
    ORDER BY ps.captured_at DESC
    LIMIT 1
) latest ON TRUE;

-- ================================================================
-- SERVICE HEALTH REPORT
-- ================================================================

CREATE OR REPLACE VIEW service_health_report AS
SELECT
    h.hostname,
    s.service_name,
    s.state,
    s.enabled_at_boot,
    COUNT(sd.dependency_service_id) AS dependency_count,
    COUNT(sd.dependency_service_id) FILTER (
        WHERE dependency.state = 'active'
    ) AS active_dependency_count
FROM services s
JOIN hosts h
    ON h.host_id = s.host_id
LEFT JOIN service_dependencies sd
    ON sd.service_id = s.service_id
LEFT JOIN services dependency
    ON dependency.service_id = sd.dependency_service_id
GROUP BY
    h.hostname,
    s.service_id,
    s.service_name,
    s.state,
    s.enabled_at_boot;

-- ================================================================
-- LOG AGGREGATION REPORT
-- ================================================================

CREATE OR REPLACE VIEW log_severity_report AS
SELECT
    h.hostname,
    l.severity,
    COUNT(*) AS event_count,
    MIN(l.event_timestamp) AS first_event,
    MAX(l.event_timestamp) AS last_event
FROM log_events l
JOIN hosts h
    ON h.host_id = l.host_id
GROUP BY h.hostname, l.severity;

-- ================================================================
-- NETWORK HEALTH REPORT
-- ================================================================

CREATE OR REPLACE VIEW latest_network_health AS
SELECT
    h.hostname,
    endpoint.endpoint_name,
    endpoint.port,
    endpoint.protocol,
    endpoint.is_required,
    latest.dns_resolved,
    latest.tcp_reachable,
    latest.latency_ms,
    latest.checked_at
FROM network_endpoints endpoint
JOIN hosts h
    ON h.host_id = endpoint.host_id
LEFT JOIN LATERAL (
    SELECT
        nc.dns_resolved,
        nc.tcp_reachable,
        nc.latency_ms,
        nc.checked_at
    FROM network_checks nc
    WHERE nc.endpoint_id = endpoint.endpoint_id
    ORDER BY nc.checked_at DESC
    LIMIT 1
) latest ON TRUE;

-- ================================================================
-- DEPLOYMENT ELIGIBILITY FUNCTION
-- ================================================================

CREATE OR REPLACE FUNCTION evaluate_host(
    p_host_id BIGINT,
    p_policy_id BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    host_record hosts%ROWTYPE;
    policy_record operational_policies%ROWTYPE;

    failed_services BIGINT := 0;
    inactive_services BIGINT := 0;

    critical_logs BIGINT := 0;
    unavailable_endpoints BIGINT := 0;

    latest_memory BIGINT := 0;
    memory_limit BIGINT := 0;

    passed_checks INTEGER := 0;
    failed_checks INTEGER := 0;

    eligible BOOLEAN := TRUE;

    report JSONB := '{}'::JSONB;

    evaluation_id BIGINT;
BEGIN
    -- Lock host and policy to obtain a consistent evaluation context.
    SELECT *
    INTO host_record
    FROM hosts
    WHERE host_id = p_host_id
      AND is_enabled = TRUE
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Host is missing or disabled';
    END IF;

    SELECT *
    INTO policy_record
    FROM operational_policies
    WHERE policy_id = p_policy_id
      AND is_enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Policy is missing or disabled';
    END IF;

    -- Service checks.
    SELECT
        COUNT(*) FILTER (WHERE state = 'failed'),
        COUNT(*) FILTER (WHERE state <> 'active')
    INTO failed_services, inactive_services
    FROM services
    WHERE host_id = p_host_id;

    -- Critical events are limited to the last 24 hours.
    SELECT COUNT(*)
    INTO critical_logs
    FROM log_events
    WHERE host_id = p_host_id
      AND severity = 'critical'
      AND event_timestamp >= NOW() - INTERVAL '24 hours';

    -- Evaluate the latest result for each required endpoint.
    SELECT COUNT(*)
    INTO unavailable_endpoints
    FROM network_endpoints endpoint
    LEFT JOIN LATERAL (
        SELECT
            nc.dns_resolved,
            nc.tcp_reachable,
            nc.checked_at
        FROM network_checks nc
        WHERE nc.endpoint_id = endpoint.endpoint_id
        ORDER BY nc.checked_at DESC
        LIMIT 1
    ) latest ON TRUE
    WHERE endpoint.host_id = p_host_id
      AND endpoint.is_required = TRUE
      AND (
          latest.checked_at IS NULL
          OR latest.checked_at < NOW() - INTERVAL '10 minutes'
          OR latest.dns_resolved IS DISTINCT FROM TRUE
          OR (
              endpoint.protocol = 'tcp'
              AND latest.tcp_reachable IS DISTINCT FROM TRUE
          )
      );

    -- Aggregate the most recent memory reading per process.
    SELECT COALESCE(SUM(latest.memory_kb), 0)
    INTO latest_memory
    FROM processes p
    LEFT JOIN LATERAL (
        SELECT ps.memory_kb
        FROM process_snapshots ps
        WHERE ps.process_id = p.process_id
        ORDER BY ps.captured_at DESC
        LIMIT 1
    ) latest ON TRUE
    WHERE p.host_id = p_host_id;

    memory_limit :=
        (host_record.total_memory_mb * 1024)
        * policy_record.maximum_memory_percent / 100;

    -- Individual policy checks.
    report := jsonb_build_object(
        'host', host_record.hostname,
        'policy', policy_record.policy_name,
        'failed_services', failed_services,
        'inactive_services', inactive_services,
        'critical_logs_24h', critical_logs,
        'unavailable_endpoints', unavailable_endpoints,
        'memory_used_kb', latest_memory,
        'memory_limit_kb', memory_limit
    );

    IF NOT policy_record.require_active_services
       OR (
           failed_services <= policy_record.maximum_failed_services
           AND inactive_services = 0
       )
    THEN
        passed_checks := passed_checks + 1;
    ELSE
        failed_checks := failed_checks + 1;
    END IF;

    IF latest_memory <= memory_limit THEN
        passed_checks := passed_checks + 1;
    ELSE
        failed_checks := failed_checks + 1;
    END IF;

    IF NOT policy_record.require_network_connectivity
       OR unavailable_endpoints = 0
    THEN
        passed_checks := passed_checks + 1;
    ELSE
        failed_checks := failed_checks + 1;
    END IF;

    IF NOT policy_record.prohibit_critical_logs
       OR critical_logs = 0
    THEN
        passed_checks := passed_checks + 1;
    ELSE
        failed_checks := failed_checks + 1;
    END IF;

    eligible := failed_checks = 0;

    INSERT INTO operational_evaluations (
        host_id,
        policy_id,
        eligible,
        passed_checks,
        failed_checks,
        report
    )
    VALUES (
        p_host_id,
        p_policy_id,
        eligible,
        passed_checks,
        failed_checks,
        report
    )
    RETURNING operational_evaluations.evaluation_id
    INTO evaluation_id;

    RETURN evaluation_id;
END;
$$;

-- ================================================================
-- OPERATIONAL QUERY FUNCTIONS
-- ================================================================

CREATE OR REPLACE FUNCTION get_top_memory_processes(
    p_host_id BIGINT,
    p_limit INTEGER DEFAULT 10
)
RETURNS TABLE (
    pid INTEGER,
    process_name VARCHAR,
    memory_kb BIGINT,
    cpu_percent NUMERIC
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_limit < 1 OR p_limit > 1000 THEN
        RAISE EXCEPTION 'Limit must be between 1 and 1000';
    END IF;

    RETURN QUERY
    SELECT
        p.pid,
        p.process_name,
        latest.memory_kb,
        latest.cpu_percent
    FROM processes p
    JOIN LATERAL (
        SELECT
            ps.memory_kb,
            ps.cpu_percent
        FROM process_snapshots ps
        WHERE ps.process_id = p.process_id
        ORDER BY ps.captured_at DESC
        LIMIT 1
    ) latest ON TRUE
    WHERE p.host_id = p_host_id
    ORDER BY latest.memory_kb DESC
    LIMIT p_limit;
END;
$$;

-- ================================================================
-- SAMPLE DATA
-- ================================================================

INSERT INTO hosts (
    hostname,
    environment,
    kernel_version,
    architecture,
    cpu_cores,
    total_memory_mb
)
VALUES
(
    'backend-prod-01',
    'production',
    '6.8.0',
    'x86_64',
    8,
    16384
),
(
    'backend-staging-01',
    'staging',
    '6.8.0',
    'x86_64',
    4,
    8192
);

INSERT INTO system_users (
    host_id,
    username,
    uid,
    primary_gid,
    is_system_user,
    is_privileged
)
SELECT
    host_id,
    'backend',
    1000,
    1000,
    FALSE,
    FALSE
FROM hosts
WHERE hostname IN (
    'backend-prod-01',
    'backend-staging-01'
);

INSERT INTO system_users (
    host_id,
    username,
    uid,
    primary_gid,
    is_system_user,
    is_privileged
)
SELECT
    host_id,
    'root',
    0,
    0,
    TRUE,
    TRUE
FROM hosts
WHERE hostname IN (
    'backend-prod-01',
    'backend-staging-01'
);

INSERT INTO system_groups (
    host_id,
    group_name,
    gid
)
SELECT
    host_id,
    'backend',
    1000
FROM hosts;

INSERT INTO system_groups (
    host_id,
    group_name,
    gid
)
SELECT
    host_id,
    'application',
    2000
FROM hosts;

INSERT INTO user_group_memberships (
    user_id,
    group_id
)
SELECT
    u.user_id,
    g.group_id
FROM system_users u
JOIN system_groups g
    ON g.host_id = u.host_id
WHERE u.username = 'backend'
  AND g.group_name = 'application';

-- ================================================================
-- PROCESS SAMPLE DATA
-- ================================================================

INSERT INTO processes (
    host_id,
    pid,
    parent_pid,
    process_name,
    executable_path,
    owner_uid,
    state
)
SELECT
    h.host_id,
    p.pid,
    p.parent_pid,
    p.process_name,
    p.executable_path,
    1000,
    p.state
FROM hosts h
CROSS JOIN (
    VALUES
        (101, 1, 'nginx', '/usr/sbin/nginx', 'sleeping'::process_state),
        (202, 1, 'postgres', '/usr/lib/postgresql/postgres', 'sleeping'::process_state),
        (303, 202, 'postgres-worker', '/usr/lib/postgresql/postgres', 'running'::process_state)
) AS p(pid, parent_pid, process_name, executable_path, state)
WHERE h.hostname = 'backend-prod-01';

INSERT INTO process_snapshots (
    process_id,
    captured_at,
    cpu_percent,
    memory_kb,
    thread_count,
    open_file_descriptors
)
SELECT
    p.process_id,
    NOW(),
    sample.cpu,
    sample.memory,
    sample.threads,
    sample.fds
FROM processes p
JOIN (
    VALUES
        (101, 1.5::NUMERIC, 85000::BIGINT, 12, 24),
        (202, 4.2::NUMERIC, 320000::BIGINT, 32, 38),
        (303, 2.1::NUMERIC, 95000::BIGINT, 8, 16)
) AS sample(pid, cpu, memory, threads, fds)
    ON sample.pid = p.pid;

-- ================================================================
-- SERVICE SAMPLE DATA
-- ================================================================

INSERT INTO services (
    host_id,
    service_name,
    description,
    state,
    enabled_at_boot
)
SELECT
    host_id,
    sample.service_name,
    sample.description,
    sample.state,
    TRUE
FROM hosts h
CROSS JOIN (
    VALUES
        ('postgresql', 'PostgreSQL database', 'active'::service_state),
        ('nginx', 'HTTP reverse proxy', 'active'::service_state),
        ('backend-api', 'Backend application', 'active'::service_state),
        ('redis', 'Caching service', 'failed'::service_state)
) AS sample(service_name, description, state)
WHERE h.hostname = 'backend-prod-01';

INSERT INTO service_dependencies (
    service_id,
    dependency_service_id
)
SELECT
    application.service_id,
    dependency.service_id
FROM services application
JOIN services dependency
    ON dependency.host_id = application.host_id
WHERE application.service_name = 'backend-api'
  AND dependency.service_name IN ('postgresql', 'nginx');

-- ================================================================
-- FILE PERMISSION SAMPLE DATA
-- ================================================================

INSERT INTO filesystem_objects (
    host_id,
    absolute_path,
    object_type,
    owner_uid,
    group_gid,
    permission_mode,
    is_sensitive
)
SELECT
    host_id,
    sample.path,
    'file',
    1000,
    2000,
    sample.mode,
    TRUE
FROM hosts h
CROSS JOIN (
    VALUES
        ('/etc/backend/application.conf', 0640),
        ('/etc/backend/database.conf', 0600),
        ('/etc/backend/world-readable.conf', 0644),
        ('/etc/backend/world-writable.conf', 0666)
) AS sample(path, mode)
WHERE h.hostname = 'backend-prod-01';

-- ================================================================
-- LOG SAMPLE DATA
-- ================================================================

INSERT INTO log_events (
    host_id,
    service_id,
    event_timestamp,
    severity,
    source,
    message,
    error_code
)
SELECT
    h.host_id,
    s.service_id,
    NOW(),
    sample.severity,
    sample.source,
    sample.message,
    sample.error_code
FROM hosts h
JOIN services s
    ON s.host_id = h.host_id
CROSS JOIN (
    VALUES
        (
            'info'::log_severity,
            'backend-api',
            'Application started successfully.',
            NULL::VARCHAR
        ),
        (
            'warning'::log_severity,
            'backend-api',
            'Connection pool nearing capacity.',
            'POOL_WARNING'
        ),
        (
            'critical'::log_severity,
            'redis',
            'Cache service unavailable.',
            'CACHE_DOWN'
        )
) AS sample(severity, source, message, error_code)
WHERE h.hostname = 'backend-prod-01'
  AND s.service_name = sample.source;

-- ================================================================
-- NETWORK SAMPLE DATA
-- ================================================================

INSERT INTO network_endpoints (
    host_id,
    endpoint_name,
    ip_address,
    port,
    protocol,
    endpoint_type,
    is_required
)
SELECT
    host_id,
    sample.endpoint_name,
    sample.ip_address::INET,
    sample.port,
    'tcp',
    sample.endpoint_type,
    TRUE
FROM hosts h
CROSS JOIN (
    VALUES
        (
            'database.internal',
            '10.10.0.20',
            5432,
            'database'
        ),
        (
            'cache.internal',
            '10.10.0.21',
            6379,
            'cache'
        ),
        (
            'api.internal',
            '10.10.0.22',
            8080,
            'internal_service'
        )
) AS sample(endpoint_name, ip_address, port, endpoint_type)
WHERE h.hostname = 'backend-prod-01';

INSERT INTO network_checks (
    endpoint_id,
    checked_at,
    dns_resolved,
    tcp_reachable,
    latency_ms,
    error_message
)
SELECT
    endpoint_id,
    NOW(),
    TRUE,
    endpoint_name <> 'cache.internal',
    CASE
        WHEN endpoint_name = 'cache.internal' THEN NULL
        ELSE 2.45
    END,
    CASE
        WHEN endpoint_name = 'cache.internal'
            THEN 'Connection refused'
        ELSE NULL
    END
FROM network_endpoints
WHERE endpoint_name IN (
    'database.internal',
    'cache.internal',
    'api.internal'
);

-- ================================================================
-- SHELL SCRIPT SAMPLE DATA
-- ================================================================

INSERT INTO shell_scripts (
    host_id,
    script_name,
    script_path,
    owner_uid,
    permission_mode,
    checksum_sha256,
    is_approved
)
SELECT
    host_id,
    'backend-health-check',
    '/opt/backend/health-check.sh',
    1000,
    0700,
    repeat('a', 64),
    TRUE
FROM hosts
WHERE hostname = 'backend-prod-01';

INSERT INTO script_executions (
    script_id,
    executed_by_uid,
    status,
    exit_code,
    duration_ms,
    output_excerpt
)
SELECT
    script_id,
    1000,
    'success',
    0,
    125,
    'Service active; filesystem healthy.'
FROM shell_scripts
WHERE script_name = 'backend-health-check';

-- ================================================================
-- POLICY SAMPLE DATA
-- ================================================================

INSERT INTO operational_policies (
    policy_name,
    require_active_services,
    require_network_connectivity,
    prohibit_critical_logs,
    maximum_memory_percent,
    maximum_failed_services
)
VALUES
(
    'production-strict',
    TRUE,
    TRUE,
    TRUE,
    85.00,
    0
),
(
    'staging-permissive',
    FALSE,
    TRUE,
    FALSE,
    95.00,
    5
);

-- ================================================================
-- TRANSACTIONAL EXAMPLE: SERVICE STATE CHANGE
-- ================================================================

SAVEPOINT before_service_recovery;

UPDATE services
SET
    state = 'active',
    last_observed_at = NOW()
WHERE service_name = 'redis'
  AND host_id = (
      SELECT host_id
      FROM hosts
      WHERE hostname = 'backend-prod-01'
  );

-- The trigger records the state transition automatically.

RELEASE SAVEPOINT before_service_recovery;

COMMIT;

-- ================================================================
-- RETRIEVAL: HOST INVENTORY
-- ================================================================

SELECT
    hostname,
    environment,
    kernel_version,
    cpu_cores,
    total_memory_mb,
    last_seen_at
FROM linux_ops.hosts
ORDER BY environment, hostname;

-- ================================================================
-- RETRIEVAL: PROCESS MEMORY
-- ================================================================

SELECT *
FROM linux_ops.process_memory_report
WHERE hostname = 'backend-prod-01'
ORDER BY memory_kb DESC;

-- ================================================================
-- TOP PROCESS QUERY
-- ================================================================

SELECT *
FROM linux_ops.get_top_memory_processes(
    (
        SELECT host_id
        FROM linux_ops.hosts
        WHERE hostname = 'backend-prod-01'
    ),
    5
);

-- ================================================================
-- AGGREGATION: PROCESS MEMORY BY HOST
-- ================================================================

SELECT
    h.hostname,
    COUNT(p.process_id) AS process_count,
    COALESCE(SUM(latest.memory_kb), 0) AS total_memory_kb,
    ROUND(
        COALESCE(AVG(latest.cpu_percent), 0),
        2
    ) AS average_cpu_percent
FROM linux_ops.hosts h
LEFT JOIN linux_ops.processes p
    ON p.host_id = h.host_id
LEFT JOIN LATERAL (
    SELECT
        ps.memory_kb,
        ps.cpu_percent
    FROM linux_ops.process_snapshots ps
    WHERE ps.process_id = p.process_id
    ORDER BY ps.captured_at DESC
    LIMIT 1
) latest ON TRUE
GROUP BY h.hostname
ORDER BY total_memory_kb DESC;

-- ================================================================
-- VALIDATION: WORLD-WRITABLE SENSITIVE FILES
-- ================================================================

SELECT
    h.hostname,
    f.absolute_path,
    f.owner_uid,
    f.group_gid,
    f.permission_mode,
    to_char(f.permission_mode, 'FM0000') AS stored_mode
FROM linux_ops.filesystem_objects f
JOIN linux_ops.hosts h
    ON h.host_id = f.host_id
WHERE f.is_sensitive
  AND (f.permission_mode % 8) >= 2
ORDER BY h.hostname, f.absolute_path;

-- ================================================================
-- VALIDATION: FILE ACCESS DECISION
-- ================================================================

SELECT
    absolute_path,
    linux_ops.check_file_permission(
        filesystem_object_id,
        1000,
        2000,
        'read'
    ) AS backend_can_read,
    linux_ops.check_file_permission(
        filesystem_object_id,
        1000,
        2000,
        'write'
    ) AS backend_can_write,
    linux_ops.check_file_permission(
        filesystem_object_id,
        2001,
        3000,
        'write'
    ) AS unrelated_user_can_write
FROM linux_ops.filesystem_objects
WHERE absolute_path LIKE '/etc/backend/%';

-- ================================================================
-- SERVICE HEALTH RETRIEVAL
-- ================================================================

SELECT *
FROM linux_ops.service_health_report
ORDER BY hostname, service_name;

-- ================================================================
-- LOG AGGREGATION
-- ================================================================

SELECT *
FROM linux_ops.log_severity_report
ORDER BY hostname, severity;

-- ================================================================
-- CRITICAL LOG SEARCH
-- ================================================================

SELECT
    h.hostname,
    s.service_name,
    l.event_timestamp,
    l.source,
    l.message,
    l.error_code
FROM linux_ops.log_events l
JOIN linux_ops.hosts h
    ON h.host_id = l.host_id
LEFT JOIN linux_ops.services s
    ON s.service_id = l.service_id
WHERE l.severity IN ('error', 'critical')
  AND l.event_timestamp >= NOW() - INTERVAL '24 hours'
ORDER BY l.event_timestamp DESC;

-- ================================================================
-- NETWORK CONNECTIVITY REPORT
-- ================================================================

SELECT *
FROM linux_ops.latest_network_health
ORDER BY hostname, endpoint_name;

-- ================================================================
-- SHELL SCRIPT AUDIT
-- ================================================================

SELECT
    s.script_name,
    s.script_path,
    s.permission_mode,
    s.is_approved,
    COUNT(e.execution_id) AS execution_count,
    COUNT(*) FILTER (
        WHERE e.status = 'failed'
    ) AS failed_executions
FROM linux_ops.shell_scripts s
LEFT JOIN linux_ops.script_executions e
    ON e.script_id = s.script_id
GROUP BY
    s.script_id,
    s.script_name,
    s.script_path,
    s.permission_mode,
    s.is_approved
ORDER BY s.script_name;

-- ================================================================
-- WORKFLOW: EVALUATE PRODUCTION HOST
-- ================================================================

SELECT linux_ops.evaluate_host(
    (
        SELECT host_id
        FROM linux_ops.hosts
        WHERE hostname = 'backend-prod-01'
    ),
    (
        SELECT policy_id
        FROM linux_ops.operational_policies
        WHERE policy_name = 'production-strict'
    )
) AS evaluation_id;

-- ================================================================
-- WORKFLOW: EVALUATE STAGING HOST
-- ================================================================

SELECT linux_ops.evaluate_host(
    (
        SELECT host_id
        FROM linux_ops.hosts
        WHERE hostname = 'backend-staging-01'
    ),
    (
        SELECT policy_id
        FROM linux_ops.operational_policies
        WHERE policy_name = 'staging-permissive'
    )
) AS evaluation_id;

-- ================================================================
-- FINAL ELIGIBILITY REPORT
-- ================================================================

SELECT
    h.hostname,
    p.policy_name,
    e.evaluated_at,
    e.eligible,
    e.passed_checks,
    e.failed_checks,
    e.report
FROM linux_ops.operational_evaluations e
JOIN linux_ops.hosts h
    ON h.host_id = e.host_id
JOIN linux_ops.operational_policies p
    ON p.policy_id = e.policy_id
ORDER BY e.evaluated_at DESC;

-- ================================================================
-- VALIDATION: DEPENDENCY AVAILABILITY
-- ================================================================

SELECT
    application.service_name AS application,
    dependency.service_name AS dependency,
    dependency.state AS dependency_state,
    dependency.state = 'active' AS dependency_available
FROM linux_ops.service_dependencies sd
JOIN linux_ops.services application
    ON application.service_id = sd.service_id
JOIN linux_ops.services dependency
    ON dependency.service_id = sd.dependency_service_id
ORDER BY application.service_name;

-- ================================================================
-- VALIDATION: FAILED NETWORK CHECKS
-- ================================================================

SELECT
    h.hostname,
    e.endpoint_name,
    e.port,
    nc.checked_at,
    nc.dns_resolved,
    nc.tcp_reachable,
    nc.error_message
FROM linux_ops.network_checks nc
JOIN linux_ops.network_endpoints e
    ON e.endpoint_id = nc.endpoint_id
JOIN linux_ops.hosts h
    ON h.host_id = e.host_id
WHERE NOT nc.dns_resolved
   OR NOT nc.tcp_reachable
ORDER BY nc.checked_at DESC;

-- ================================================================
-- PERFORMANCE: EXPLAIN ANALYZE
-- ================================================================

EXPLAIN (ANALYZE, BUFFERS)
SELECT
    service_id,
    event_timestamp,
    severity,
    message
FROM linux_ops.log_events
WHERE severity IN ('error', 'critical')
  AND event_timestamp >= NOW() - INTERVAL '24 hours'
ORDER BY event_timestamp DESC;

-- ================================================================
-- TRANSACTIONAL EXAMPLE: ROLLBACK
-- ================================================================

BEGIN;

UPDATE linux_ops.services
SET state = 'failed'
WHERE service_name = 'backend-api'
  AND host_id = (
      SELECT host_id
      FROM linux_ops.hosts
      WHERE hostname = 'backend-prod-01'
  );

-- Demonstrates rollback of an operational state change.
ROLLBACK;

-- ================================================================
-- OPERATIONAL NOTES
-- ================================================================

COMMENT ON TABLE linux_ops.processes IS
'Current process inventory. PID is unique within a host, not globally.';

COMMENT ON TABLE linux_ops.process_snapshots IS
'Time-series resource measurements for Linux processes.';

COMMENT ON TABLE linux_ops.filesystem_objects IS
'Filesystem ownership and Unix permission-mode inventory.';

COMMENT ON TABLE linux_ops.services IS
'Systemd service inventory and observed state.';

COMMENT ON TABLE linux_ops.service_dependencies IS
'Service dependency relationships within a single Linux host.';

COMMENT ON TABLE linux_ops.log_events IS
'Structured operational logs with severity and event timestamps.';

COMMENT ON TABLE linux_ops.network_checks IS
'Historical DNS and TCP connectivity measurements.';

COMMENT ON TABLE linux_ops.operational_evaluations IS
'Persisted operational-policy decisions and supporting JSON reports.';

COMMENT ON FUNCTION linux_ops.evaluate_host(BIGINT, BIGINT) IS
'Evaluates host readiness against operational service, memory, network and log policies.';

COMMENT ON FUNCTION linux_ops.check_file_permission(
    BIGINT, INTEGER, INTEGER, linux_ops.permission_action
) IS
'Evaluates owner, primary-group and other permission bits. Supplementary groups are not included in this simplified SQL function.';
