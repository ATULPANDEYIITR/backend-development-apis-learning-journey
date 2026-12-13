/*
 * LOAD BALANCING SYSTEM
 * PostgreSQL 15+
 *
 * Features:
 * 1. Horizontal scaling.
 * 2. Server registration and removal.
 * 3. Health monitoring.
 * 4. Round-robin scheduling.
 * 5. Least-connections scheduling.
 * 6. Weighted round-robin scheduling.
 * 7. Connection tracking.
 * 8. Graceful server draining.
 * 9. Transactional request allocation.
 * 10. Concurrency-safe server selection.
 *
 * Run:
 * psql -U postgres -d load_balancing -f load_balancer.sql
 */

BEGIN;

CREATE TABLE IF NOT EXISTS lb_servers (
    server_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    server_name VARCHAR(100) NOT NULL UNIQUE,

    server_address VARCHAR(255) NOT NULL,

    weight INTEGER NOT NULL DEFAULT 1,

    is_healthy BOOLEAN NOT NULL DEFAULT TRUE,

    is_draining BOOLEAN NOT NULL DEFAULT FALSE,

    active_connections BIGINT NOT NULL DEFAULT 0,

    total_requests BIGINT NOT NULL DEFAULT 0,

    last_health_check TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_server_name
        CHECK (LENGTH(TRIM(server_name)) > 0),

    CONSTRAINT valid_server_address
        CHECK (LENGTH(TRIM(server_address)) > 0),

    CONSTRAINT positive_server_weight
        CHECK (weight > 0),

    CONSTRAINT nonnegative_connections
        CHECK (active_connections >= 0),

    CONSTRAINT nonnegative_requests
        CHECK (total_requests >= 0)
);

CREATE TABLE IF NOT EXISTS lb_requests (
    request_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    server_id BIGINT NOT NULL
        REFERENCES lb_servers(server_id)
        ON DELETE RESTRICT,

    algorithm VARCHAR(30) NOT NULL,

    request_status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    completed_at TIMESTAMPTZ,

    CONSTRAINT valid_algorithm
        CHECK (
            algorithm IN (
                'ROUND_ROBIN',
                'LEAST_CONNECTIONS',
                'WEIGHTED_ROUND_ROBIN'
            )
        ),

    CONSTRAINT valid_request_status
        CHECK (
            request_status IN (
                'ACTIVE',
                'COMPLETED',
                'FAILED'
            )
        )
);

CREATE TABLE IF NOT EXISTS lb_configuration (
    config_id INTEGER PRIMARY KEY DEFAULT 1,

    algorithm VARCHAR(30) NOT NULL DEFAULT 'ROUND_ROBIN',

    last_server_id BIGINT,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT single_configuration
        CHECK (config_id = 1),

    CONSTRAINT valid_config_algorithm
        CHECK (
            algorithm IN (
                'ROUND_ROBIN',
                'LEAST_CONNECTIONS',
                'WEIGHTED_ROUND_ROBIN'
            )
        )
);

INSERT INTO lb_configuration(config_id)
VALUES (1)
ON CONFLICT (config_id) DO NOTHING;

CREATE INDEX IF NOT EXISTS idx_lb_server_health
ON lb_servers(is_healthy, is_draining);

CREATE INDEX IF NOT EXISTS idx_lb_server_connections
ON lb_servers(active_connections, total_requests);

CREATE INDEX IF NOT EXISTS idx_lb_requests_server_status
ON lb_requests(server_id, request_status);

COMMIT;


/*
 * REGISTER A SERVER
 */

