-- ============================================================
-- GRPC SERVICE REGISTRY AND RPC EXECUTION MODEL
-- PostgreSQL 18 compatible
--
-- Models:
-- Protocol contracts
-- Services and RPC methods
-- Client and server applications
-- Service instances
-- Unary and streaming calls
-- Protocol message schemas
-- Request and response messages
-- Metadata
-- Deadlines and cancellation
-- Status codes
-- Streaming message sequences
-- Authorization and audit events
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS grpc_platform;

SET search_path TO grpc_platform, public;

-- ============================================================
-- 1. ENUMERATIONS
-- ============================================================

CREATE TYPE rpc_method_type AS ENUM (
    'UNARY',
    'SERVER_STREAMING',
    'CLIENT_STREAMING',
    'BIDI_STREAMING'
);

CREATE TYPE rpc_call_state AS ENUM (
    'CREATED',
    'ACTIVE',
    'COMPLETED',
    'FAILED',
    'CANCELLED',
    'DEADLINE_EXCEEDED'
);

CREATE TYPE rpc_status_code AS ENUM (
    'OK',
    'CANCELLED',
    'INVALID_ARGUMENT',
    'DEADLINE_EXCEEDED',
    'NOT_FOUND',
    'PERMISSION_DENIED',
    'RESOURCE_EXHAUSTED',
    'UNIMPLEMENTED',
    'INTERNAL',
    'UNAVAILABLE'
);

CREATE TYPE instance_state AS ENUM (
    'STARTING',
    'HEALTHY',
    'UNHEALTHY',
    'DRAINING',
    'STOPPED'
);

CREATE TYPE message_direction AS ENUM (
    'REQUEST',
    'RESPONSE'
);

-- ============================================================
-- 2. SERVICE OWNERS
-- ============================================================

CREATE TABLE service_owners (
    owner_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    owner_name VARCHAR(120) NOT NULL UNIQUE,
    contact_email VARCHAR(255) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_owner_email
        CHECK (POSITION('@' IN contact_email) > 1)
);

-- ============================================================
-- 3. PROTOCOL BUFFER CONTRACTS
-- ============================================================

CREATE TABLE proto_contracts (
    contract_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    contract_name VARCHAR(150) NOT NULL,

    package_name VARCHAR(200) NOT NULL,

    version VARCHAR(30) NOT NULL,

    source_definition TEXT NOT NULL,

    checksum VARCHAR(128) NOT NULL,

    backward_compatible BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (package_name, contract_name, version),

    CONSTRAINT valid_contract_checksum
        CHECK (LENGTH(checksum) >= 16),

    CONSTRAINT valid_contract_source
        CHECK (LENGTH(TRIM(source_definition)) > 0)
);

-- ============================================================
-- 4. MESSAGE SCHEMAS
-- ============================================================

CREATE TABLE proto_messages (
    message_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    contract_id BIGINT NOT NULL
        REFERENCES proto_contracts(contract_id),

    message_name VARCHAR(150) NOT NULL,

    UNIQUE (contract_id, message_name)
);

CREATE TABLE proto_fields (
    field_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    message_id BIGINT NOT NULL
        REFERENCES proto_messages(message_id)
        ON DELETE CASCADE,

    field_name VARCHAR(150) NOT NULL,

    field_number INTEGER NOT NULL,

    protobuf_type VARCHAR(40) NOT NULL,

    repeated BOOLEAN NOT NULL DEFAULT FALSE,

    optional_field BOOLEAN NOT NULL DEFAULT FALSE,

    UNIQUE (message_id, field_name),

    UNIQUE (message_id, field_number),

    CONSTRAINT valid_field_number
        CHECK (
            field_number BETWEEN 1 AND 536870911
            AND field_number NOT BETWEEN 19000 AND 19999
        )
);

-- ============================================================
-- 5. SERVICES
-- ============================================================

CREATE TABLE rpc_services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    owner_id BIGINT NOT NULL
        REFERENCES service_owners(owner_id),

    contract_id BIGINT NOT NULL
        REFERENCES proto_contracts(contract_id),

    service_name VARCHAR(150) NOT NULL,

    package_name VARCHAR(200) NOT NULL,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (package_name, service_name)
);

-- ============================================================
-- 6. RPC METHOD DEFINITIONS
-- ============================================================

