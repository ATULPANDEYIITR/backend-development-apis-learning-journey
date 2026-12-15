/*
 * Kubernetes Fundamentals Simulator
 *
 * PostgreSQL 14+
 *
 * Demonstrates:
 * 1. Namespaces
 * 2. Pods
 * 3. Deployments
 * 4. Services
 * 5. ConfigMaps
 * 6. Secrets
 *
 * This script models Kubernetes resource metadata and
 * relationships inside PostgreSQL.
 *
 * Secret values are stored as SHA-256 digests for this
 * demonstration. Production secret storage should use
 * a dedicated secrets manager or encrypted storage.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS kubernetes_lab;

SET search_path TO kubernetes_lab, public;


/* =====================================================
   1. RESOURCE NAME VALIDATION
   ===================================================== */

CREATE OR REPLACE FUNCTION validate_resource_name(
    resource_name TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    RETURN
        resource_name IS NOT NULL
        AND length(resource_name) BETWEEN 1 AND 63
        AND resource_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$';
END;
$$;


/* =====================================================
   2. NAMESPACES
   ===================================================== */

CREATE TABLE IF NOT EXISTS namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(63) NOT NULL UNIQUE,
    labels JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT namespace_name_valid
        CHECK (validate_resource_name(name)),

    CONSTRAINT namespace_labels_object
        CHECK (jsonb_typeof(labels) = 'object')
);


/* =====================================================
   3. CONFIGMAPS
   ===================================================== */

CREATE TABLE IF NOT EXISTS config_maps (
    config_map_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id) ON DELETE CASCADE,
    name VARCHAR(63) NOT NULL,
    data JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT config_map_name_valid
        CHECK (validate_resource_name(name)),

    CONSTRAINT config_map_data_object
        CHECK (
            jsonb_typeof(data) = 'object'
            AND data <> '{}'::jsonb
        ),

    CONSTRAINT config_map_namespace_name_unique
        UNIQUE(namespace_id, name)
);


/* =====================================================
   4. SECRETS
   ===================================================== */

CREATE TABLE IF NOT EXISTS secrets (
    secret_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id) ON DELETE CASCADE,
    name VARCHAR(63) NOT NULL,
    secret_digests JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT secret_name_valid
        CHECK (validate_resource_name(name)),

    CONSTRAINT secret_data_object
        CHECK (
            jsonb_typeof(secret_digests) = 'object'
            AND secret_digests <> '{}'::jsonb
        ),

    CONSTRAINT secret_namespace_name_unique
        UNIQUE(namespace_id, name)
);


/* =====================================================
   5. DEPLOYMENTS
   ===================================================== */

CREATE TABLE IF NOT EXISTS deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id) ON DELETE CASCADE,
    name VARCHAR(63) NOT NULL,
    container_image TEXT NOT NULL,
    desired_replicas INTEGER NOT NULL DEFAULT 1,
    selector JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT deployment_name_valid
        CHECK (validate_resource_name(name)),

    CONSTRAINT deployment_image_valid
        CHECK (length(trim(container_image)) > 0),

    CONSTRAINT deployment_replicas_valid
        CHECK (desired_replicas BETWEEN 0 AND 100),

    CONSTRAINT deployment_selector_object
        CHECK (
            jsonb_typeof(selector) = 'object'
            AND selector <> '{}'::jsonb
        ),

    CONSTRAINT deployment_namespace_name_unique
        UNIQUE(namespace_id, name)
);


/* =====================================================
   6. PODS
   ===================================================== */

CREATE TABLE IF NOT EXISTS pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id) ON DELETE CASCADE,
    deployment_id BIGINT
        REFERENCES deployments(deployment_id) ON DELETE CASCADE,
    name VARCHAR(63) NOT NULL,
    container_image TEXT NOT NULL,
    labels JSONB NOT NULL DEFAULT '{}'::jsonb,
    status VARCHAR(20) NOT NULL DEFAULT 'Running',
    config_map_id BIGINT
        REFERENCES config_maps(config_map_id) ON DELETE RESTRICT,
    secret_id BIGINT
        REFERENCES secrets(secret_id) ON DELETE RESTRICT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pod_name_valid
        CHECK (validate_resource_name(name)),

    CONSTRAINT pod_image_valid
        CHECK (length(trim(container_image)) > 0),

    CONSTRAINT pod_labels_object
        CHECK (jsonb_typeof(labels) = 'object'),

    CONSTRAINT pod_status_valid
        CHECK (
            status IN (
                'Pending',
                'Running',
                'Succeeded',
                'Failed',
                'Unknown'
            )
        ),

    CONSTRAINT pod_namespace_name_unique
        UNIQUE(namespace_id, name)
);


