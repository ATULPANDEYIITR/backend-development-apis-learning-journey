/*
===============================================================================
PROJECT: CLOUD DEPLOYMENT MANAGEMENT
DATABASE: PostgreSQL 15+
PURPOSE:
    Manage API deployment records, managed database configurations,
    environment settings, deployment history and deployment validation.

SECURITY:
    - Never store plaintext database passwords.
    - Never store application secret values.
    - Store references to external secret managers.
    - Restrict deployment operations through database permissions.
===============================================================================
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS cloud_deployment;

SET search_path TO cloud_deployment, public;


/*
===============================================================================
1. ENUM TYPES
===============================================================================
*/

CREATE TYPE deployment_environment AS ENUM (
    'development',
    'staging',
    'production'
);

CREATE TYPE deployment_status AS ENUM (
    'pending',
    'validating',
    'ready',
    'deploying',
    'deployed',
    'failed',
    'rolled_back'
);

CREATE TYPE database_engine AS ENUM (
    'postgresql'
);


/*
===============================================================================
2. APPLICATION REGISTRY
===============================================================================
*/

CREATE TABLE applications (
    application_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    app_name VARCHAR(49) NOT NULL UNIQUE,

    description TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_app_name CHECK (
        app_name ~ '^[a-z][a-z0-9-]{1,48}$'
    ),

    CONSTRAINT valid_description CHECK (
        description IS NULL OR length(description) <= 2000
    )
);


/*
===============================================================================
3. MANAGED DATABASE REGISTRY
===============================================================================
*/

CREATE TABLE managed_databases (
    database_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id)
        ON DELETE CASCADE,

    provider VARCHAR(100) NOT NULL,

    engine database_engine NOT NULL DEFAULT 'postgresql',

    database_host VARCHAR(255) NOT NULL,

    database_port INTEGER NOT NULL DEFAULT 5432,

    database_name VARCHAR(128) NOT NULL,

    database_username VARCHAR(128) NOT NULL,

    ssl_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    secret_reference TEXT NOT NULL,

    backup_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    backup_retention_days INTEGER NOT NULL DEFAULT 7,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_database_port CHECK (
        database_port BETWEEN 1 AND 65535
    ),

    CONSTRAINT valid_database_name CHECK (
        database_name ~ '^[a-zA-Z0-9_]+$'
    ),

    CONSTRAINT valid_database_username CHECK (
        database_username ~ '^[a-zA-Z0-9_]+$'
    ),

    CONSTRAINT valid_backup_retention CHECK (
        backup_retention_days BETWEEN 1 AND 365
    ),

    CONSTRAINT nonempty_provider CHECK (
        length(trim(provider)) > 0
    ),

    CONSTRAINT nonempty_host CHECK (
        length(trim(database_host)) > 0
    ),

    CONSTRAINT nonempty_secret_reference CHECK (
        length(trim(secret_reference)) > 0
    ),

    CONSTRAINT unique_database_per_application UNIQUE (
        application_id,
        database_name
    )
);


/*
===============================================================================
4. API DEPLOYMENT CONFIGURATION
===============================================================================
*/

CREATE TABLE api_deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id)
        ON DELETE CASCADE,

    database_id BIGINT
        REFERENCES managed_databases(database_id)
        ON DELETE SET NULL,

    environment deployment_environment NOT NULL,

    container_image VARCHAR(512) NOT NULL,

    container_port INTEGER NOT NULL,

    replica_count INTEGER NOT NULL DEFAULT 1,

    health_check_path VARCHAR(255) NOT NULL DEFAULT '/health',

    https_enabled BOOLEAN NOT NULL DEFAULT TRUE,

    deployment_status deployment_status NOT NULL DEFAULT 'pending',

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    deployed_at TIMESTAMPTZ,

    CONSTRAINT valid_container_port CHECK (
        container_port BETWEEN 1 AND 65535
    ),

    CONSTRAINT valid_replica_count CHECK (
        replica_count BETWEEN 1 AND 100
    ),

    CONSTRAINT valid_image CHECK (
        length(trim(container_image)) > 0
    ),

    CONSTRAINT valid_health_path CHECK (
        health_check_path LIKE '/%'
        AND health_check_path NOT LIKE '//%'
    ),

    CONSTRAINT unique_environment_deployment UNIQUE (
        application_id,
        environment
    )
);