CREATE TABLE rpc_methods (
    method_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES rpc_services(service_id)
        ON DELETE CASCADE,

    method_name VARCHAR(150) NOT NULL,

    request_message_id BIGINT NOT NULL
        REFERENCES proto_messages(message_id),

    response_message_id BIGINT NOT NULL
        REFERENCES proto_messages(message_id),

    method_type rpc_method_type NOT NULL,

    client_streaming BOOLEAN
        GENERATED ALWAYS AS (
            method_type IN ('CLIENT_STREAMING', 'BIDI_STREAMING')
        ) STORED,

    server_streaming BOOLEAN
        GENERATED ALWAYS AS (
            method_type IN ('SERVER_STREAMING', 'BIDI_STREAMING')
        ) STORED,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    maximum_message_bytes INTEGER NOT NULL DEFAULT 4194304,

    UNIQUE (service_id, method_name),

    CONSTRAINT valid_message_limit
        CHECK (maximum_message_bytes BETWEEN 1 AND 67108864)
);

CREATE INDEX idx_rpc_methods_service
    ON rpc_methods(service_id, enabled);

-- ============================================================
-- 7. APPLICATIONS
-- ============================================================

CREATE TABLE rpc_applications (
    application_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_name VARCHAR(150) NOT NULL UNIQUE,

    application_type VARCHAR(20) NOT NULL,

    principal_name VARCHAR(150) NOT NULL UNIQUE,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_application_type
        CHECK (
            application_type IN ('CLIENT', 'SERVER', 'GATEWAY')
        )
);

-- ============================================================
-- 8. SERVICE INSTANCES
-- ============================================================

CREATE TABLE service_instances (
    instance_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES rpc_services(service_id),

    application_id BIGINT NOT NULL
        REFERENCES rpc_applications(application_id),

    endpoint VARCHAR(255) NOT NULL,

    region VARCHAR(80) NOT NULL,

    state instance_state NOT NULL DEFAULT 'STARTING',

    active_calls INTEGER NOT NULL DEFAULT 0,

    last_health_check TIMESTAMPTZ,

    registered_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (service_id, endpoint),

    CONSTRAINT valid_active_calls
        CHECK (active_calls >= 0)
);

CREATE INDEX idx_healthy_instances
    ON service_instances(service_id, region)
    WHERE state = 'HEALTHY';

-- ============================================================
-- 9. ACCESS POLICIES
-- ============================================================

CREATE TABLE rpc_access_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES rpc_applications(application_id),

    method_id BIGINT NOT NULL
        REFERENCES rpc_methods(method_id),

    can_invoke BOOLEAN NOT NULL DEFAULT FALSE,

    valid_from TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    valid_until TIMESTAMPTZ,

    UNIQUE (application_id, method_id),

    CONSTRAINT valid_policy_period
        CHECK (
            valid_until IS NULL OR valid_until > valid_from
        )
);

-- ============================================================
-- 10. RPC CALL RECORDS
-- ============================================================

CREATE TABLE rpc_calls (
    call_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    method_id BIGINT NOT NULL
        REFERENCES rpc_methods(method_id),

    client_application_id BIGINT NOT NULL
        REFERENCES rpc_applications(application_id),

    instance_id BIGINT
        REFERENCES service_instances(instance_id),

    state rpc_call_state NOT NULL DEFAULT 'CREATED',

    status rpc_status_code,

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    deadline_at TIMESTAMPTZ NOT NULL,

    completed_at TIMESTAMPTZ,

    duration_ms NUMERIC(14, 3),

    request_bytes BIGINT NOT NULL DEFAULT 0,

    response_bytes BIGINT NOT NULL DEFAULT 0,

    error_message TEXT,

    CONSTRAINT valid_call_deadline
        CHECK (deadline_at > started_at),

    CONSTRAINT valid_call_bytes
        CHECK (
            request_bytes >= 0
            AND response_bytes >= 0
        ),

    CONSTRAINT valid_call_completion
        CHECK (
            completed_at IS NULL
            OR completed_at >= started_at
        )
);

CREATE INDEX idx_rpc_calls_method_time
    ON rpc_calls(method_id, started_at DESC);

CREATE INDEX idx_rpc_calls_state
    ON rpc_calls(state, started_at DESC);

CREATE INDEX idx_rpc_calls_client
    ON rpc_calls(client_application_id, started_at DESC);

-- ============================================================
-- 11. REQUEST AND RESPONSE MESSAGES
-- ============================================================

CREATE TABLE rpc_messages (
    message_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    call_id BIGINT NOT NULL
        REFERENCES rpc_calls(call_id)
        ON DELETE CASCADE,

    direction message_direction NOT NULL,

    sequence_number INTEGER NOT NULL,

    payload BYTEA NOT NULL,

    payload_size INTEGER
        GENERATED ALWAYS AS (OCTET_LENGTH(payload)) STORED,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (call_id, direction, sequence_number),

    CONSTRAINT valid_sequence_number
        CHECK (sequence_number >= 0),

    CONSTRAINT maximum_payload_size
        CHECK (OCTET_LENGTH(payload) <= 67108864)
);