/* =====================================================
   7. SERVICES
   ===================================================== */

CREATE TABLE IF NOT EXISTS services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id) ON DELETE CASCADE,
    name VARCHAR(63) NOT NULL,
    service_type VARCHAR(20) NOT NULL DEFAULT 'ClusterIP',
    selector JSONB NOT NULL,
    port INTEGER NOT NULL,
    target_port INTEGER NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT service_name_valid
        CHECK (validate_resource_name(name)),

    CONSTRAINT service_type_valid
        CHECK (
            service_type IN (
                'ClusterIP',
                'NodePort',
                'LoadBalancer'
            )
        ),

    CONSTRAINT service_port_valid
        CHECK (port BETWEEN 1 AND 65535),

    CONSTRAINT service_target_port_valid
        CHECK (target_port BETWEEN 1 AND 65535),

    CONSTRAINT service_selector_object
        CHECK (
            jsonb_typeof(selector) = 'object'
            AND selector <> '{}'::jsonb
        ),

    CONSTRAINT service_namespace_name_unique
        UNIQUE(namespace_id, name)
);


/* =====================================================
   8. INDEXES
   ===================================================== */

CREATE INDEX IF NOT EXISTS idx_pods_namespace_status
    ON pods(namespace_id, status);

CREATE INDEX IF NOT EXISTS idx_pods_deployment
    ON pods(deployment_id);

CREATE INDEX IF NOT EXISTS idx_pods_labels
    ON pods USING GIN(labels);

CREATE INDEX IF NOT EXISTS idx_services_selector
    ON services USING GIN(selector);

CREATE INDEX IF NOT EXISTS idx_deployments_selector
    ON deployments USING GIN(selector);


/* =====================================================
   9. DEPLOYMENT SCALING FUNCTION
   ===================================================== */

