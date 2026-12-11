/*
 * NGINX AND REVERSE PROXY ENGINEERING
 * PostgreSQL 14+
 *
 * Models:
 * - Proxy environments
 * - Virtual hosts
 * - Listener configuration
 * - TLS termination
 * - Upstream pools
 * - Backend servers
 * - Load balancing
 * - Health checks
 * - Routing rules
 * - Requests and routing decisions
 * - Static file mappings
 * - Operational metrics
 * - Configuration versions
 * - Configuration validation
 *
 * Run:
 * psql -v ON_ERROR_STOP=1 -f reverse_proxy.sql
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS proxy_platform;

SET search_path TO proxy_platform, public;

CREATE TYPE protocol_type AS ENUM (
    'HTTP',
    'HTTPS'
);

CREATE TYPE balancing_algorithm AS ENUM (
    'ROUND_ROBIN',
    'LEAST_CONNECTIONS',
    'WEIGHTED'
);

CREATE TYPE backend_status AS ENUM (
    'HEALTHY',
    'UNHEALTHY',
    'DRAINING',
    'DISABLED'
);

CREATE TYPE route_type AS ENUM (
    'API',
    'STATIC',
    'HEALTH'
);

CREATE TYPE request_status AS ENUM (
    'ACCEPTED',
    'REJECTED',
    'FORWARDED',
    'FAILED',
    'COMPLETED'
);

CREATE TYPE tls_version AS ENUM (
    'TLS_1_2',
    'TLS_1_3'
);

CREATE TABLE environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    environment_name VARCHAR(80) NOT NULL UNIQUE,
    description TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE proxy_instances (
    proxy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),
    instance_name VARCHAR(100) NOT NULL,
    listen_host INET NOT NULL DEFAULT '0.0.0.0',
    listen_port INTEGER NOT NULL,
    worker_processes INTEGER NOT NULL DEFAULT 4,
    worker_connections INTEGER NOT NULL DEFAULT 1024,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_listen_port
        CHECK (listen_port BETWEEN 1 AND 65535),

    CONSTRAINT valid_worker_processes
        CHECK (worker_processes BETWEEN 1 AND 256),

    CONSTRAINT valid_worker_connections
        CHECK (worker_connections BETWEEN 1 AND 1000000),

    CONSTRAINT unique_proxy_instance
        UNIQUE (environment_id, instance_name),

    CONSTRAINT unique_listener
        UNIQUE (environment_id, listen_host, listen_port)
);

CREATE TABLE tls_profiles (
    tls_profile_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    profile_name VARCHAR(100) NOT NULL UNIQUE,
    minimum_version tls_version NOT NULL DEFAULT 'TLS_1_2',
    certificate_path TEXT NOT NULL,
    private_key_path TEXT NOT NULL,
    redirect_http BOOLEAN NOT NULL DEFAULT TRUE,
    certificate_validation BOOLEAN NOT NULL DEFAULT TRUE,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT certificate_path_not_empty
        CHECK (length(trim(certificate_path)) > 0),

    CONSTRAINT private_key_path_not_empty
        CHECK (length(trim(private_key_path)) > 0)
);

CREATE TABLE virtual_hosts (
    virtual_host_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    proxy_id BIGINT NOT NULL REFERENCES proxy_instances(proxy_id),
    hostname VARCHAR(253) NOT NULL,
    tls_profile_id BIGINT REFERENCES tls_profiles(tls_profile_id),
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_hostname
        CHECK (
            hostname ~
            '^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?$'
        ),

    CONSTRAINT unique_virtual_host
        UNIQUE (proxy_id, hostname)
);

CREATE TABLE upstream_pools (
    pool_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),
    pool_name VARCHAR(100) NOT NULL,
    algorithm balancing_algorithm NOT NULL DEFAULT 'ROUND_ROBIN',
    maximum_connections INTEGER NOT NULL DEFAULT 1000,
    connect_timeout_ms INTEGER NOT NULL DEFAULT 3000,
    read_timeout_ms INTEGER NOT NULL DEFAULT 5000,
    failure_threshold INTEGER NOT NULL DEFAULT 3,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_pool_limits
        CHECK (
            maximum_connections > 0
            AND connect_timeout_ms BETWEEN 100 AND 120000
            AND read_timeout_ms BETWEEN 100 AND 300000
            AND failure_threshold BETWEEN 1 AND 100
        ),

    CONSTRAINT unique_pool
        UNIQUE (environment_id, pool_name)
);

CREATE TABLE backend_servers (
    backend_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pool_id BIGINT NOT NULL REFERENCES upstream_pools(pool_id),
    backend_name VARCHAR(100) NOT NULL,
    backend_host VARCHAR(253) NOT NULL,
    backend_port INTEGER NOT NULL,
    protocol protocol_type NOT NULL DEFAULT 'HTTP',
    weight INTEGER NOT NULL DEFAULT 1,
    status backend_status NOT NULL DEFAULT 'HEALTHY',
    active_connections INTEGER NOT NULL DEFAULT 0,
    maximum_connections INTEGER NOT NULL DEFAULT 500,
    total_requests BIGINT NOT NULL DEFAULT 0,
    total_failures BIGINT NOT NULL DEFAULT 0,
    consecutive_failures INTEGER NOT NULL DEFAULT 0,
    last_health_check TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_backend_port
        CHECK (backend_port BETWEEN 1 AND 65535),

    CONSTRAINT valid_backend_weight
        CHECK (weight BETWEEN 1 AND 100),

    CONSTRAINT valid_backend_connections
        CHECK (
            active_connections >= 0
            AND maximum_connections > 0
            AND active_connections <= maximum_connections
        ),

    CONSTRAINT valid_backend_counters
        CHECK (
            total_requests >= 0
            AND total_failures >= 0
            AND consecutive_failures >= 0
        ),

    CONSTRAINT unique_backend
        UNIQUE (pool_id, backend_name),

    CONSTRAINT unique_backend_endpoint
        UNIQUE (pool_id, backend_host, backend_port)
);

CREATE TABLE routing_rules (
    route_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    virtual_host_id BIGINT NOT NULL
        REFERENCES virtual_hosts(virtual_host_id),
    pool_id BIGINT REFERENCES upstream_pools(pool_id),
    route_prefix VARCHAR(2048) NOT NULL,
    route_kind route_type NOT NULL,
    destination TEXT NOT NULL,
    priority INTEGER NOT NULL DEFAULT 100,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_route_prefix
        CHECK (
            left(route_prefix, 1) = '/'
            AND position('..' IN route_prefix) = 0
        ),

    CONSTRAINT valid_route_destination
        CHECK (length(trim(destination)) > 0),

    CONSTRAINT api_requires_pool
        CHECK (
            route_kind <> 'API'
            OR pool_id IS NOT NULL
        ),

    CONSTRAINT static_requires_no_pool
        CHECK (
            route_kind <> 'STATIC'
            OR pool_id IS NULL
        ),

    CONSTRAINT unique_route
        UNIQUE (virtual_host_id, route_prefix)
);

CREATE TABLE static_resources (
    static_resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    route_id BIGINT NOT NULL REFERENCES routing_rules(route_id),
    url_prefix VARCHAR(2048) NOT NULL,
    filesystem_root TEXT NOT NULL,
    cache_seconds INTEGER NOT NULL DEFAULT 300,
    directory_listing BOOLEAN NOT NULL DEFAULT FALSE,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_cache_duration
        CHECK (cache_seconds BETWEEN 0 AND 31536000),

    CONSTRAINT filesystem_root_not_empty
        CHECK (length(trim(filesystem_root)) > 0)
);

CREATE TABLE health_check_policies (
    health_policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pool_id BIGINT NOT NULL UNIQUE
        REFERENCES upstream_pools(pool_id),
    health_path VARCHAR(2048) NOT NULL DEFAULT '/health',
    interval_seconds INTEGER NOT NULL DEFAULT 10,
    timeout_ms INTEGER NOT NULL DEFAULT 3000,
    healthy_threshold INTEGER NOT NULL DEFAULT 2,
    unhealthy_threshold INTEGER NOT NULL DEFAULT 3,
    expected_status INTEGER NOT NULL DEFAULT 200,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_health_settings
        CHECK (
            left(health_path, 1) = '/'
            AND interval_seconds BETWEEN 1 AND 3600
            AND timeout_ms BETWEEN 100 AND 120000
            AND healthy_threshold BETWEEN 1 AND 100
            AND unhealthy_threshold BETWEEN 1 AND 100
            AND expected_status BETWEEN 100 AND 599
        )
);

CREATE TABLE health_check_results (
    health_result_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    backend_id BIGINT NOT NULL
        REFERENCES backend_servers(backend_id),
    checked_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    success BOOLEAN NOT NULL,
    response_time_ms INTEGER,
    http_status INTEGER,
    error_message TEXT,

    CONSTRAINT valid_health_result
        CHECK (
            (response_time_ms IS NULL OR response_time_ms >= 0)
            AND (http_status IS NULL OR http_status BETWEEN 100 AND 599)
        )
);

CREATE TABLE proxy_requests (
    request_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    proxy_id BIGINT NOT NULL REFERENCES proxy_instances(proxy_id),
    virtual_host_id BIGINT REFERENCES virtual_hosts(virtual_host_id),
    route_id BIGINT REFERENCES routing_rules(route_id),
    backend_id BIGINT REFERENCES backend_servers(backend_id),
    request_method VARCHAR(10) NOT NULL,
    request_path VARCHAR(2048) NOT NULL,
    client_ip INET,
    protocol protocol_type NOT NULL,
    status request_status NOT NULL DEFAULT 'ACCEPTED',
    response_status INTEGER,
    response_time_ms INTEGER,
    request_bytes BIGINT NOT NULL DEFAULT 0,
    response_bytes BIGINT NOT NULL DEFAULT 0,
    failure_reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_request_method
        CHECK (
            request_method IN (
                'GET', 'HEAD', 'POST', 'PUT',
                'PATCH', 'DELETE', 'OPTIONS'
            )
        ),

    CONSTRAINT valid_request_path
        CHECK (left(request_path, 1) = '/'),

    CONSTRAINT valid_request_metrics
        CHECK (
            request_bytes >= 0
            AND response_bytes >= 0
            AND (response_time_ms IS NULL OR response_time_ms >= 0)
            AND (
                response_status IS NULL
                OR response_status BETWEEN 100 AND 599
            )
        )
);

CREATE TABLE backend_metrics (
    metric_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    backend_id BIGINT NOT NULL
        REFERENCES backend_servers(backend_id),
    recorded_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    active_connections INTEGER NOT NULL,
    requests_per_second NUMERIC(12, 3) NOT NULL DEFAULT 0,
    average_latency_ms NUMERIC(12, 3),
    error_rate NUMERIC(8, 5),

    CONSTRAINT valid_backend_metrics
        CHECK (
            active_connections >= 0
            AND requests_per_second >= 0
            AND (average_latency_ms IS NULL OR average_latency_ms >= 0)
            AND (
                error_rate IS NULL
                OR error_rate BETWEEN 0 AND 1
            )
        )
);

CREATE TABLE configuration_versions (
    configuration_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    proxy_id BIGINT NOT NULL REFERENCES proxy_instances(proxy_id),
    version_number INTEGER NOT NULL,
    configuration_text TEXT NOT NULL,
    checksum VARCHAR(128) NOT NULL,
    validated BOOLEAN NOT NULL DEFAULT FALSE,
    activated BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_configuration_version
        CHECK (version_number > 0),

    CONSTRAINT unique_configuration_version
        UNIQUE (proxy_id, version_number)
);

CREATE TABLE configuration_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    configuration_id BIGINT NOT NULL
        REFERENCES configuration_versions(configuration_id),
    event_type VARCHAR(40) NOT NULL,
    event_message TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Indexes support frequent proxy routing and operational queries.

CREATE INDEX idx_virtual_hosts_hostname
    ON virtual_hosts(hostname);

CREATE INDEX idx_routes_lookup
    ON routing_rules(virtual_host_id, enabled, priority, route_prefix);

CREATE INDEX idx_backend_pool_health
    ON backend_servers(pool_id, status)
    WHERE status = 'HEALTHY';

CREATE INDEX idx_backend_health_history
    ON health_check_results(backend_id, checked_at DESC);

CREATE INDEX idx_requests_created
    ON proxy_requests(created_at DESC);

CREATE INDEX idx_requests_status
    ON proxy_requests(status, created_at DESC);

CREATE INDEX idx_requests_backend
    ON proxy_requests(backend_id, created_at DESC);

CREATE INDEX idx_metrics_backend_time
    ON backend_metrics(backend_id, recorded_at DESC);

CREATE INDEX idx_configuration_active
    ON configuration_versions(proxy_id, activated);

-- A pool must contain at least one backend before activation.

CREATE OR REPLACE FUNCTION validate_pool_activation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.enabled = TRUE AND NOT EXISTS (
        SELECT 1
        FROM backend_servers
        WHERE pool_id = NEW.pool_id
          AND status = 'HEALTHY'
    ) THEN
        RAISE EXCEPTION
            'Cannot activate pool % without a healthy backend',
            NEW.pool_name;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_pool_activation
BEFORE INSERT OR UPDATE OF enabled
ON upstream_pools
FOR EACH ROW
EXECUTE FUNCTION validate_pool_activation();

-- Health results update backend health counters.
-- Recovery requires consecutive successful checks.

CREATE OR REPLACE FUNCTION process_health_result()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_threshold INTEGER;
    v_recovery_threshold INTEGER;
    v_pool_id BIGINT;
    v_failures INTEGER;
    v_successes INTEGER;
BEGIN
    SELECT pool_id
    INTO v_pool_id
    FROM backend_servers
    WHERE backend_id = NEW.backend_id
    FOR UPDATE;

    SELECT failure_threshold
    INTO v_threshold
    FROM upstream_pools
    WHERE pool_id = v_pool_id;

    SELECT unhealthy_threshold, healthy_threshold
    INTO v_threshold, v_recovery_threshold
    FROM health_check_policies
    WHERE pool_id = v_pool_id;

    IF NOT FOUND THEN
        v_threshold := 3;
        v_recovery_threshold := 2;
    END IF;

    SELECT COUNT(*)
    INTO v_failures
    FROM (
        SELECT success
        FROM health_check_results
        WHERE backend_id = NEW.backend_id
        ORDER BY checked_at DESC, health_result_id DESC
        LIMIT v_threshold
    ) recent
    WHERE success = FALSE;

    SELECT COUNT(*)
    INTO v_successes
    FROM (
        SELECT success
        FROM health_check_results
        WHERE backend_id = NEW.backend_id
        ORDER BY checked_at DESC, health_result_id DESC
        LIMIT v_recovery_threshold
    ) recent
    WHERE success = TRUE;

    UPDATE backend_servers
    SET
        last_health_check = NEW.checked_at,
        consecutive_failures = CASE
            WHEN NEW.success THEN 0
            ELSE consecutive_failures + 1
        END,
        status = CASE
            WHEN status IN ('DISABLED', 'DRAINING')
                THEN status
            WHEN v_failures >= v_threshold
                THEN 'UNHEALTHY'::backend_status
            WHEN v_successes >= v_recovery_threshold
                THEN 'HEALTHY'::backend_status
            ELSE status
        END
    WHERE backend_id = NEW.backend_id;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_process_health_result
AFTER INSERT
ON health_check_results
FOR EACH ROW
EXECUTE FUNCTION process_health_result();

-- A completed request with an upstream failure updates backend statistics.

CREATE OR REPLACE FUNCTION update_backend_request_metrics()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.backend_id IS NOT NULL
       AND NEW.status IN ('COMPLETED', 'FAILED') THEN

        UPDATE backend_servers
        SET
            total_requests = total_requests + 1,
            total_failures = total_failures +
                CASE WHEN NEW.status = 'FAILED' THEN 1 ELSE 0 END
        WHERE backend_id = NEW.backend_id;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_request_metrics
AFTER INSERT
ON proxy_requests
FOR EACH ROW
EXECUTE FUNCTION update_backend_request_metrics();

-- Validate route and upstream environment consistency.

CREATE OR REPLACE FUNCTION validate_route_pool_environment()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_host_environment BIGINT;
    v_pool_environment BIGINT;
BEGIN
    IF NEW.pool_id IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT p.environment_id
    INTO v_host_environment
    FROM virtual_hosts vh
    JOIN proxy_instances p ON p.proxy_id = vh.proxy_id
    WHERE vh.virtual_host_id = NEW.virtual_host_id;

    SELECT environment_id
    INTO v_pool_environment
    FROM upstream_pools
    WHERE pool_id = NEW.pool_id;

    IF v_host_environment IS DISTINCT FROM v_pool_environment THEN
        RAISE EXCEPTION
            'Virtual host and upstream pool must belong to the same environment';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_route_pool_environment
BEFORE INSERT OR UPDATE OF pool_id, virtual_host_id
ON routing_rules
FOR EACH ROW
EXECUTE FUNCTION validate_route_pool_environment();

-- Select the best available backend for a pool.
-- This function uses database locking to avoid concurrent over-allocation.

CREATE OR REPLACE FUNCTION select_backend(
    p_pool_id BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_backend_id BIGINT;
    v_algorithm balancing_algorithm;
BEGIN
    SELECT algorithm
    INTO v_algorithm
    FROM upstream_pools
    WHERE pool_id = p_pool_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Upstream pool is unavailable';
    END IF;

    SELECT backend_id
    INTO v_backend_id
    FROM backend_servers
    WHERE pool_id = p_pool_id
      AND status = 'HEALTHY'
      AND active_connections < maximum_connections
    ORDER BY
        CASE
            WHEN v_algorithm = 'LEAST_CONNECTIONS'
            THEN active_connections
            ELSE 0
        END ASC,
        CASE
            WHEN v_algorithm = 'WEIGHTED'
            THEN -weight
            ELSE 0
        END ASC,
        total_requests ASC,
        backend_id
    FOR UPDATE SKIP LOCKED
    LIMIT 1;

    IF v_backend_id IS NULL THEN
        RAISE EXCEPTION 'No available backend';
    END IF;

    UPDATE backend_servers
    SET
        active_connections = active_connections + 1,
        total_requests = total_requests + 1
    WHERE backend_id = v_backend_id;

    RETURN v_backend_id;
END;
$$;

-- Complete a proxied request and release its backend connection.

CREATE OR REPLACE PROCEDURE complete_proxy_request(
    p_request_id BIGINT,
    p_response_status INTEGER,
    p_response_time INTEGER,
    p_response_bytes BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_backend_id BIGINT;
BEGIN
    SELECT backend_id
    INTO v_backend_id
    FROM proxy_requests
    WHERE request_id = p_request_id
      AND status = 'FORWARDED'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Request does not exist or is not in FORWARDED state';
    END IF;

    UPDATE proxy_requests
    SET
        status = CASE
            WHEN p_response_status < 500
                THEN 'COMPLETED'::request_status
            ELSE 'FAILED'::request_status
        END,
        response_status = p_response_status,
        response_time_ms = p_response_time,
        response_bytes = p_response_bytes
    WHERE request_id = p_request_id;

    IF v_backend_id IS NOT NULL THEN
        UPDATE backend_servers
        SET active_connections =
            GREATEST(0, active_connections - 1)
        WHERE backend_id = v_backend_id;
    END IF;
END;
$$;

-- Determine whether a virtual host route can use an active pool.

CREATE OR REPLACE FUNCTION evaluate_route(
    p_virtual_host_id BIGINT,
    p_request_path TEXT
)
RETURNS TABLE (
    matched_route_id BIGINT,
    matched_route_type route_type,
    eligible BOOLEAN,
    explanation TEXT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_route routing_rules%ROWTYPE;
    v_healthy_count BIGINT;
BEGIN
    IF p_request_path IS NULL
       OR left(p_request_path, 1) <> '/'
       OR position('..' IN p_request_path) > 0 THEN

        RETURN QUERY SELECT
            NULL::BIGINT,
            NULL::route_type,
            FALSE,
            'Invalid or unsafe request path';

        RETURN;
    END IF;

    SELECT *
    INTO v_route
    FROM routing_rules
    WHERE virtual_host_id = p_virtual_host_id
      AND enabled = TRUE
      AND p_request_path LIKE route_prefix || '%'
    ORDER BY
        length(route_prefix) DESC,
        priority ASC
    LIMIT 1;

    IF NOT FOUND THEN
        RETURN QUERY SELECT
            NULL::BIGINT,
            NULL::route_type,
            FALSE,
            'No matching route';

        RETURN;
    END IF;

    IF v_route.route_kind = 'API' THEN
        SELECT COUNT(*)
        INTO v_healthy_count
        FROM backend_servers
        WHERE pool_id = v_route.pool_id
          AND status = 'HEALTHY'
          AND active_connections < maximum_connections;

        RETURN QUERY SELECT
            v_route.route_id,
            v_route.route_kind,
            v_healthy_count > 0,
            CASE
                WHEN v_healthy_count > 0
                    THEN 'Healthy upstream available'
                ELSE 'No healthy upstream capacity'
            END;

        RETURN;
    END IF;

    RETURN QUERY SELECT
        v_route.route_id,
        v_route.route_kind,
        TRUE,
        'Local route eligible';
END;
$$;

-- Reporting view: upstream capacity and failure rates.

CREATE VIEW backend_health_report AS
SELECT
    b.backend_id,
    b.backend_name,
    b.backend_host,
    b.backend_port,
    p.pool_name,
    b.status,
    b.weight,
    b.active_connections,
    b.maximum_connections,
    b.total_requests,
    b.total_failures,
    ROUND(
        100.0 * b.total_failures /
        NULLIF(b.total_requests, 0),
        2
    ) AS failure_percentage,
    b.last_health_check
FROM backend_servers b
JOIN upstream_pools p ON p.pool_id = b.pool_id;

-- Reporting view: request distribution and latency.

CREATE VIEW proxy_traffic_report AS
SELECT
    p.proxy_id,
    p.instance_name,
    COUNT(r.request_id) AS total_requests,
    COUNT(*) FILTER (
        WHERE r.status = 'COMPLETED'
    ) AS completed_requests,
    COUNT(*) FILTER (
        WHERE r.status = 'FAILED'
    ) AS failed_requests,
    ROUND(AVG(r.response_time_ms), 2) AS average_latency_ms,
    COALESCE(SUM(r.request_bytes), 0) AS total_request_bytes,
    COALESCE(SUM(r.response_bytes), 0) AS total_response_bytes
FROM proxy_instances p
LEFT JOIN proxy_requests r ON r.proxy_id = p.proxy_id
GROUP BY p.proxy_id, p.instance_name;

-- Demonstration data.

INSERT INTO environments(environment_name, description)
VALUES
    ('development', 'Development reverse proxy environment'),
    ('production', 'Production reverse proxy environment');

INSERT INTO proxy_instances(
    environment_id,
    instance_name,
    listen_host,
    listen_port,
    worker_processes,
    worker_connections
)
SELECT
    environment_id,
    'nginx-edge-01',
    '0.0.0.0',
    8080,
    4,
    4096
FROM environments
WHERE environment_name = 'production';

INSERT INTO tls_profiles(
    profile_name,
    minimum_version,
    certificate_path,
    private_key_path,
    redirect_http
)
VALUES (
    'production-tls',
    'TLS_1_2',
    '/etc/nginx/certs/server.crt',
    '/etc/nginx/certs/server.key',
    TRUE
);

INSERT INTO virtual_hosts(
    proxy_id,
    hostname,
    tls_profile_id
)
SELECT
    p.proxy_id,
    'api.example.com',
    t.tls_profile_id
FROM proxy_instances p
JOIN environments e
    ON e.environment_id = p.environment_id
JOIN tls_profiles t
    ON t.profile_name = 'production-tls'
WHERE e.environment_name = 'production';

INSERT INTO upstream_pools(
    environment_id,
    pool_name,
    algorithm,
    maximum_connections,
    connect_timeout_ms,
    read_timeout_ms,
    failure_threshold
)
SELECT
    environment_id,
    'api-pool',
    'LEAST_CONNECTIONS',
    3000,
    3000,
    5000,
    3
FROM environments
WHERE environment_name = 'production';

INSERT INTO backend_servers(
    pool_id,
    backend_name,
    backend_host,
    backend_port,
    weight,
    maximum_connections
)
SELECT
    pool_id,
    'api-1',
    '10.0.0.11',
    8001,
    3,
    500
FROM upstream_pools
WHERE pool_name = 'api-pool';

INSERT INTO backend_servers(
    pool_id,
    backend_name,
    backend_host,
    backend_port,
    weight,
    maximum_connections
)
SELECT
    pool_id,
    'api-2',
    '10.0.0.12',
    8002,
    2,
    500
FROM upstream_pools
WHERE pool_name = 'api-pool';

INSERT INTO backend_servers(
    pool_id,
    backend_name,
    backend_host,
    backend_port,
    weight,
    maximum_connections
)
SELECT
    pool_id,
    'api-3',
    '10.0.0.13',
    8003,
    1,
    500
FROM upstream_pools
WHERE pool_name = 'api-pool';

INSERT INTO health_check_policies(pool_id)
SELECT pool_id
FROM upstream_pools
WHERE pool_name = 'api-pool';

INSERT INTO routing_rules(
    virtual_host_id,
    pool_id,
    route_prefix,
    route_kind,
    destination,
    priority
)
SELECT
    vh.virtual_host_id,
    up.pool_id,
    '/api/',
    'API',
    'api-pool',
    10
FROM virtual_hosts vh
JOIN upstream_pools up
    ON up.pool_name = 'api-pool'
WHERE vh.hostname = 'api.example.com';

INSERT INTO routing_rules(
    virtual_host_id,
    pool_id,
    route_prefix,
    route_kind,
    destination,
    priority
)
SELECT
    virtual_host_id,
    NULL,
    '/static/',
    'STATIC',
    '/srv/www/public',
    5
FROM virtual_hosts
WHERE hostname = 'api.example.com';

INSERT INTO routing_rules(
    virtual_host_id,
    pool_id,
    route_prefix,
    route_kind,
    destination,
    priority
)
SELECT
    virtual_host_id,
    NULL,
    '/health',
    'HEALTH',
    'local-health-handler',
    1
FROM virtual_hosts
WHERE hostname = 'api.example.com';

INSERT INTO static_resources(
    route_id,
    url_prefix,
    filesystem_root,
    cache_seconds,
    directory_listing
)
SELECT
    route_id,
    '/static/',
    '/srv/www/public',
    300,
    FALSE
FROM routing_rules
WHERE route_prefix = '/static/';

-- Insert health-check observations.
-- Two successful checks establish a recovered backend.

INSERT INTO health_check_results(
    backend_id,
    success,
    response_time_ms,
    http_status
)
SELECT backend_id, TRUE, 15, 200
FROM backend_servers
WHERE backend_name IN ('api-1', 'api-2', 'api-3');

INSERT INTO health_check_results(
    backend_id,
    success,
    response_time_ms,
    http_status
)
SELECT backend_id, TRUE, 12, 200
FROM backend_servers
WHERE backend_name IN ('api-1', 'api-2', 'api-3');

-- Example request records.

INSERT INTO proxy_requests(
    proxy_id,
    virtual_host_id,
    route_id,
    request_method,
    request_path,
    client_ip,
    protocol,
    status,
    response_status,
    response_time_ms,
    request_bytes,
    response_bytes
)
SELECT
    p.proxy_id,
    vh.virtual_host_id,
    r.route_id,
    'GET',
    '/static/index.html',
    '192.0.2.10',
    'HTTPS',
    'COMPLETED',
    200,
    8,
    0,
    4096
FROM proxy_instances p
JOIN virtual_hosts vh ON vh.proxy_id = p.proxy_id
JOIN routing_rules r
    ON r.virtual_host_id = vh.virtual_host_id
WHERE r.route_prefix = '/static/';

INSERT INTO proxy_requests(
    proxy_id,
    virtual_host_id,
    route_id,
    backend_id,
    request_method,
    request_path,
    client_ip,
    protocol,
    status,
    response_status,
    response_time_ms,
    request_bytes,
    response_bytes
)
SELECT
    p.proxy_id,
    vh.virtual_host_id,
    r.route_id,
    b.backend_id,
    'GET',
    '/api/v1/users',
    '192.0.2.11',
    'HTTPS',
    'COMPLETED',
    200,
    35,
    0,
    2048
FROM proxy_instances p
JOIN virtual_hosts vh ON vh.proxy_id = p.proxy_id
JOIN routing_rules r
    ON r.virtual_host_id = vh.virtual_host_id
JOIN backend_servers b
    ON b.pool_id = r.pool_id
WHERE r.route_prefix = '/api/'
  AND b.backend_name = 'api-1';

INSERT INTO proxy_requests(
    proxy_id,
    virtual_host_id,
    request_method,
    request_path,
    client_ip,
    protocol,
    status,
    response_status,
    failure_reason
)
SELECT
    proxy_id,
    NULL,
    'GET',
    '/unknown',
    '192.0.2.12',
    'HTTP',
    'REJECTED',
    421,
    'Unknown virtual host'
FROM proxy_instances
LIMIT 1;

INSERT INTO configuration_versions(
    proxy_id,
    version_number,
    configuration_text,
    checksum,
    validated,
    activated
)
SELECT
    proxy_id,
    1,
    'Production reverse proxy configuration version 1',
    'sha256-production-v1',
    TRUE,
    TRUE
FROM proxy_instances;

INSERT INTO configuration_events(
    configuration_id,
    event_type,
    event_message
)
SELECT
    configuration_id,
    'ACTIVATED',
    'Initial production configuration activated'
FROM configuration_versions;

COMMIT;

-- 1. Retrieve the virtual host and its routing rules.

SELECT
    vh.hostname,
    r.route_prefix,
    r.route_kind,
    r.destination,
    r.priority
FROM virtual_hosts vh
JOIN routing_rules r
    ON r.virtual_host_id = vh.virtual_host_id
ORDER BY vh.hostname, r.priority;

-- 2. Inspect backend availability.

SELECT *
FROM backend_health_report
ORDER BY pool_name, backend_name;

-- 3. Evaluate API route eligibility.

SELECT *
FROM evaluate_route(
    (
        SELECT virtual_host_id
        FROM virtual_hosts
        WHERE hostname = 'api.example.com'
    ),
    '/api/v1/users'
);

-- 4. Aggregate traffic.

SELECT *
FROM proxy_traffic_report;

-- 5. Calculate backend failure percentages.

SELECT
    pool_name,
    backend_name,
    total_requests,
    total_failures,
    failure_percentage
FROM backend_health_report;

-- 6. Examine recent health checks.

SELECT
    b.backend_name,
    h.checked_at,
    h.success,
    h.response_time_ms,
    h.http_status
FROM health_check_results h
JOIN backend_servers b
    ON b.backend_id = h.backend_id
ORDER BY h.checked_at DESC;

-- 7. Identify failed requests.

SELECT
    request_id,
    request_path,
    response_status,
    failure_reason,
    created_at
FROM proxy_requests
WHERE status IN ('FAILED', 'REJECTED')
ORDER BY created_at DESC;

-- 8. Demonstrate connection-safe backend selection.
-- The transaction is rolled back so the example does not change
-- the persistent demonstration state.

BEGIN;

SELECT select_backend(
    (
        SELECT pool_id
        FROM upstream_pools
        WHERE pool_name = 'api-pool'
    )
) AS selected_backend_id;

ROLLBACK;

-- 9. Analyze request volume by HTTP protocol.

SELECT
    protocol,
    COUNT(*) AS total_requests,
    COUNT(*) FILTER (
        WHERE status = 'COMPLETED'
    ) AS successful_requests,
    COUNT(*) FILTER (
        WHERE status IN ('FAILED', 'REJECTED')
    ) AS failed_requests
FROM proxy_requests
GROUP BY protocol
ORDER BY protocol;

-- 10. Identify pools without available healthy capacity.

SELECT
    p.pool_name,
    COUNT(b.backend_id) FILTER (
        WHERE b.status = 'HEALTHY'
          AND b.active_connections < b.maximum_connections
    ) AS available_backends
FROM upstream_pools p
LEFT JOIN backend_servers b
    ON b.pool_id = p.pool_id
WHERE p.enabled = TRUE
GROUP BY p.pool_id, p.pool_name
HAVING COUNT(b.backend_id) FILTER (
    WHERE b.status = 'HEALTHY'
      AND b.active_connections < b.maximum_connections
) = 0;

-- 11. Inspect configuration deployment history.

SELECT
    p.instance_name,
    c.version_number,
    c.validated,
    c.activated,
    c.created_at
FROM configuration_versions c
JOIN proxy_instances p
    ON p.proxy_id = c.proxy_id
ORDER BY c.created_at DESC;

-- 12. Validate that all API routes reference pools in the same environment.

SELECT
    r.route_id,
    r.route_prefix,
    vh.hostname,
    up.pool_name,
    CASE
        WHEN pi.environment_id = up.environment_id
            THEN 'VALID'
        ELSE 'INVALID'
    END AS environment_validation
FROM routing_rules r
JOIN virtual_hosts vh
    ON vh.virtual_host_id = r.virtual_host_id
JOIN proxy_instances pi
    ON pi.proxy_id = vh.proxy_id
LEFT JOIN upstream_pools up
    ON up.pool_id = r.pool_id
WHERE r.route_kind = 'API';

-- Operational note:
-- Database state provides configuration and historical reporting.
-- Live Nginx workers must enforce connection handling, TLS,
-- request buffering, upstream retries, and socket-level timeouts.
-- Do not use this database as a per-request routing coordinator.