CREATE INDEX idx_rpc_messages_call
    ON rpc_messages(call_id, direction, sequence_number);

-- ============================================================
-- 12. RPC METADATA
-- ============================================================

CREATE TABLE rpc_metadata (
    metadata_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    call_id BIGINT NOT NULL
        REFERENCES rpc_calls(call_id)
        ON DELETE CASCADE,

    metadata_key VARCHAR(200) NOT NULL,

    metadata_value VARCHAR(2048) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (call_id, metadata_key),

    CONSTRAINT valid_metadata_key
        CHECK (metadata_key ~ '^[a-z0-9_.-]+$')
);

-- ============================================================
-- 13. AUDIT EVENTS
-- ============================================================

CREATE TABLE rpc_audit_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    call_id BIGINT
        REFERENCES rpc_calls(call_id),

    application_id BIGINT
        REFERENCES rpc_applications(application_id),

    event_type VARCHAR(80) NOT NULL,

    event_details JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_rpc_audit_events_time
    ON rpc_audit_events(created_at DESC);

-- ============================================================
-- 14. CALL VALIDATION FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_rpc_call()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_method_enabled BOOLEAN;
    v_method_limit INTEGER;
    v_client_enabled BOOLEAN;
    v_policy_allowed BOOLEAN;
BEGIN
    SELECT
        m.enabled,
        m.maximum_message_bytes
    INTO
        v_method_enabled,
        v_method_limit
    FROM rpc_methods m
    WHERE m.method_id = NEW.method_id;

    IF NOT FOUND OR NOT v_method_enabled THEN
        RAISE EXCEPTION 'RPC method is unavailable'
            USING ERRCODE = '23514';
    END IF;

    SELECT enabled
    INTO v_client_enabled
    FROM rpc_applications
    WHERE application_id = NEW.client_application_id;

    IF NOT FOUND OR NOT v_client_enabled THEN
        RAISE EXCEPTION 'Client application is disabled'
            USING ERRCODE = '23514';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM rpc_access_policies p
        WHERE p.application_id = NEW.client_application_id
          AND p.method_id = NEW.method_id
          AND p.can_invoke = TRUE
          AND p.valid_from <= NEW.started_at
          AND (
              p.valid_until IS NULL
              OR p.valid_until > NEW.started_at
          )
    )
    INTO v_policy_allowed;

    IF NOT v_policy_allowed THEN
        RAISE EXCEPTION 'Application is not authorized'
            USING ERRCODE = '42501';
    END IF;

    IF NEW.deadline_at <= NEW.started_at THEN
        RAISE EXCEPTION 'Deadline must follow call start'
            USING ERRCODE = '23514';
    END IF;

    IF NEW.request_bytes > v_method_limit THEN
        RAISE EXCEPTION 'Request exceeds method message limit'
            USING ERRCODE = '54000';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_rpc_call
BEFORE INSERT ON rpc_calls
FOR EACH ROW
EXECUTE FUNCTION validate_rpc_call();

-- ============================================================
-- 15. CALL STATE TRANSITION VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_call_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.state = NEW.state THEN
        RETURN NEW;
    END IF;

    IF OLD.state = 'CREATED'
       AND NEW.state IN ('ACTIVE', 'CANCELLED',
                         'FAILED', 'DEADLINE_EXCEEDED') THEN
        RETURN NEW;
    END IF;

    IF OLD.state = 'ACTIVE'
       AND NEW.state IN ('COMPLETED', 'FAILED',
                         'CANCELLED', 'DEADLINE_EXCEEDED') THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION
        'Invalid RPC state transition: % -> %',
        OLD.state,
        NEW.state
        USING ERRCODE = '23514';
END;
$$;

CREATE TRIGGER trg_call_state_transition
BEFORE UPDATE OF state ON rpc_calls
FOR EACH ROW
EXECUTE FUNCTION validate_call_transition();

-- ============================================================
-- 16. CALL COMPLETION AND DURATION
-- ============================================================

CREATE OR REPLACE FUNCTION finalize_rpc_call()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.state IN (
        'COMPLETED',
        'FAILED',
        'CANCELLED',
        'DEADLINE_EXCEEDED'
    ) THEN
        NEW.completed_at := COALESCE(
            NEW.completed_at,
            NOW()
        );

        NEW.duration_ms := GREATEST(
            0,
            EXTRACT(
                EPOCH FROM (
                    NEW.completed_at - NEW.started_at
                )
            ) * 1000
        );
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_finalize_rpc_call
BEFORE UPDATE ON rpc_calls
FOR EACH ROW
EXECUTE FUNCTION finalize_rpc_call();

-- ============================================================
-- 17. STREAMING METHOD VALIDATION
-- ============================================================

