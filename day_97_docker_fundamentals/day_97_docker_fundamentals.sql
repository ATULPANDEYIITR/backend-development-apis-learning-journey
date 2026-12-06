/*
 * DOCKER FUNDAMENTALS
 *
 * PostgreSQL relational model for container infrastructure management.
 *
 * Domain:
 * Registries -> Images -> Image Layers
 *                     -> Dockerfiles
 *                     -> Containers
 *                          -> Container Environment
 *                          -> Container Volume Mounts
 *                          -> Network Membership
 *                          -> Lifecycle Events
 *                          -> Health Checks
 *
 * This database stores infrastructure inventory and lifecycle metadata.
 * It does not replace the Docker Engine or execute containers.
 *
 * Compatible with PostgreSQL 14+.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS docker_lab;

SET search_path TO docker_lab, public;

-- ============================================================
-- ENUM TYPES
-- ============================================================

CREATE TYPE container_state AS ENUM (
    'created',
    'running',
    'paused',
    'restarting',
    'stopped',
    'removed'
);

CREATE TYPE restart_policy AS ENUM (
    'no',
    'always',
    'on-failure',
    'unless-stopped'
);

CREATE TYPE network_driver AS ENUM (
    'bridge',
    'host',
    'none',
    'overlay',
    'macvlan'
);

CREATE TYPE volume_driver AS ENUM (
    'local',
    'nfs',
    'cifs'
);

CREATE TYPE health_status AS ENUM (
    'starting',
    'healthy',
    'unhealthy',
    'unknown'
);

CREATE TYPE lifecycle_event_type AS ENUM (
    'created',
    'started',
    'stopped',
    'restarted',
    'paused',
    'unpaused',
    'removed',
    'health_changed',
    'attached',
    'detached'
);

-- ============================================================
-- RESOURCE TABLES
-- ============================================================

CREATE TABLE registries (
    registry_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    registry_name VARCHAR(150) NOT NULL UNIQUE,
    registry_url VARCHAR(500) NOT NULL UNIQUE,
    is_private BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE images (
    image_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    registry_id BIGINT REFERENCES registries(registry_id),
    image_name VARCHAR(200) NOT NULL,
    tag VARCHAR(128) NOT NULL,
    digest VARCHAR(128) NOT NULL UNIQUE,
    base_image VARCHAR(300),
    size_bytes BIGINT NOT NULL CHECK (size_bytes >= 0),
    architecture VARCHAR(30) NOT NULL DEFAULT 'amd64',
    os_name VARCHAR(30) NOT NULL DEFAULT 'linux',
    is_signed BOOLEAN NOT NULL DEFAULT FALSE,
    is_deprecated BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (image_name, tag, architecture)
);

CREATE TABLE dockerfiles (
    dockerfile_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    image_id BIGINT REFERENCES images(image_id) ON DELETE SET NULL,
    dockerfile_name VARCHAR(200) NOT NULL,
    content_hash VARCHAR(128) NOT NULL,
    dockerfile_content TEXT NOT NULL,
    build_context_size BIGINT NOT NULL DEFAULT 0
        CHECK (build_context_size >= 0),
    build_status VARCHAR(20) NOT NULL DEFAULT 'pending'
        CHECK (build_status IN ('pending', 'success', 'failed')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE image_layers (
    layer_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    image_id BIGINT NOT NULL REFERENCES images(image_id)
        ON DELETE CASCADE,
    layer_order INTEGER NOT NULL CHECK (layer_order > 0),
    layer_digest VARCHAR(128) NOT NULL,
    size_bytes BIGINT NOT NULL CHECK (size_bytes >= 0),
    instruction TEXT NOT NULL,
    UNIQUE (image_id, layer_order),
    UNIQUE (image_id, layer_digest)
);

CREATE TABLE hosts (
    host_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    hostname VARCHAR(150) NOT NULL UNIQUE,
    operating_system VARCHAR(100) NOT NULL,
    architecture VARCHAR(30) NOT NULL,
    docker_engine_version VARCHAR(50) NOT NULL,
    total_memory_mb BIGINT NOT NULL CHECK (total_memory_mb > 0),
    total_cpu_cores NUMERIC(8,2) NOT NULL CHECK (total_cpu_cores > 0),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE containers (
    container_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    container_uid UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),
    host_id BIGINT NOT NULL REFERENCES hosts(host_id),
    image_id BIGINT NOT NULL REFERENCES images(image_id),
    container_name VARCHAR(150) NOT NULL,
    state container_state NOT NULL DEFAULT 'created',
    restart_policy restart_policy NOT NULL DEFAULT 'no',
    cpu_limit NUMERIC(8,2) CHECK (cpu_limit > 0),
    memory_limit_mb BIGINT CHECK (memory_limit_mb > 0),
    exit_code INTEGER,
    health health_status NOT NULL DEFAULT 'starting',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    started_at TIMESTAMPTZ,
    stopped_at TIMESTAMPTZ,
    removed_at TIMESTAMPTZ,
    UNIQUE (host_id, container_name),
    CHECK (
        state <> 'running' OR started_at IS NOT NULL
    ),
    CHECK (
        state <> 'removed' OR removed_at IS NOT NULL
    )
);

CREATE TABLE container_environment (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    container_id BIGINT NOT NULL REFERENCES containers(container_id)
        ON DELETE CASCADE,
    variable_name VARCHAR(128) NOT NULL,
    variable_value TEXT NOT NULL,
    UNIQUE (container_id, variable_name),
    CHECK (
        variable_name ~ '^[A-Za-z_][A-Za-z0-9_]*$'
    )
);

-- ============================================================
-- VOLUMES AND NETWORKS
-- ============================================================

CREATE TABLE volumes (
    volume_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    volume_name VARCHAR(150) NOT NULL UNIQUE,
    driver volume_driver NOT NULL DEFAULT 'local',
    mount_source TEXT,
    is_external BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE container_volume_mounts (
    mount_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    container_id BIGINT NOT NULL REFERENCES containers(container_id)
        ON DELETE CASCADE,
    volume_id BIGINT NOT NULL REFERENCES volumes(volume_id),
    container_path TEXT NOT NULL,
    read_only BOOLEAN NOT NULL DEFAULT FALSE,
    UNIQUE (container_id, container_path),
    CHECK (
        container_path LIKE '/%'
        AND container_path NOT LIKE '%/../%'
    )
);

CREATE TABLE networks (
    network_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    network_name VARCHAR(150) NOT NULL UNIQUE,
    driver network_driver NOT NULL DEFAULT 'bridge',
    subnet CIDR,
    gateway INET,
    internal_network BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE container_network_memberships (
    membership_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    container_id BIGINT NOT NULL REFERENCES containers(container_id)
        ON DELETE CASCADE,
    network_id BIGINT NOT NULL REFERENCES networks(network_id)
        ON DELETE CASCADE,
    ipv4_address INET,
    connected_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (container_id, network_id),
    UNIQUE (network_id, ipv4_address)
);

-- ============================================================
-- AUDIT AND HEALTH MONITORING
-- ============================================================

CREATE TABLE lifecycle_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    container_id BIGINT REFERENCES containers(container_id)
        ON DELETE SET NULL,
    event_type lifecycle_event_type NOT NULL,
    event_details JSONB NOT NULL DEFAULT '{}'::JSONB,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE container_health_checks (
    health_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    container_id BIGINT NOT NULL REFERENCES containers(container_id)
        ON DELETE CASCADE,
    status health_status NOT NULL,
    response_time_ms INTEGER CHECK (response_time_ms >= 0),
    failure_reason TEXT,
    checked_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ============================================================
-- INDEXES
-- ============================================================

CREATE INDEX idx_images_name
    ON images(image_name, tag);

CREATE INDEX idx_images_digest
    ON images(digest);

CREATE INDEX idx_containers_host_state
    ON containers(host_id, state);

CREATE INDEX idx_containers_image
    ON containers(image_id);

CREATE INDEX idx_containers_running
    ON containers(host_id, container_name)
    WHERE state = 'running';

CREATE INDEX idx_volume_mounts_volume
    ON container_volume_mounts(volume_id);

CREATE INDEX idx_network_memberships_network
    ON container_network_memberships(network_id);

CREATE INDEX idx_lifecycle_events_time
    ON lifecycle_events(occurred_at DESC);

CREATE INDEX idx_health_container_time
    ON container_health_checks(container_id, checked_at DESC);

CREATE INDEX idx_dockerfiles_build_status
    ON dockerfiles(build_status);

-- ============================================================
-- RESOURCE VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_container_resources()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    host_memory BIGINT;
    host_cpu NUMERIC(8,2);
    allocated_memory BIGINT;
    allocated_cpu NUMERIC(12,2);
BEGIN
    SELECT total_memory_mb, total_cpu_cores
    INTO host_memory, host_cpu
    FROM hosts
    WHERE host_id = NEW.host_id
      AND is_active = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Host % does not exist or is inactive',
            NEW.host_id;
    END IF;

    IF NEW.state = 'running' THEN
        SELECT
            COALESCE(SUM(memory_limit_mb), 0),
            COALESCE(SUM(cpu_limit), 0)
        INTO allocated_memory, allocated_cpu
        FROM containers
        WHERE host_id = NEW.host_id
          AND state = 'running'
          AND container_id <> COALESCE(NEW.container_id, -1);

        IF NEW.memory_limit_mb IS NOT NULL
           AND allocated_memory + NEW.memory_limit_mb > host_memory THEN
            RAISE EXCEPTION 'Insufficient host memory capacity';
        END IF;

        IF NEW.cpu_limit IS NOT NULL
           AND allocated_cpu + NEW.cpu_limit > host_cpu THEN
            RAISE EXCEPTION 'Insufficient host CPU capacity';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_container_resources
BEFORE INSERT OR UPDATE OF host_id, state, cpu_limit, memory_limit_mb
ON containers
FOR EACH ROW
EXECUTE FUNCTION validate_container_resources();

-- ============================================================
-- LIFECYCLE STATE VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_container_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        RETURN NEW;
    END IF;

    IF NEW.state = OLD.state THEN
        RETURN NEW;
    END IF;

    IF OLD.state = 'removed' THEN
        RAISE EXCEPTION 'Removed containers cannot change state';
    END IF;

    IF NOT (
        (OLD.state = 'created' AND NEW.state IN ('running', 'removed'))
        OR
        (OLD.state = 'running' AND NEW.state IN (
            'paused', 'restarting', 'stopped', 'removed'
        ))
        OR
        (OLD.state = 'paused' AND NEW.state IN ('running', 'stopped'))
        OR
        (OLD.state = 'restarting' AND NEW.state IN ('running', 'stopped'))
        OR
        (OLD.state = 'stopped' AND NEW.state IN ('running', 'removed'))
    ) THEN
        RAISE EXCEPTION
            'Invalid container transition: % -> %',
            OLD.state,
            NEW.state;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_container_transition
BEFORE UPDATE OF state
ON containers
FOR EACH ROW
EXECUTE FUNCTION validate_container_transition();

-- ============================================================
-- LIFECYCLE EVENT AUTOMATION
-- ============================================================

CREATE OR REPLACE FUNCTION record_container_lifecycle()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO lifecycle_events (
            container_id,
            event_type,
            event_details
        )
        VALUES (
            NEW.container_id,
            'created',
            jsonb_build_object('name', NEW.container_name)
        );

        RETURN NEW;
    END IF;

    IF OLD.state IS DISTINCT FROM NEW.state THEN
        INSERT INTO lifecycle_events (
            container_id,
            event_type,
            event_details
        )
        VALUES (
            NEW.container_id,
            CASE NEW.state
                WHEN 'running' THEN 'started'::lifecycle_event_type
                WHEN 'stopped' THEN 'stopped'::lifecycle_event_type
                WHEN 'paused' THEN 'paused'::lifecycle_event_type
                WHEN 'removed' THEN 'removed'::lifecycle_event_type
                ELSE 'restarted'::lifecycle_event_type
            END,
            jsonb_build_object(
                'previous_state', OLD.state,
                'current_state', NEW.state,
                'exit_code', NEW.exit_code
            )
        );
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_container_lifecycle_events
AFTER INSERT OR UPDATE OF state
ON containers
FOR EACH ROW
EXECUTE FUNCTION record_container_lifecycle();

-- ============================================================
-- HEALTH STATUS AUTOMATION
-- ============================================================

CREATE OR REPLACE FUNCTION update_container_health()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE containers
    SET health = NEW.status
    WHERE container_id = NEW.container_id;

    INSERT INTO lifecycle_events (
        container_id,
        event_type,
        event_details
    )
    VALUES (
        NEW.container_id,
        'health_changed',
        jsonb_build_object(
            'status', NEW.status,
            'response_time_ms', NEW.response_time_ms
        )
    );

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_update_container_health
AFTER INSERT ON container_health_checks
FOR EACH ROW
EXECUTE FUNCTION update_container_health();

-- ============================================================
-- DEPLOYMENT SERVICE FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION start_container(
    p_container_id BIGINT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    current_state container_state;
BEGIN
    SELECT state
    INTO current_state
    FROM containers
    WHERE container_id = p_container_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Container % not found', p_container_id;
    END IF;

    IF current_state <> 'created' AND current_state <> 'stopped' THEN
        RAISE EXCEPTION
            'Cannot start container in state %',
            current_state;
    END IF;

    UPDATE containers
    SET state = 'running',
        started_at = CURRENT_TIMESTAMP,
        stopped_at = NULL,
        exit_code = NULL
    WHERE container_id = p_container_id;
END;
$$;

CREATE OR REPLACE FUNCTION stop_container(
    p_container_id BIGINT,
    p_exit_code INTEGER DEFAULT 0
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    current_state container_state;
BEGIN
    SELECT state
    INTO current_state
    FROM containers
    WHERE container_id = p_container_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Container % not found', p_container_id;
    END IF;

    IF current_state <> 'running' THEN
        RAISE EXCEPTION 'Only running containers can be stopped';
    END IF;

    UPDATE containers
    SET state = 'stopped',
        exit_code = p_exit_code,
        stopped_at = CURRENT_TIMESTAMP
    WHERE container_id = p_container_id;
END;
$$;

-- ============================================================
-- NETWORK CONNECTIVITY VIEW
-- ============================================================

CREATE OR REPLACE VIEW container_network_overview AS
SELECT
    c.container_id,
    c.container_name,
    c.state,
    n.network_id,
    n.network_name,
    n.driver,
    m.ipv4_address,
    m.connected_at
FROM containers c
JOIN container_network_memberships m
    ON m.container_id = c.container_id
JOIN networks n
    ON n.network_id = m.network_id;

-- ============================================================
-- OPERATIONAL INVENTORY VIEW
-- ============================================================

CREATE OR REPLACE VIEW docker_container_inventory AS
SELECT
    c.container_id,
    c.container_uid,
    c.container_name,
    c.state,
    c.restart_policy,
    c.health,
    h.hostname,
    i.image_name,
    i.tag AS image_tag,
    i.digest,
    c.cpu_limit,
    c.memory_limit_mb,
    c.created_at,
    c.started_at,
    c.stopped_at,
    (
        SELECT COUNT(*)
        FROM container_volume_mounts vm
        WHERE vm.container_id = c.container_id
    ) AS mounted_volumes,
    (
        SELECT COUNT(*)
        FROM container_network_memberships nm
        WHERE nm.container_id = c.container_id
    ) AS connected_networks
FROM containers c
JOIN hosts h ON h.host_id = c.host_id
JOIN images i ON i.image_id = c.image_id;

-- ============================================================
-- SAMPLE INFRASTRUCTURE
-- ============================================================

INSERT INTO registries (
    registry_name,
    registry_url,
    is_private
)
VALUES
    ('Docker Hub', 'https://registry-1.docker.io', FALSE),
    ('Enterprise Registry', 'https://registry.example.internal', TRUE);

INSERT INTO images (
    registry_id,
    image_name,
    tag,
    digest,
    base_image,
    size_bytes,
    architecture,
    is_signed
)
VALUES
    (
        1,
        'nginx',
        '1.27-alpine',
        'sha256:nginx127alpine001',
        'alpine:3.21',
        25000000,
        'amd64',
        TRUE
    ),
    (
        2,
        'inventory-api',
        '2.1.0',
        'sha256:inventoryapi210001',
        'python:3.13-slim',
        145000000,
        'amd64',
        TRUE
    ),
    (
        2,
        'postgres',
        '17-alpine',
        'sha256:postgres17alpine001',
        'alpine:3.21',
        95000000,
        'amd64',
        TRUE
    );

INSERT INTO dockerfiles (
    image_id,
    dockerfile_name,
    content_hash,
    dockerfile_content,
    build_context_size,
    build_status
)
VALUES
    (
        1,
        'nginx.Dockerfile',
        'hash-nginx-001',
        E'FROM nginx:1.27-alpine\nCOPY index.html /usr/share/nginx/html/',
        102400,
        'success'
    ),
    (
        2,
        'inventory.Dockerfile',
        'hash-inventory-001',
        E'FROM python:3.13-slim\nWORKDIR /app\nCOPY . .\nEXPOSE 8000',
        204800,
        'success'
    );

INSERT INTO image_layers (
    image_id,
    layer_order,
    layer_digest,
    size_bytes,
    instruction
)
VALUES
    (1, 1, 'nginx-layer-001', 10000000, 'FROM nginx:1.27-alpine'),
    (1, 2, 'nginx-layer-002', 15000000, 'COPY index.html'),
    (2, 1, 'api-layer-001', 70000000, 'FROM python:3.13-slim'),
    (2, 2, 'api-layer-002', 50000000, 'RUN pip install requirements'),
    (2, 3, 'api-layer-003', 25000000, 'COPY application');

INSERT INTO hosts (
    hostname,
    operating_system,
    architecture,
    docker_engine_version,
    total_memory_mb,
    total_cpu_cores
)
VALUES
    (
        'docker-node-01',
        'Ubuntu 24.04',
        'amd64',
        '27.5.1',
        16384,
        8
    ),
    (
        'docker-node-02',
        'Debian 12',
        'amd64',
        '27.5.1',
        8192,
        4
    );

INSERT INTO volumes (
    volume_name,
    driver,
    mount_source
)
VALUES
    ('inventory-database-data', 'local', '/var/lib/docker/volumes/inventory'),
    ('application-logs', 'local', '/var/lib/docker/volumes/logs');

INSERT INTO networks (
    network_name,
    driver,
    subnet,
    gateway,
    internal_network
)
VALUES
    (
        'inventory-backend',
        'bridge',
        '172.25.0.0/16',
        '172.25.0.1',
        TRUE
    ),
    (
        'inventory-frontend',
        'bridge',
        '172.26.0.0/16',
        '172.26.0.1',
        FALSE
    );

-- ============================================================
-- SAMPLE CONTAINER DEPLOYMENTS
-- ============================================================

INSERT INTO containers (
    host_id,
    image_id,
    container_name,
    state,
    restart_policy,
    cpu_limit,
    memory_limit_mb,
    started_at
)
VALUES
    (
        1,
        3,
        'inventory-database',
        'running',
        'always',
        2,
        4096,
        CURRENT_TIMESTAMP
    ),
    (
        1,
        2,
        'inventory-api',
        'running',
        'on-failure',
        2,
        2048,
        CURRENT_TIMESTAMP
    ),
    (
        1,
        1,
        'inventory-web',
        'running',
        'unless-stopped',
        1,
        1024,
        CURRENT_TIMESTAMP
    ),
    (
        2,
        2,
        'inventory-worker',
        'stopped',
        'on-failure',
        1,
        1024,
        NULL
    ),
    (
        2,
        1,
        'failed-web-deployment',
        'created',
        'no',
        1,
        512,
        NULL
    );

INSERT INTO container_environment (
    container_id,
    variable_name,
    variable_value
)
VALUES
    (1, 'POSTGRES_DB', 'inventory'),
    (1, 'POSTGRES_USER', 'inventory_user'),
    (2, 'APP_ENV', 'production'),
    (2, 'APP_PORT', '8000'),
    (3, 'NGINX_PORT', '80'),
    (4, 'APP_ENV', 'staging');

INSERT INTO container_volume_mounts (
    container_id,
    volume_id,
    container_path,
    read_only
)
VALUES
    (1, 1, '/var/lib/postgresql/data', FALSE),
    (2, 2, '/var/log/inventory', FALSE);

INSERT INTO container_network_memberships (
    container_id,
    network_id,
    ipv4_address
)
VALUES
    (1, 1, '172.25.0.10'),
    (2, 1, '172.25.0.20'),
    (2, 2, '172.26.0.20'),
    (3, 2, '172.26.0.30');

INSERT INTO container_health_checks (
    container_id,
    status,
    response_time_ms,
    failure_reason
)
VALUES
    (1, 'healthy', 12, NULL),
    (2, 'healthy', 35, NULL),
    (3, 'healthy', 8, NULL),
    (4, 'unknown', NULL, 'Container is stopped'),
    (5, 'starting', NULL, NULL);

-- ============================================================
-- DEMONSTRATION QUERIES
-- ============================================================

-- 1. Retrieve images and their layer counts.
SELECT
    i.image_name,
    i.tag,
    i.base_image,
    COUNT(l.layer_id) AS layer_count,
    SUM(l.size_bytes) AS layer_size_bytes
FROM images i
LEFT JOIN image_layers l
    ON l.image_id = i.image_id
GROUP BY i.image_id
ORDER BY i.image_name;

-- 2. List running containers.
SELECT *
FROM docker_container_inventory
WHERE state = 'running'
ORDER BY hostname, container_name;

-- 3. Find containers with unhealthy or unknown health.
SELECT
    container_name,
    state,
    health
FROM docker_container_inventory
WHERE health IN ('unhealthy', 'unknown');

-- 4. Evaluate resource consumption per host.
SELECT
    h.hostname,
    h.total_memory_mb,
    COALESCE(SUM(
        CASE WHEN c.state = 'running'
             THEN c.memory_limit_mb ELSE 0 END
    ), 0) AS allocated_memory_mb,
    h.total_memory_mb - COALESCE(SUM(
        CASE WHEN c.state = 'running'
             THEN c.memory_limit_mb ELSE 0 END
    ), 0) AS available_memory_mb
FROM hosts h
LEFT JOIN containers c
    ON c.host_id = h.host_id
GROUP BY h.host_id
ORDER BY h.hostname;

-- 5. Find containers sharing a network.
SELECT
    n.network_name,
    STRING_AGG(c.container_name, ', ' ORDER BY c.container_name)
        AS connected_containers,
    COUNT(c.container_id) AS container_count
FROM networks n
JOIN container_network_memberships m
    ON m.network_id = n.network_id
JOIN containers c
    ON c.container_id = m.container_id
GROUP BY n.network_id
ORDER BY n.network_name;

-- 6. Find containers without persistent volume mounts.
SELECT
    c.container_name,
    c.state
FROM containers c
LEFT JOIN container_volume_mounts vm
    ON vm.container_id = c.container_id
WHERE vm.mount_id IS NULL
AND c.state <> 'removed';

-- 7. CTE-based storage utilization report.
WITH volume_usage AS (
    SELECT
        v.volume_id,
        v.volume_name,
        COUNT(vm.mount_id) AS mount_count,
        COUNT(DISTINCT vm.container_id) AS attached_containers
    FROM volumes v
    LEFT JOIN container_volume_mounts vm
        ON vm.volume_id = v.volume_id
    GROUP BY v.volume_id, v.volume_name
)
SELECT *
FROM volume_usage
ORDER BY attached_containers DESC;

-- 8. Image distribution across containers.
SELECT
    i.image_name,
    i.tag,
    COUNT(c.container_id) AS deployment_count,
    COUNT(*) FILTER (WHERE c.state = 'running') AS running_count
FROM images i
LEFT JOIN containers c
    ON c.image_id = i.image_id
GROUP BY i.image_id
ORDER BY deployment_count DESC;

-- ============================================================
-- TRANSACTIONAL WORKFLOW EXAMPLE
-- ============================================================

-- Start a stopped container safely.
BEGIN;

SELECT start_container(4);

COMMIT;

-- Verify deployment state.
SELECT
    container_name,
    state,
    started_at
FROM containers
WHERE container_id = 4;

-- ============================================================
-- VALIDATION EXAMPLE
-- ============================================================

-- This query identifies operational policy violations.
SELECT
    c.container_name,
    c.state,
    i.tag,
    i.is_signed,
    c.memory_limit_mb,
    CASE
        WHEN NOT i.is_signed THEN 'Unsigned image'
        WHEN i.is_deprecated THEN 'Deprecated image'
        WHEN c.memory_limit_mb IS NULL THEN 'Missing memory limit'
        WHEN c.state = 'running' AND c.health = 'unhealthy'
            THEN 'Unhealthy running container'
        ELSE 'No detected violation'
    END AS validation_result
FROM containers c
JOIN images i ON i.image_id = c.image_id
WHERE NOT i.is_signed
   OR i.is_deprecated
   OR c.memory_limit_mb IS NULL
   OR (c.state = 'running' AND c.health = 'unhealthy');

-- ============================================================
-- EVENT REPORTING
-- ============================================================

SELECT
    event_type,
    COUNT(*) AS event_count,
    MAX(occurred_at) AS last_occurrence
FROM lifecycle_events
GROUP BY event_type
ORDER BY event_count DESC;

-- ============================================================
-- NETWORK CONNECTIVITY EVALUATION
-- ============================================================

SELECT
    first_container.container_name AS source_container,
    second_container.container_name AS destination_container,
    COUNT(*) > 0 AS shares_network
FROM containers first_container
CROSS JOIN containers second_container
LEFT JOIN container_network_memberships first_membership
    ON first_membership.container_id = first_container.container_id
LEFT JOIN container_network_memberships second_membership
    ON second_membership.container_id = second_container.container_id
    AND second_membership.network_id = first_membership.network_id
WHERE first_container.container_id <> second_container.container_id
GROUP BY
    first_container.container_id,
    first_container.container_name,
    second_container.container_id,
    second_container.container_name
ORDER BY source_container, destination_container;

-- ============================================================
-- OPERATIONAL CAPACITY REPORT
-- ============================================================

WITH host_capacity AS (
    SELECT
        h.host_id,
        h.hostname,
        h.total_cpu_cores,
        h.total_memory_mb,
        COALESCE(SUM(c.cpu_limit) FILTER (
            WHERE c.state = 'running'
        ), 0) AS allocated_cpu,
        COALESCE(SUM(c.memory_limit_mb) FILTER (
            WHERE c.state = 'running'
        ), 0) AS allocated_memory
    FROM hosts h
    LEFT JOIN containers c
        ON c.host_id = h.host_id
    GROUP BY h.host_id
)
SELECT
    hostname,
    total_cpu_cores,
    allocated_cpu,
    total_cpu_cores - allocated_cpu AS free_cpu,
    total_memory_mb,
    allocated_memory,
    total_memory_mb - allocated_memory AS free_memory
FROM host_capacity
ORDER BY hostname;

COMMIT;