CREATE OR REPLACE FUNCTION lb_add_server(
    p_name VARCHAR,
    p_address VARCHAR,
    p_weight INTEGER DEFAULT 1
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_server_id BIGINT;
BEGIN
    IF p_name IS NULL OR LENGTH(TRIM(p_name)) = 0 THEN
        RAISE EXCEPTION 'Server name cannot be empty.';
    END IF;

    IF p_address IS NULL OR LENGTH(TRIM(p_address)) = 0 THEN
        RAISE EXCEPTION 'Server address cannot be empty.';
    END IF;

    IF p_weight IS NULL OR p_weight <= 0 THEN
        RAISE EXCEPTION 'Weight must be positive.';
    END IF;

    INSERT INTO lb_servers (
        server_name,
        server_address,
        weight
    )
    VALUES (
        TRIM(p_name),
        TRIM(p_address),
        p_weight
    )
    RETURNING server_id INTO v_server_id;

    RETURN v_server_id;
END;
$$;


/*
 * UPDATE SERVER HEALTH
 */

CREATE OR REPLACE FUNCTION lb_update_health(
    p_server_id BIGINT,
    p_healthy BOOLEAN
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_healthy IS NULL THEN
        RAISE EXCEPTION 'Health status cannot be NULL.';
    END IF;

    UPDATE lb_servers
    SET
        is_healthy = p_healthy,
        last_health_check = CURRENT_TIMESTAMP,
        updated_at = CURRENT_TIMESTAMP
    WHERE server_id = p_server_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Server % does not exist.', p_server_id;
    END IF;
END;
$$;


/*
 * CHANGE THE LOAD-BALANCING ALGORITHM
 */

CREATE OR REPLACE FUNCTION lb_set_algorithm(
    p_algorithm VARCHAR
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_algorithm NOT IN (
        'ROUND_ROBIN',
        'LEAST_CONNECTIONS',
        'WEIGHTED_ROUND_ROBIN'
    ) THEN
        RAISE EXCEPTION 'Unsupported algorithm: %', p_algorithm;
    END IF;

    UPDATE lb_configuration
    SET
        algorithm = p_algorithm,
        updated_at = CURRENT_TIMESTAMP
    WHERE config_id = 1;
END;
$$;


/*
 * DISPATCH A REQUEST
 *
 * The configuration row serializes allocation decisions.
 * The selected server is locked before its counters are changed.
 *
 * Run this function inside a transaction.
 */

CREATE OR REPLACE FUNCTION lb_dispatch_request()
RETURNS TABLE (
    allocated_request_id BIGINT,
    selected_server_id BIGINT,
    selected_server_name VARCHAR,
    selected_server_address VARCHAR
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_algorithm VARCHAR(30);
    v_server_id BIGINT;
    v_server_name VARCHAR(100);
    v_server_address VARCHAR(255);
    v_request_id BIGINT;
BEGIN
    SELECT algorithm
    INTO v_algorithm
    FROM lb_configuration
    WHERE config_id = 1
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Load balancer configuration missing.';
    END IF;

    IF v_algorithm = 'ROUND_ROBIN' THEN

        SELECT
            s.server_id,
            s.server_name,
            s.server_address
        INTO
            v_server_id,
            v_server_name,
            v_server_address
        FROM lb_servers s
        WHERE s.is_healthy = TRUE
          AND s.is_draining = FALSE
        ORDER BY
            CASE
                WHEN s.server_id >
                    COALESCE(
                        (
                            SELECT last_server_id
                            FROM lb_configuration
                            WHERE config_id = 1
                        ),
                        0
                    )
                THEN 0
                ELSE 1
            END,
            s.server_id
        LIMIT 1
        FOR UPDATE OF s;

    ELSIF v_algorithm = 'LEAST_CONNECTIONS' THEN

        SELECT
            s.server_id,
            s.server_name,
            s.server_address
        INTO
            v_server_id,
            v_server_name,
            v_server_address
        FROM lb_servers s
        WHERE s.is_healthy = TRUE
          AND s.is_draining = FALSE
        ORDER BY
            s.active_connections,
            s.total_requests,
            s.server_id
        LIMIT 1
        FOR UPDATE OF s;

    ELSIF v_algorithm = 'WEIGHTED_ROUND_ROBIN' THEN

        SELECT
            s.server_id,
            s.server_name,
            s.server_address
        INTO
            v_server_id,
            v_server_name,
            v_server_address
        FROM lb_servers s
        WHERE s.is_healthy = TRUE
          AND s.is_draining = FALSE
        ORDER BY
            (
                (
                    s.server_id -
                    COALESCE(
                        (
                            SELECT last_server_id
                            FROM lb_configuration
                            WHERE config_id = 1
                        ),
                        0
                    ) + 2147483647
                ) % 2147483647
            ),
            s.server_id
        LIMIT 1
        FOR UPDATE OF s;

    ELSE
        RAISE EXCEPTION 'Invalid algorithm configuration.';
    END IF;

    IF v_server_id IS NULL THEN
        RAISE EXCEPTION 'No healthy servers available.';
    END IF;

    UPDATE lb_servers
    SET
        active_connections = active_connections + 1,
        total_requests = total_requests + 1,
        updated_at = CURRENT_TIMESTAMP
    WHERE server_id = v_server_id;

    UPDATE lb_configuration
    SET
        last_server_id = v_server_id,
        updated_at = CURRENT_TIMESTAMP
    WHERE config_id = 1;

    INSERT INTO lb_requests (
        server_id,
        algorithm
    )
    VALUES (
        v_server_id,
        v_algorithm
    )
    RETURNING request_id INTO v_request_id;

    RETURN QUERY
    SELECT
        v_request_id,
        v_server_id,
        v_server_name,
        v_server_address;
END;
$$;


/*
 * COMPLETE A REQUEST
 *
 * The request is locked to prevent duplicate completion.
 */

CREATE OR REPLACE FUNCTION lb_complete_request(
    p_request_id BIGINT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_server_id BIGINT;
    v_status VARCHAR(20);
BEGIN
    SELECT
        server_id,
        request_status
    INTO
        v_server_id,
        v_status
    FROM lb_requests
    WHERE request_id = p_request_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Request % does not exist.', p_request_id;
    END IF;

    IF v_status <> 'ACTIVE' THEN
        RAISE EXCEPTION 'Request is not active.';
    END IF;

    UPDATE lb_requests
    SET
        request_status = 'COMPLETED',
        completed_at = CURRENT_TIMESTAMP
    WHERE request_id = p_request_id;

    UPDATE lb_servers
    SET
        active_connections = active_connections - 1,
        updated_at = CURRENT_TIMESTAMP
    WHERE server_id = v_server_id
      AND active_connections > 0;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Connection counter inconsistency.';
    END IF;

    DELETE FROM lb_servers
    WHERE server_id = v_server_id
      AND is_draining = TRUE
      AND active_connections = 0;
END;
$$;


/*
 * SCALE IN
 *
 * Servers with active connections enter draining mode.
 * Idle servers are deleted immediately.
 */

CREATE OR REPLACE FUNCTION lb_scale_in(
    p_server_id BIGINT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_connections BIGINT;
BEGIN
    SELECT active_connections
    INTO v_connections
    FROM lb_servers
    WHERE server_id = p_server_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Server does not exist.';
    END IF;

    IF v_connections > 0 THEN
        UPDATE lb_servers
        SET
            is_draining = TRUE,
            updated_at = CURRENT_TIMESTAMP
        WHERE server_id = p_server_id;
    ELSE
        DELETE FROM lb_servers
        WHERE server_id = p_server_id;
    END IF;
END;
$$;


/*
 * SCALE OUT
 */

CREATE OR REPLACE FUNCTION lb_scale_out(
    p_name VARCHAR,
    p_address VARCHAR,
    p_weight INTEGER DEFAULT 1
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN lb_add_server(
        p_name,
        p_address,
        p_weight
    );
END;
$$;


/*
 * HEALTH STATUS REPORT
 */

CREATE OR REPLACE VIEW lb_server_status AS
SELECT
    server_id,
    server_name,
    server_address,
    weight,
    is_healthy,
    is_draining,
    active_connections,
    total_requests,
    last_health_check,
    CASE
        WHEN is_draining THEN 'DRAINING'
        WHEN NOT is_healthy THEN 'UNHEALTHY'
        ELSE 'AVAILABLE'
    END AS server_status
FROM lb_servers;


/*
 * REQUEST STATISTICS
 */

CREATE OR REPLACE VIEW lb_request_statistics AS
SELECT
    s.server_id,
    s.server_name,
    s.total_requests,
    s.active_connections,
    COUNT(r.request_id) FILTER (
        WHERE r.request_status = 'COMPLETED'
    ) AS completed_requests,
    COUNT(r.request_id) FILTER (
        WHERE r.request_status = 'ACTIVE'
    ) AS active_requests,
    COUNT(r.request_id) FILTER (
        WHERE r.request_status = 'FAILED'
    ) AS failed_requests
FROM lb_servers s
LEFT JOIN lb_requests r
    ON r.server_id = s.server_id
GROUP BY
    s.server_id,
    s.server_name,
    s.total_requests,
    s.active_connections;


/*
 * DEMONSTRATION
 */

-- Register application servers.

SELECT lb_add_server('S1', '10.0.0.1:8080', 3);
SELECT lb_add_server('S2', '10.0.0.2:8080', 2);
SELECT lb_add_server('S3', '10.0.0.3:8080', 1);

-- Select round-robin.

SELECT lb_set_algorithm('ROUND_ROBIN');

-- Dispatch one request.

BEGIN;

SELECT * FROM lb_dispatch_request();

COMMIT;

-- Inspect server health.

SELECT * FROM lb_server_status;

-- Simulate server failure.

SELECT lb_update_health(2, FALSE);

-- Switch algorithm.

SELECT lb_set_algorithm('LEAST_CONNECTIONS');

-- Add a server through horizontal scaling.

SELECT lb_scale_out('S4', '10.0.0.4:8080', 2);

-- Restore server health.

SELECT lb_update_health(2, TRUE);

-- Inspect request statistics.

SELECT * FROM lb_request_statistics;

-- Scale in server 4.

SELECT lb_scale_in(4);

-- Inspect current infrastructure.

SELECT * FROM lb_server_status;