CREATE OR REPLACE FUNCTION validate_stream_message()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_type rpc_method_type;
    v_state rpc_call_state;
    v_limit INTEGER;
    v_count BIGINT;
BEGIN
    SELECT
        m.method_type,
        c.state,
        m.maximum_message_bytes
    INTO
        v_type,
        v_state,
        v_limit
    FROM rpc_calls c
    JOIN rpc_methods m
      ON m.method_id = c.method_id
    WHERE c.call_id = NEW.call_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'RPC call not found';
    END IF;

    IF v_state NOT IN ('CREATED', 'ACTIVE') THEN
        RAISE EXCEPTION 'Cannot add messages to a terminal call';
    END IF;

    IF OCTET_LENGTH(NEW.payload) > v_limit THEN
        RAISE EXCEPTION 'Message exceeds configured method limit';
    END IF;

    IF NEW.direction = 'REQUEST'
       AND v_type NOT IN (
           'CLIENT_STREAMING',
           'BIDI_STREAMING'
       ) THEN

        SELECT COUNT(*)
        INTO v_count
        FROM rpc_messages
        WHERE call_id = NEW.call_id
          AND direction = 'REQUEST';

        IF v_count >= 1 THEN
            RAISE EXCEPTION
                'Multiple request messages require client streaming';
        END IF;
    END IF;

    IF NEW.direction = 'RESPONSE'
       AND v_type NOT IN (
           'SERVER_STREAMING',
           'BIDI_STREAMING'
       ) THEN

        SELECT COUNT(*)
        INTO v_count
        FROM rpc_messages
        WHERE call_id = NEW.call_id
          AND direction = 'RESPONSE';

        IF v_count >= 1 THEN
            RAISE EXCEPTION
                'Multiple responses require server streaming';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_stream_message
BEFORE INSERT ON rpc_messages
FOR EACH ROW
EXECUTE FUNCTION validate_stream_message();

-- ============================================================
-- 18. SERVICE REGISTRY VIEW
-- ============================================================

CREATE OR REPLACE VIEW v_rpc_service_registry AS
SELECT
    s.service_id,
    s.package_name,
    s.service_name,
    s.enabled AS service_enabled,
    m.method_id,
    m.method_name,
    m.method_type,
    m.client_streaming,
    m.server_streaming,
    m.maximum_message_bytes,
    c.contract_name,
    c.version AS contract_version
FROM rpc_services s
JOIN proto_contracts c
    ON c.contract_id = s.contract_id
JOIN rpc_methods m
    ON m.service_id = s.service_id;

-- ============================================================
-- 19. MERGE-STYLE CALL ELIGIBILITY REPORT
-- ============================================================

CREATE OR REPLACE VIEW v_rpc_call_health AS
SELECT
    c.call_id,
    s.service_name,
    m.method_name,
    m.method_type,
    a.application_name AS client,
    c.state,
    c.status,
    c.duration_ms,
    c.request_bytes,
    c.response_bytes,
    c.started_at,
    c.deadline_at,
    i.endpoint,
    i.state AS instance_state
FROM rpc_calls c
JOIN rpc_methods m
    ON m.method_id = c.method_id
JOIN rpc_services s
    ON s.service_id = m.service_id
JOIN rpc_applications a
    ON a.application_id = c.client_application_id
LEFT JOIN service_instances i
    ON i.instance_id = c.instance_id;

-- ============================================================
-- 20. REPORTING FUNCTION
-- ============================================================