/*
===============================================================================
5. ENVIRONMENT VARIABLE REGISTRY
===============================================================================
*/

CREATE TABLE environment_variables (
    variable_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES api_deployments(deployment_id)
        ON DELETE CASCADE,

    variable_name VARCHAR(128) NOT NULL,

    variable_type VARCHAR(20) NOT NULL DEFAULT 'plain',

    variable_value TEXT,

    secret_reference TEXT,

    is_required BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_variable_name CHECK (
        variable_name ~ '^[A-Z][A-Z0-9_]{0,127}$'
    ),

    CONSTRAINT valid_variable_type CHECK (
        variable_type IN ('plain', 'secret')
    ),

    CONSTRAINT valid_variable_storage CHECK (
        (
            variable_type = 'plain'
            AND variable_value IS NOT NULL
            AND secret_reference IS NULL
        )
        OR
        (
            variable_type = 'secret'
            AND variable_value IS NULL
            AND secret_reference IS NOT NULL
        )
    ),

    CONSTRAINT unique_variable_per_deployment UNIQUE (
        deployment_id,
        variable_name
    )
);


/*
===============================================================================
6. CORS ORIGIN REGISTRY
===============================================================================
*/

CREATE TABLE allowed_origins (
    origin_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES api_deployments(deployment_id)
        ON DELETE CASCADE,

    origin TEXT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_origin CHECK (
        origin ~ '^https?://[^/?#@[:space:]]+/?$'
    ),

    CONSTRAINT unique_origin_per_deployment UNIQUE (
        deployment_id,
        origin
    )
);


/*
===============================================================================
7. DEPLOYMENT EVENT HISTORY
===============================================================================
*/

CREATE TABLE deployment_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES api_deployments(deployment_id)
        ON DELETE CASCADE,

    previous_status deployment_status,

    new_status deployment_status NOT NULL,

    event_message TEXT,

    occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);


/*
===============================================================================
8. AUTOMATIC UPDATED_AT MANAGEMENT
===============================================================================
*/

CREATE OR REPLACE FUNCTION update_modified_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$;

CREATE TRIGGER applications_updated_at
BEFORE UPDATE ON applications
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();


/*
===============================================================================
9. DEPLOYMENT STATUS AUDIT
===============================================================================
*/

CREATE OR REPLACE FUNCTION audit_deployment_status()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO deployment_events (
            deployment_id,
            previous_status,
            new_status,
            event_message
        )
        VALUES (
            NEW.deployment_id,
            NULL,
            NEW.deployment_status,
            'Deployment record created'
        );

    ELSIF OLD.deployment_status IS DISTINCT FROM NEW.deployment_status THEN
        INSERT INTO deployment_events (
            deployment_id,
            previous_status,
            new_status,
            event_message
        )
        VALUES (
            NEW.deployment_id,
            OLD.deployment_status,
            NEW.deployment_status,
            'Deployment status changed'
        );
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER deployment_status_audit
AFTER INSERT OR UPDATE OF deployment_status
ON api_deployments
FOR EACH ROW
EXECUTE FUNCTION audit_deployment_status();


/*
===============================================================================
10. PRODUCTION DEPLOYMENT VALIDATION
===============================================================================
*/