CREATE OR REPLACE FUNCTION scale_deployment(
    p_namespace TEXT,
    p_deployment TEXT,
    p_replicas INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_namespace_id BIGINT;
    v_deployment_id BIGINT;
    v_image TEXT;
    v_selector JSONB;
    v_current INTEGER;
    v_target INTEGER;
    v_pod_name TEXT;
    v_deleted INTEGER;
    v_inserted INTEGER;
BEGIN
    IF p_replicas IS NULL OR p_replicas NOT BETWEEN 0 AND 100 THEN
        RAISE EXCEPTION 'Replicas must be between 0 and 100';
    END IF;

    SELECT namespace_id
    INTO v_namespace_id
    FROM namespaces
    WHERE name = p_namespace;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Namespace does not exist: %', p_namespace;
    END IF;

    SELECT
        deployment_id,
        container_image,
        selector
    INTO
        v_deployment_id,
        v_image,
        v_selector
    FROM deployments
    WHERE namespace_id = v_namespace_id
      AND name = p_deployment
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment does not exist: %', p_deployment;
    END IF;

    SELECT COUNT(*)
    INTO v_current
    FROM pods
    WHERE deployment_id = v_deployment_id;

    v_target := p_replicas;

    IF v_current > v_target THEN
        WITH removed AS (
            SELECT pod_id
            FROM pods
            WHERE deployment_id = v_deployment_id
            ORDER BY pod_id DESC
            LIMIT (v_current - v_target)
        )
        DELETE FROM pods
        WHERE pod_id IN (SELECT pod_id FROM removed);

    ELSIF v_current < v_target THEN
        v_inserted := 0;

        WHILE v_current + v_inserted < v_target LOOP
            v_pod_name := p_deployment || '-' ||
                          (v_current + v_inserted)::TEXT;

            INSERT INTO pods (
                namespace_id,
                deployment_id,
                name,
                container_image,
                labels,
                status
            )
            VALUES (
                v_namespace_id,
                v_deployment_id,
                v_pod_name,
                v_image,
                v_selector,
                'Running'
            );

            v_inserted := v_inserted + 1;
        END LOOP;
    END IF;

    UPDATE deployments
    SET desired_replicas = p_replicas
    WHERE deployment_id = v_deployment_id;

    RETURN p_replicas;
END;
$$;


/* =====================================================
   10. SERVICE ENDPOINT VIEW
   ===================================================== */

CREATE OR REPLACE VIEW service_endpoints AS
SELECT
    s.service_id,
    s.name AS service_name,
    n.name AS namespace_name,
    p.pod_id,
    p.name AS pod_name,
    p.container_image,
    s.port,
    s.target_port
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
JOIN pods p
    ON p.namespace_id = s.namespace_id
   AND p.status = 'Running'
   AND p.labels @> s.selector;


/* =====================================================
   11. MASKED SECRET VIEW
   ===================================================== */

CREATE OR REPLACE VIEW masked_secrets AS
SELECT
    s.secret_id,
    n.name AS namespace_name,
    s.name AS secret_name,
    (
        SELECT jsonb_object_agg(key, '********')
        FROM jsonb_object_keys(s.secret_digests) AS keys(key)
    ) AS masked_data,
    s.created_at
FROM secrets s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id;


/* =====================================================
   12. SAMPLE DATA
   ===================================================== */

INSERT INTO namespaces(name)
VALUES ('default'), ('production')
ON CONFLICT (name) DO NOTHING;


INSERT INTO config_maps (
    namespace_id,
    name,
    data
)
SELECT
    namespace_id,
    'app-config',
    '{"APP_ENV":"production","LOG_LEVEL":"info"}'::jsonb
FROM namespaces
WHERE name = 'production'
ON CONFLICT (namespace_id, name) DO NOTHING;


/*
 * Demonstration only.
 * A plain SHA-256 digest is not a substitute for a
 * secure secrets manager or authenticated encryption.
 */

INSERT INTO secrets (
    namespace_id,
    name,
    secret_digests
)
SELECT
    namespace_id,
    'app-secret',
    jsonb_build_object(
        'API_KEY',
        encode(
            sha256(
                convert_to(
                    'example-sensitive-value',
                    'UTF8'
                )
            ),
            'hex'
        )
    )
FROM namespaces
WHERE name = 'production'
ON CONFLICT (namespace_id, name) DO NOTHING;


/* =====================================================
   13. CREATE DEPLOYMENT
   ===================================================== */

INSERT INTO deployments (
    namespace_id,
    name,
    container_image,
    desired_replicas,
    selector
)
SELECT
    namespace_id,
    'web',
    'nginx:1.27',
    3,
    '{"app":"web"}'::jsonb
FROM namespaces
WHERE name = 'production'
ON CONFLICT (namespace_id, name) DO NOTHING;


/* =====================================================
   14. CREATE SERVICE
   ===================================================== */

INSERT INTO services (
    namespace_id,
    name,
    service_type,
    selector,
    port,
    target_port
)
SELECT
    namespace_id,
    'web-service',
    'ClusterIP',
    '{"app":"web"}'::jsonb,
    80,
    80
FROM namespaces
WHERE name = 'production'
ON CONFLICT (namespace_id, name) DO NOTHING;


/* =====================================================
   15. SCALE DEPLOYMENT
   ===================================================== */

SELECT scale_deployment(
    'production',
    'web',
    4
);


/* =====================================================
   16. CREATE STANDALONE POD
   ===================================================== */

INSERT INTO pods (
    namespace_id,
    name,
    container_image,
    labels,
    status
)
SELECT
    namespace_id,
    'standalone-pod',
    'nginx:1.27',
    '{"app":"standalone"}'::jsonb,
    'Running'
FROM namespaces
WHERE name = 'default'
ON CONFLICT (namespace_id, name) DO NOTHING;


/* =====================================================
   17. VERIFICATION QUERIES
   ===================================================== */

-- Namespaces
SELECT name, created_at
FROM namespaces
ORDER BY name;

-- Pods
SELECT
    n.name AS namespace,
    p.name AS pod,
    p.container_image,
    p.status,
    p.labels
FROM pods p
JOIN namespaces n USING (namespace_id)
ORDER BY n.name, p.name;

-- Deployments
SELECT
    n.name AS namespace,
    d.name AS deployment,
    d.desired_replicas,
    COUNT(p.pod_id) AS actual_pods
FROM deployments d
JOIN namespaces n USING (namespace_id)
LEFT JOIN pods p USING (deployment_id)
GROUP BY n.name, d.name, d.desired_replicas;

-- Services and endpoints
SELECT *
FROM service_endpoints
ORDER BY service_name, pod_name;

-- ConfigMaps
SELECT
    n.name AS namespace,
    c.name,
    c.data
FROM config_maps c
JOIN namespaces n USING (namespace_id);

-- Masked Secrets
SELECT *
FROM masked_secrets;

COMMIT;