CREATE OR REPLACE FUNCTION rpc_method_statistics(
    p_from TIMESTAMPTZ,
    p_until TIMESTAMPTZ
)
RETURNS TABLE (
    method_name VARCHAR,
    total_calls BIGINT,
    successful_calls BIGINT,
    failed_calls BIGINT,
    average_duration_ms NUMERIC
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        m.method_name::VARCHAR,
        COUNT(c.call_id),
        COUNT(c.call_id) FILTER (
            WHERE c.state = 'COMPLETED'
        ),
        COUNT(c.call_id) FILTER (
            WHERE c.state IN (
                'FAILED',
                'CANCELLED',
                'DEADLINE_EXCEEDED'
            )
        ),
        ROUND(AVG(c.duration_ms), 3)
    FROM rpc_methods m
    LEFT JOIN rpc_calls c
        ON c.method_id = m.method_id
       AND c.started_at >= p_from
       AND c.started_at < p_until
    GROUP BY m.method_id, m.method_name
    ORDER BY m.method_name;
$$;

-- ============================================================
-- 21. WORKFLOW PROCESSING PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE expire_overdue_calls()
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE rpc_calls
    SET
        state = 'DEADLINE_EXCEEDED',
        status = 'DEADLINE_EXCEEDED',
        error_message = 'RPC deadline exceeded'
    WHERE state IN ('CREATED', 'ACTIVE')
      AND deadline_at < NOW();

    INSERT INTO rpc_audit_events (
        event_type,
        event_details
    )
    VALUES (
        'DEADLINE_SWEEP',
        jsonb_build_object(
            'executed_at', NOW()
        )
    );
END;
$$;

-- ============================================================
-- 22. SAMPLE OWNERS AND APPLICATIONS
-- ============================================================

INSERT INTO service_owners (
    owner_name,
    contact_email
)
VALUES
    ('Platform Engineering', 'platform@example.com'),
    ('Enterprise Applications', 'enterprise@example.com');

INSERT INTO rpc_applications (
    application_name,
    application_type,
    principal_name
)
VALUES
    ('user-service-server', 'SERVER', 'user-service-principal'),
    ('enterprise-web-client', 'CLIENT', 'web-client-principal'),
    ('analytics-client', 'CLIENT', 'analytics-principal');

-- ============================================================
-- 23. PROTOCOL CONTRACTS
-- ============================================================

INSERT INTO proto_contracts (
    contract_name,
    package_name,
    version,
    source_definition,
    checksum
)
VALUES (
    'UserContract',
    'enterprise.users.v1',
    '1.0.0',
    'syntax = "proto3"; package enterprise.users.v1;',
    'sha256:1234567890abcdef1234567890abcdef'
);

INSERT INTO proto_messages (
    contract_id,
    message_name
)
SELECT contract_id, message_name
FROM proto_contracts
CROSS JOIN (
    VALUES
        ('UserRequest'),
        ('User'),
        ('UserList'),
        ('UploadResult')
) AS messages(message_name)
WHERE contract_name = 'UserContract';

-- ============================================================
-- 24. PROTOCOL BUFFER FIELDS
-- ============================================================

INSERT INTO proto_fields (
    message_id,
    field_name,
    field_number,
    protobuf_type,
    repeated
)
SELECT
    m.message_id,
    fields.field_name,
    fields.field_number,
    fields.protobuf_type,
    fields.repeated
FROM proto_messages m
JOIN (
    VALUES
        ('UserRequest', 'user_id', 1, 'uint64', FALSE),
        ('User', 'user_id', 1, 'uint64', FALSE),
        ('User', 'name', 2, 'string', FALSE),
        ('User', 'email', 3, 'string', FALSE),
        ('UserList', 'users', 1, 'message', TRUE),
        ('UploadResult', 'received', 1, 'uint64', FALSE)
) AS fields(
    message_name,
    field_name,
    field_number,
    protobuf_type,
    repeated
)
ON fields.message_name = m.message_name;

-- ============================================================
-- 25. SERVICE AND METHODS
-- ============================================================

INSERT INTO rpc_services (
    owner_id,
    contract_id,
    service_name,
    package_name
)
SELECT
    o.owner_id,
    c.contract_id,
    'UserService',
    'enterprise.users.v1'
FROM service_owners o
CROSS JOIN proto_contracts c
WHERE o.owner_name = 'Platform Engineering'
  AND c.contract_name = 'UserContract';

INSERT INTO rpc_methods (
    service_id,
    method_name,
    request_message_id,
    response_message_id,
    method_type
)
SELECT
    s.service_id,
    definitions.method_name,
    request_message.message_id,
    response_message.message_id,
    definitions.method_type::rpc_method_type
FROM rpc_services s
JOIN (
    VALUES
        ('GetUser', 'UserRequest', 'User', 'UNARY'),
        ('ListUsers', 'UserRequest', 'User', 'SERVER_STREAMING'),
        ('UploadUsers', 'User', 'UploadResult', 'CLIENT_STREAMING'),
        ('SynchronizeUsers', 'UserRequest', 'User', 'BIDI_STREAMING')
    ) AS definitions(
        method_name,
        request_name,
        response_name,
        method_type
    )
    ON TRUE
JOIN proto_messages request_message
    ON request_message.message_name = definitions.request_name
JOIN proto_messages response_message
    ON response_message.message_name = definitions.response_name
WHERE s.service_name = 'UserService';

-- ============================================================
-- 26. SERVICE INSTANCE REGISTRATION
-- ============================================================

INSERT INTO service_instances (
    service_id,
    application_id,
    endpoint,
    region,
    state,
    last_health_check
)
SELECT
    s.service_id,
    a.application_id,
    'grpc://user-service.internal:50051',
    'ap-south-1',
    'HEALTHY',
    NOW()
FROM rpc_services s
CROSS JOIN rpc_applications a
WHERE s.service_name = 'UserService'
  AND a.application_name = 'user-service-server';

-- ============================================================
-- 27. AUTHORIZATION POLICIES
-- ============================================================

INSERT INTO rpc_access_policies (
    application_id,
    method_id,
    can_invoke
)
SELECT
    a.application_id,
    m.method_id,
    TRUE
FROM rpc_applications a
CROSS JOIN rpc_methods m
WHERE a.application_type = 'CLIENT';

-- ============================================================
-- 28. SUCCESSFUL UNARY CALL
-- ============================================================

INSERT INTO rpc_calls (
    method_id,
    client_application_id,
    instance_id,
    state,
    status,
    deadline_at,
    request_bytes,
    response_bytes
)
SELECT
    m.method_id,
    client.application_id,
    instance.instance_id,
    'ACTIVE',
    NULL,
    NOW() + INTERVAL '5 seconds',
    4,
    0
FROM rpc_methods m
JOIN rpc_applications client
    ON client.application_name = 'enterprise-web-client'
JOIN service_instances instance
    ON instance.service_id = m.service_id
WHERE m.method_name = 'GetUser';

INSERT INTO rpc_messages (
    call_id,
    direction,
    sequence_number,
    payload
)
SELECT
    call_id,
    'REQUEST',
    0,
    DECODE('0801', 'hex')
FROM rpc_calls
WHERE state = 'ACTIVE'
ORDER BY call_id DESC
LIMIT 1;

UPDATE rpc_calls
SET
    state = 'COMPLETED',
    status = 'OK',
    response_bytes = 32
WHERE call_id = (
    SELECT MAX(call_id)
    FROM rpc_calls
);

-- ============================================================
-- 29. SERVER STREAMING CALL
-- ============================================================

INSERT INTO rpc_calls (
    method_id,
    client_application_id,
    instance_id,
    state,
    deadline_at,
    request_bytes
)
SELECT
    m.method_id,
    client.application_id,
    instance.instance_id,
    'ACTIVE',
    NOW() + INTERVAL '10 seconds',
    2
FROM rpc_methods m
JOIN rpc_applications client
    ON client.application_name = 'enterprise-web-client'
JOIN service_instances instance
    ON instance.service_id = m.service_id
WHERE m.method_name = 'ListUsers';

INSERT INTO rpc_messages (
    call_id,
    direction,
    sequence_number,
    payload
)
SELECT
    call_id,
    'RESPONSE',
    sequence_number,
    payload
FROM rpc_calls
CROSS JOIN (
    VALUES
        (0, DECODE('0801', 'hex')),
        (1, DECODE('0802', 'hex')),
        (2, DECODE('0803', 'hex'))
) AS responses(sequence_number, payload)
WHERE call_id = (
    SELECT MAX(call_id)
    FROM rpc_calls
);

UPDATE rpc_calls
SET
    state = 'COMPLETED',
    status = 'OK',
    response_bytes = 12
WHERE call_id = (
    SELECT MAX(call_id)
    FROM rpc_calls
);

-- ============================================================
-- 30. CLIENT STREAMING CALL
-- ============================================================

INSERT INTO rpc_calls (
    method_id,
    client_application_id,
    instance_id,
    state,
    deadline_at,
    request_bytes
)
SELECT
    m.method_id,
    client.application_id,
    instance.instance_id,
    'ACTIVE',
    NOW() + INTERVAL '10 seconds',
    30
FROM rpc_methods m
JOIN rpc_applications client
    ON client.application_name = 'enterprise-web-client'
JOIN service_instances instance
    ON instance.service_id = m.service_id
WHERE m.method_name = 'UploadUsers';

INSERT INTO rpc_messages (
    call_id,
    direction,
    sequence_number,
    payload
)
SELECT
    call_id,
    'REQUEST',
    sequence_number,
    payload
FROM rpc_calls
CROSS JOIN (
    VALUES
        (0, DECODE('080a', 'hex')),
        (1, DECODE('080b', 'hex'))
) AS requests(sequence_number, payload)
WHERE call_id = (
    SELECT MAX(call_id)
    FROM rpc_calls
);

INSERT INTO rpc_messages (
    call_id,
    direction,
    sequence_number,
    payload
)
SELECT
    call_id,
    'RESPONSE',
    0,
    DECODE('0802', 'hex')
FROM rpc_calls
WHERE call_id = (
    SELECT MAX(call_id)
    FROM rpc_calls
);

UPDATE rpc_calls
SET
    state = 'COMPLETED',
    status = 'OK',
    response_bytes = 2
WHERE call_id = (
    SELECT MAX(call_id)
    FROM rpc_calls
);

-- ============================================================
-- 31. BIDIRECTIONAL STREAMING CALL
-- ============================================================

INSERT INTO rpc_calls (
    method_id,
    client_application_id,
    instance_id,
    state,
    deadline_at,
    request_bytes
)
SELECT
    m.method_id,
    client.application_id,
    instance.instance_id,
    'ACTIVE',
    NOW() + INTERVAL '10 seconds',
    30
FROM rpc_methods m
JOIN rpc_applications client
    ON client.application_name = 'analytics-client'
JOIN service_instances instance
    ON instance.service_id = m.service_id
WHERE m.method_name = 'SynchronizeUsers';

INSERT INTO rpc_messages (
    call_id,
    direction,
    sequence_number,
    payload
)
SELECT
    call_id,
    messages.direction::message_direction,
    messages.sequence_number,
    messages.payload
FROM rpc_calls
CROSS JOIN (
    VALUES
        ('REQUEST', 0, DECODE('0801', 'hex')),
        ('REQUEST', 1, DECODE('0802', 'hex')),
        ('RESPONSE', 0, DECODE('0801', 'hex')),
        ('RESPONSE', 1, DECODE('0802', 'hex'))
) AS messages(direction, sequence_number, payload)
WHERE call_id = (
    SELECT MAX(call_id)
    FROM rpc_calls
);

UPDATE rpc_calls
SET
    state = 'COMPLETED',
    status = 'OK',
    response_bytes = 20
WHERE call_id = (
    SELECT MAX(call_id)
    FROM rpc_calls
);

-- ============================================================
-- 32. ERROR SCENARIO: DEADLINE EXCEEDED
-- ============================================================

INSERT INTO rpc_calls (
    method_id,
    client_application_id,
    instance_id,
    state,
    status,
    deadline_at,
    completed_at,
    error_message
)
SELECT
    m.method_id,
    client.application_id,
    instance.instance_id,
    'DEADLINE_EXCEEDED',
    'DEADLINE_EXCEEDED',
    NOW() + INTERVAL '1 second',
    NOW() + INTERVAL '2 seconds',
    'Service response exceeded the RPC deadline'
FROM rpc_methods m
JOIN rpc_applications client
    ON client.application_name = 'enterprise-web-client'
JOIN service_instances instance
    ON instance.service_id = m.service_id
WHERE m.method_name = 'GetUser';

-- ============================================================
-- 33. ERROR SCENARIO: PERMISSION DENIED
-- ============================================================

INSERT INTO rpc_applications (
    application_name,
    application_type,
    principal_name
)
VALUES (
    'restricted-client',
    'CLIENT',
    'restricted-principal'
);

-- No invocation policy is created for restricted-client.

-- The following query identifies unauthorized method access.
SELECT
    a.application_name,
    m.method_name
FROM rpc_applications a
CROSS JOIN rpc_methods m
LEFT JOIN rpc_access_policies p
    ON p.application_id = a.application_id
   AND p.method_id = m.method_id
   AND p.can_invoke = TRUE
WHERE a.application_name = 'restricted-client'
  AND p.policy_id IS NULL;

-- ============================================================
-- 34. METADATA EXAMPLES
-- ============================================================

INSERT INTO rpc_metadata (
    call_id,
    metadata_key,
    metadata_value
)
SELECT
    MAX(call_id),
    'client-version',
    '1.0.0'
FROM rpc_calls
HAVING COUNT(*) > 0;

-- Sensitive authorization tokens should not be stored as
-- ordinary metadata values or written to application logs.

-- ============================================================
-- 35. AUDIT EVENTS
-- ============================================================

INSERT INTO rpc_audit_events (
    call_id,
    application_id,
    event_type,
    event_details
)
SELECT
    c.call_id,
    c.client_application_id,
    'RPC_CALL_COMPLETED',
    jsonb_build_object(
        'method_id', c.method_id,
        'status', c.status,
        'duration_ms', c.duration_ms
    )
FROM rpc_calls c
WHERE c.state IN ('COMPLETED', 'DEADLINE_EXCEEDED');

-- ============================================================
-- 36. RETRIEVAL: SERVICE REGISTRY
-- ============================================================

SELECT *
FROM v_rpc_service_registry
ORDER BY service_name, method_name;

-- ============================================================
-- 37. RETRIEVAL: CALL HISTORY
-- ============================================================

SELECT
    call_id,
    method_name,
    method_type,
    client,
    state,
    status,
    duration_ms,
    started_at
FROM v_rpc_call_health
ORDER BY started_at DESC;

-- ============================================================
-- 38. RETRIEVAL: STREAM SEQUENCES
-- ============================================================

SELECT
    c.call_id,
    m.method_name,
    msg.direction,
    msg.sequence_number,
    msg.payload_size,
    msg.created_at
FROM rpc_messages msg
JOIN rpc_calls c
    ON c.call_id = msg.call_id
JOIN rpc_methods m
    ON m.method_id = c.method_id
ORDER BY c.call_id, msg.direction, msg.sequence_number;

-- ============================================================
-- 39. AGGREGATION: METHOD PERFORMANCE
-- ============================================================

SELECT *
FROM rpc_method_statistics(
    NOW() - INTERVAL '30 days',
    NOW()
);

-- ============================================================
-- 40. VALIDATION: STREAMING CONFIGURATION
-- ============================================================

SELECT
    method_name,
    method_type,
    client_streaming,
    server_streaming,
    CASE
        WHEN method_type = 'UNARY'
             AND NOT client_streaming
             AND NOT server_streaming
            THEN 'ONE REQUEST AND ONE RESPONSE'

        WHEN method_type = 'SERVER_STREAMING'
             AND NOT client_streaming
             AND server_streaming
            THEN 'ONE REQUEST AND MULTIPLE RESPONSES'

        WHEN method_type = 'CLIENT_STREAMING'
             AND client_streaming
             AND NOT server_streaming
            THEN 'MULTIPLE REQUESTS AND ONE RESPONSE'

        WHEN method_type = 'BIDI_STREAMING'
             AND client_streaming
             AND server_streaming
            THEN 'INDEPENDENT BIDIRECTIONAL STREAMS'

        ELSE 'INVALID CONFIGURATION'
    END AS streaming_semantics
FROM rpc_methods;

-- ============================================================
-- 41. ELIGIBILITY DETERMINATION
-- ============================================================

SELECT
    a.application_name,
    m.method_name,
    s.enabled AS service_enabled,
    m.enabled AS method_enabled,
    a.enabled AS application_enabled,
    EXISTS (
        SELECT 1
        FROM rpc_access_policies p
        WHERE p.application_id = a.application_id
          AND p.method_id = m.method_id
          AND p.can_invoke = TRUE
          AND p.valid_from <= NOW()
          AND (
              p.valid_until IS NULL
              OR p.valid_until > NOW()
          )
    ) AS authorized,
    EXISTS (
        SELECT 1
        FROM service_instances i
        WHERE i.service_id = s.service_id
          AND i.state = 'HEALTHY'
    ) AS healthy_instance_available,
    (
        s.enabled
        AND m.enabled
        AND a.enabled
        AND EXISTS (
            SELECT 1
            FROM rpc_access_policies p
            WHERE p.application_id = a.application_id
              AND p.method_id = m.method_id
              AND p.can_invoke = TRUE
              AND p.valid_from <= NOW()
              AND (
                  p.valid_until IS NULL
                  OR p.valid_until > NOW()
              )
        )
        AND EXISTS (
            SELECT 1
            FROM service_instances i
            WHERE i.service_id = s.service_id
              AND i.state = 'HEALTHY'
        )
    ) AS invocation_eligible
FROM rpc_applications a
CROSS JOIN rpc_methods m
JOIN rpc_services s
    ON s.service_id = m.service_id
WHERE a.application_type = 'CLIENT'
ORDER BY a.application_name, m.method_name;

-- ============================================================
-- 42. WORKFLOW: EXPIRE OVERDUE CALLS
-- ============================================================

CALL expire_overdue_calls();

-- ============================================================
-- 43. FAILURE REPORT
-- ============================================================

SELECT
    method_name,
    state,
    status,
    COUNT(*) AS call_count
FROM v_rpc_call_health
WHERE state IN (
    'FAILED',
    'CANCELLED',
    'DEADLINE_EXCEEDED'
)
GROUP BY method_name, state, status
ORDER BY method_name, state;

-- ============================================================
-- 44. MESSAGE VOLUME REPORT
-- ============================================================

SELECT
    m.method_name,
    COUNT(msg.message_id) AS total_messages,
    SUM(msg.payload_size) AS total_payload_bytes,
    COUNT(*) FILTER (
        WHERE msg.direction = 'REQUEST'
    ) AS request_messages,
    COUNT(*) FILTER (
        WHERE msg.direction = 'RESPONSE'
    ) AS response_messages
FROM rpc_messages msg
JOIN rpc_calls c
    ON c.call_id = msg.call_id
JOIN rpc_methods m
    ON m.method_id = c.method_id
GROUP BY m.method_name
ORDER BY total_payload_bytes DESC;

COMMIT;

-- ============================================================
-- 45. OPERATIONAL NOTES
-- ============================================================

-- Run EXPLAIN ANALYZE on high-volume reporting queries.
-- Partition rpc_calls and rpc_messages by time for large deployments.
-- Apply retention policies to payload data.
-- Encrypt sensitive information at rest.
-- Use TLS and authenticated service identities in the transport.
-- Do not store bearer tokens in rpc_metadata.
-- Use external distributed tracing for cross-service correlation.
-- PostgreSQL stores the control-plane and audit model.
-- It does not implement the gRPC HTTP/2 transport.