CREATE OR REPLACE FUNCTION validate_production_deployment(
    p_deployment_id BIGINT
)
RETURNS TABLE (
    validation_passed BOOLEAN,
    validation_message TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    deployment_record RECORD;
    secret_count INTEGER;
    origin_count INTEGER;
    invalid_origin_count INTEGER;
BEGIN

    SELECT
        d.deployment_id,
        d.environment,
        d.container_image,
        d.https_enabled,
        d.database_id,
        db.ssl_enabled
    INTO deployment_record
    FROM api_deployments d
    LEFT JOIN managed_databases db
        ON db.database_id = d.database_id
    WHERE d.deployment_id = p_deployment_id;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Deployment does not exist';
        RETURN;
    END IF;

    SELECT COUNT(*)
    INTO secret_count
    FROM environment_variables
    WHERE deployment_id = p_deployment_id
      AND variable_type = 'secret'
      AND secret_reference IS NOT NULL;

    SELECT COUNT(*)
    INTO origin_count
    FROM allowed_origins
    WHERE deployment_id = p_deployment_id;

    SELECT COUNT(*)
    INTO invalid_origin_count
    FROM allowed_origins
    WHERE deployment_id = p_deployment_id
      AND origin !~ '^https://[^/?#@[:space:]]+/?$';

    IF deployment_record.environment = 'production' THEN

        IF deployment_record.https_enabled IS NOT TRUE THEN
            RETURN QUERY
            SELECT FALSE, 'Production requires HTTPS';
            RETURN;
        END IF;

        IF deployment_record.container_image ~ ':latest$' THEN
            RETURN QUERY
            SELECT FALSE, 'Production requires a pinned image version';
            RETURN;
        END IF;

        IF deployment_record.database_id IS NULL THEN
            RETURN QUERY
            SELECT FALSE, 'Production requires a managed database';
            RETURN;
        END IF;

        IF deployment_record.ssl_enabled IS NOT TRUE THEN
            RETURN QUERY
            SELECT FALSE, 'Production database requires SSL';
            RETURN;
        END IF;

        IF secret_count = 0 THEN
            RETURN QUERY
            SELECT FALSE, 'Production requires external secret references';
            RETURN;
        END IF;

        IF origin_count = 0 OR invalid_origin_count > 0 THEN
            RETURN QUERY
            SELECT FALSE, 'Production requires valid HTTPS CORS origins';
            RETURN;
        END IF;

        IF EXISTS (
            SELECT 1
            FROM allowed_origins
            WHERE deployment_id = p_deployment_id
              AND origin = '*'
        ) THEN
            RETURN QUERY
            SELECT FALSE, 'Wildcard CORS is forbidden';
            RETURN;
        END IF;

    END IF;

    RETURN QUERY
    SELECT TRUE, 'Deployment configuration passed validation';

END;
$$;


/*
===============================================================================
11. OPERATIONAL INDEXES
===============================================================================
*/

CREATE INDEX idx_deployments_environment
ON api_deployments(environment);

CREATE INDEX idx_deployments_status
ON api_deployments(deployment_status);

CREATE INDEX idx_deployments_application
ON api_deployments(application_id);

CREATE INDEX idx_database_application
ON managed_databases(application_id);

CREATE INDEX idx_environment_deployment
ON environment_variables(deployment_id);

CREATE INDEX idx_events_deployment_time
ON deployment_events(deployment_id, occurred_at DESC);


/*
===============================================================================
12. DEPLOYMENT READINESS VIEW
===============================================================================
*/

CREATE OR REPLACE VIEW deployment_readiness AS
SELECT
    d.deployment_id,
    a.app_name,
    d.environment,
    d.container_image,
    d.container_port,
    d.replica_count,
    d.deployment_status,
    d.https_enabled,
    db.engine AS database_engine,
    db.database_host,
    db.database_name,
    db.ssl_enabled AS database_ssl_enabled,
    db.backup_enabled,
    db.backup_retention_days,
    d.created_at,
    d.deployed_at
FROM api_deployments d
JOIN applications a
    ON a.application_id = d.application_id
LEFT JOIN managed_databases db
    ON db.database_id = d.database_id;


/*
===============================================================================
13. EXAMPLE APPLICATION REGISTRATION
===============================================================================
*/

INSERT INTO applications (
    app_name,
    description
)
VALUES (
    'cloud-api-platform',
    'API deployment platform with managed PostgreSQL'
)
ON CONFLICT (app_name) DO NOTHING;


/*
===============================================================================
14. EXAMPLE QUERY
===============================================================================
*/

-- View registered applications and deployment readiness.
-- SELECT * FROM deployment_readiness;

-- Validate a deployment after supplying its deployment ID.
-- SELECT * FROM validate_production_deployment(1);

-- Review deployment history.
-- SELECT * FROM deployment_events ORDER BY occurred_at DESC;

COMMIT;

/*
===============================================================================
END OF CLOUD DEPLOYMENT MANAGEMENT DATABASE SCRIPT
===============================================================================
*/
