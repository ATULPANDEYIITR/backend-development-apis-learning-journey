/*
 * Kubernetes Advanced Configuration Management
 * PostgreSQL 18 compatible.
 *
 * Implements:
 * 1. Ingress configuration
 * 2. Horizontal Pod Autoscaling
 * 3. Liveness, readiness, startup probes
 * 4. Rolling update configuration
 * 5. CPU and memory requests and limits
 * 6. Configuration validation
 * 7. Replica scaling calculation
 *
 * Execute using:
 * psql -U postgres -d kubernetes_lab -f kubernetes_advanced.sql
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS kubernetes_lab;

CREATE TABLE IF NOT EXISTS kubernetes_lab.deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_name VARCHAR(63) NOT NULL,
    namespace VARCHAR(63) NOT NULL,

    desired_replicas INTEGER NOT NULL DEFAULT 1,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_deployment_name CHECK (
        deployment_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),

    CONSTRAINT valid_namespace CHECK (
        namespace ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),

    CONSTRAINT positive_replicas CHECK (
        desired_replicas >= 1
    ),

    CONSTRAINT unique_deployment UNIQUE (
        namespace,
        deployment_name
    )
);

CREATE TABLE IF NOT EXISTS kubernetes_lab.resources (
    deployment_id BIGINT PRIMARY KEY REFERENCES
        kubernetes_lab.deployments(deployment_id)
        ON DELETE CASCADE,

    cpu_request_millicores INTEGER NOT NULL,
    cpu_limit_millicores INTEGER NOT NULL,

    memory_request_mib INTEGER NOT NULL,
    memory_limit_mib INTEGER NOT NULL,

    CONSTRAINT positive_cpu CHECK (
        cpu_request_millicores > 0
        AND cpu_limit_millicores > 0
    ),

    CONSTRAINT valid_cpu_limit CHECK (
        cpu_limit_millicores >= cpu_request_millicores
    ),

    CONSTRAINT positive_memory CHECK (
        memory_request_mib > 0
        AND memory_limit_mib > 0
    ),

    CONSTRAINT valid_memory_limit CHECK (
        memory_limit_mib >= memory_request_mib
    )
);

CREATE TABLE IF NOT EXISTS kubernetes_lab.autoscaling (
    deployment_id BIGINT PRIMARY KEY REFERENCES
        kubernetes_lab.deployments(deployment_id)
        ON DELETE CASCADE,

    min_replicas INTEGER NOT NULL,
    max_replicas INTEGER NOT NULL,

    target_cpu_utilization INTEGER NOT NULL,
    target_memory_utilization INTEGER NOT NULL,

    CONSTRAINT valid_replica_range CHECK (
        min_replicas >= 1
        AND max_replicas >= min_replicas
    ),

    CONSTRAINT valid_cpu_target CHECK (
        target_cpu_utilization BETWEEN 1 AND 100
    ),

    CONSTRAINT valid_memory_target CHECK (
        target_memory_utilization BETWEEN 1 AND 100
    )
);

CREATE TABLE IF NOT EXISTS kubernetes_lab.probes (
    probe_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL REFERENCES
        kubernetes_lab.deployments(deployment_id)
        ON DELETE CASCADE,

    probe_type VARCHAR(20) NOT NULL,

    endpoint_path VARCHAR(512) NOT NULL,
    port INTEGER NOT NULL,

    initial_delay_seconds INTEGER NOT NULL DEFAULT 5,
    period_seconds INTEGER NOT NULL DEFAULT 10,
    timeout_seconds INTEGER NOT NULL DEFAULT 2,
    failure_threshold INTEGER NOT NULL DEFAULT 3,

    CONSTRAINT valid_probe_type CHECK (
        probe_type IN ('liveness', 'readiness', 'startup')
    ),

    CONSTRAINT valid_probe_path CHECK (
        LEFT(endpoint_path, 1) = '/'
    ),

    CONSTRAINT valid_probe_port CHECK (
        port BETWEEN 1 AND 65535
    ),

    CONSTRAINT valid_probe_timing CHECK (
        initial_delay_seconds >= 0
        AND period_seconds > 0
        AND timeout_seconds > 0
        AND failure_threshold > 0
    ),

    CONSTRAINT unique_probe_type UNIQUE (
        deployment_id,
        probe_type
    )
);

CREATE TABLE IF NOT EXISTS kubernetes_lab.ingress (
    ingress_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL REFERENCES
        kubernetes_lab.deployments(deployment_id)
        ON DELETE CASCADE,

    host VARCHAR(253) NOT NULL,
    path VARCHAR(512) NOT NULL,

    service_name VARCHAR(63) NOT NULL,
    service_port INTEGER NOT NULL,

    tls_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_ingress_host CHECK (
        host ~ '^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?$'
    ),

    CONSTRAINT valid_ingress_path CHECK (
        LEFT(path, 1) = '/'
    ),

    CONSTRAINT valid_service_name CHECK (
        service_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),

    CONSTRAINT valid_service_port CHECK (
        service_port BETWEEN 1 AND 65535
    ),

    CONSTRAINT unique_ingress_host_path UNIQUE (
        host,
        path
    )
);

CREATE TABLE IF NOT EXISTS kubernetes_lab.rolling_updates (
    deployment_id BIGINT PRIMARY KEY REFERENCES
        kubernetes_lab.deployments(deployment_id)
        ON DELETE CASCADE,

    max_surge INTEGER NOT NULL DEFAULT 1,
    max_unavailable INTEGER NOT NULL DEFAULT 0,

    CONSTRAINT valid_surge CHECK (
        max_surge >= 0
    ),

    CONSTRAINT valid_unavailable CHECK (
        max_unavailable >= 0
    )
);

-- Validate relationships between deployment and autoscaling settings.

CREATE OR REPLACE FUNCTION kubernetes_lab.validate_deployment()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    scaling RECORD;
BEGIN
    SELECT min_replicas, max_replicas
    INTO scaling
    FROM kubernetes_lab.autoscaling
    WHERE deployment_id = NEW.deployment_id;

    IF FOUND THEN
        IF NEW.desired_replicas < scaling.min_replicas
           OR NEW.desired_replicas > scaling.max_replicas THEN
            RAISE EXCEPTION
                'Desired replicas must be between % and %',
                scaling.min_replicas,
                scaling.max_replicas;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS deployment_scaling_validation
ON kubernetes_lab.deployments;

CREATE TRIGGER deployment_scaling_validation
BEFORE INSERT OR UPDATE OF desired_replicas
ON kubernetes_lab.deployments
FOR EACH ROW
EXECUTE FUNCTION kubernetes_lab.validate_deployment();

CREATE OR REPLACE FUNCTION kubernetes_lab.calculate_replicas(
    p_current_replicas INTEGER,
    p_cpu_utilization NUMERIC,
    p_memory_utilization NUMERIC,
    p_target_cpu INTEGER,
    p_target_memory INTEGER,
    p_min_replicas INTEGER,
    p_max_replicas INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    cpu_desired INTEGER;
    memory_desired INTEGER;
    desired INTEGER;
BEGIN
    IF p_current_replicas < 1
       OR p_min_replicas < 1
       OR p_max_replicas < p_min_replicas THEN
        RAISE EXCEPTION 'Invalid replica configuration.';
    END IF;

    IF p_current_replicas NOT BETWEEN
       p_min_replicas AND p_max_replicas THEN
        RAISE EXCEPTION 'Current replicas outside configured bounds.';
    END IF;

    IF p_cpu_utilization < 0
       OR p_memory_utilization < 0 THEN
        RAISE EXCEPTION 'Utilization cannot be negative.';
    END IF;

    IF p_target_cpu NOT BETWEEN 1 AND 100
       OR p_target_memory NOT BETWEEN 1 AND 100 THEN
        RAISE EXCEPTION 'Invalid utilization targets.';
    END IF;

    cpu_desired := CEIL(
        p_current_replicas::NUMERIC
        * p_cpu_utilization
        / p_target_cpu
    )::INTEGER;

    memory_desired := CEIL(
        p_current_replicas::NUMERIC
        * p_memory_utilization
        / p_target_memory
    )::INTEGER;

    desired := GREATEST(cpu_desired, memory_desired);

    RETURN GREATEST(
        p_min_replicas,
        LEAST(p_max_replicas, desired)
    );
END;
$$;

CREATE OR REPLACE FUNCTION kubernetes_lab.calculate_rolling_capacity(
    p_replicas INTEGER,
    p_max_surge INTEGER,
    p_max_unavailable INTEGER
)
RETURNS TABLE (
    maximum_during_update INTEGER,
    minimum_available INTEGER
)
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    IF p_replicas < 1
       OR p_max_surge < 0
       OR p_max_unavailable < 0 THEN
        RAISE EXCEPTION 'Invalid rolling update parameters.';
    END IF;

    IF p_max_unavailable >= p_replicas
       AND p_max_surge = 0 THEN
        RAISE EXCEPTION
            'Rolling update may remove all available replicas.';
    END IF;

    RETURN QUERY
    SELECT
        p_replicas + p_max_surge,
        p_replicas - p_max_unavailable;
END;
$$;

-- Insert demonstration deployment.

INSERT INTO kubernetes_lab.deployments (
    deployment_name,
    namespace,
    desired_replicas
)
VALUES (
    'advanced-web',
    'production',
    3
)
ON CONFLICT (namespace, deployment_name)
DO UPDATE SET
    desired_replicas = EXCLUDED.desired_replicas;

INSERT INTO kubernetes_lab.resources (
    deployment_id,
    cpu_request_millicores,
    cpu_limit_millicores,
    memory_request_mib,
    memory_limit_mib
)
SELECT
    deployment_id,
    250,
    1000,
    256,
    512
FROM kubernetes_lab.deployments
WHERE deployment_name = 'advanced-web'
AND namespace = 'production'
ON CONFLICT (deployment_id)
DO UPDATE SET
    cpu_request_millicores = EXCLUDED.cpu_request_millicores,
    cpu_limit_millicores = EXCLUDED.cpu_limit_millicores,
    memory_request_mib = EXCLUDED.memory_request_mib,
    memory_limit_mib = EXCLUDED.memory_limit_mib;

INSERT INTO kubernetes_lab.autoscaling (
    deployment_id,
    min_replicas,
    max_replicas,
    target_cpu_utilization,
    target_memory_utilization
)
SELECT deployment_id, 2, 10, 70, 75
FROM kubernetes_lab.deployments
WHERE deployment_name = 'advanced-web'
AND namespace = 'production'
ON CONFLICT (deployment_id)
DO UPDATE SET
    min_replicas = EXCLUDED.min_replicas,
    max_replicas = EXCLUDED.max_replicas,
    target_cpu_utilization = EXCLUDED.target_cpu_utilization,
    target_memory_utilization = EXCLUDED.target_memory_utilization;

INSERT INTO kubernetes_lab.rolling_updates (
    deployment_id,
    max_surge,
    max_unavailable
)
SELECT deployment_id, 1, 1
FROM kubernetes_lab.deployments
WHERE deployment_name = 'advanced-web'
AND namespace = 'production'
ON CONFLICT (deployment_id)
DO UPDATE SET
    max_surge = EXCLUDED.max_surge,
    max_unavailable = EXCLUDED.max_unavailable;

INSERT INTO kubernetes_lab.ingress (
    deployment_id,
    host,
    path,
    service_name,
    service_port,
    tls_enabled
)
SELECT
    deployment_id,
    'app.example.com',
    '/',
    'web-service',
    8080,
    TRUE
FROM kubernetes_lab.deployments
WHERE deployment_name = 'advanced-web'
AND namespace = 'production'
ON CONFLICT (host, path)
DO UPDATE SET
    service_name = EXCLUDED.service_name,
    service_port = EXCLUDED.service_port,
    tls_enabled = EXCLUDED.tls_enabled;

INSERT INTO kubernetes_lab.probes (
    deployment_id,
    probe_type,
    endpoint_path,
    port,
    initial_delay_seconds,
    period_seconds,
    timeout_seconds,
    failure_threshold
)
SELECT
    deployment_id,
    probe_type,
    endpoint_path,
    8080,
    5,
    10,
    2,
    failure_threshold
FROM kubernetes_lab.deployments
CROSS JOIN (
    VALUES
        ('liveness', '/health/live', 3),
        ('readiness', '/health/ready', 3),
        ('startup', '/health/startup', 30)
) AS probe_data(probe_type, endpoint_path, failure_threshold)
WHERE deployment_name = 'advanced-web'
AND namespace = 'production'
ON CONFLICT (deployment_id, probe_type)
DO UPDATE SET
    endpoint_path = EXCLUDED.endpoint_path,
    port = EXCLUDED.port,
    initial_delay_seconds = EXCLUDED.initial_delay_seconds,
    period_seconds = EXCLUDED.period_seconds,
    timeout_seconds = EXCLUDED.timeout_seconds,
    failure_threshold = EXCLUDED.failure_threshold;

-- Deployment configuration report.

CREATE OR REPLACE VIEW kubernetes_lab.deployment_report AS
SELECT
    d.deployment_id,
    d.deployment_name,
    d.namespace,
    d.desired_replicas,

    r.cpu_request_millicores,
    r.cpu_limit_millicores,
    r.memory_request_mib,
    r.memory_limit_mib,

    a.min_replicas,
    a.max_replicas,
    a.target_cpu_utilization,
    a.target_memory_utilization,

    i.host,
    i.path,
    i.service_name,
    i.service_port,
    i.tls_enabled,

    ru.max_surge,
    ru.max_unavailable

FROM kubernetes_lab.deployments d
LEFT JOIN kubernetes_lab.resources r
    ON d.deployment_id = r.deployment_id
LEFT JOIN kubernetes_lab.autoscaling a
    ON d.deployment_id = a.deployment_id
LEFT JOIN kubernetes_lab.ingress i
    ON d.deployment_id = i.deployment_id
LEFT JOIN kubernetes_lab.rolling_updates ru
    ON d.deployment_id = ru.deployment_id;

COMMIT;

-- Query 1: Configuration report.

SELECT *
FROM kubernetes_lab.deployment_report
WHERE deployment_name = 'advanced-web';

-- Query 2: Probe configurations.

SELECT
    probe_type,
    endpoint_path,
    port,
    initial_delay_seconds,
    period_seconds,
    timeout_seconds,
    failure_threshold
FROM kubernetes_lab.probes p
JOIN kubernetes_lab.deployments d
    USING (deployment_id)
WHERE d.deployment_name = 'advanced-web'
ORDER BY probe_type;

-- Query 3: Calculate autoscaling recommendation.

SELECT kubernetes_lab.calculate_replicas(
    3,
    85,
    60,
    70,
    75,
    2,
    10
) AS recommended_replicas;

-- Query 4: Calculate rolling update capacity.

SELECT *
FROM kubernetes_lab.calculate_rolling_capacity(
    3,
    1,
    1
);

-- Query 5: Deployment resource configuration.

SELECT
    deployment_name,
    cpu_request_millicores,
    cpu_limit_millicores,
    memory_request_mib,
    memory_limit_mib
FROM kubernetes_lab.deployment_report;
