/*
 Day 108 - Microservices Architecture
 PostgreSQL 15+ service catalogue and dependency registry.
 Run: psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_108_microservices_architecture.sql
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS microservices_lab;

CREATE TABLE IF NOT EXISTS microservices_lab.services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_name VARCHAR(80) NOT NULL UNIQUE,
    base_url TEXT NOT NULL,
    owning_team VARCHAR(100) NOT NULL,
    bounded_context TEXT NOT NULL,
    communication_style VARCHAR(20) NOT NULL DEFAULT 'synchronous',
    active BOOLEAN NOT NULL DEFAULT TRUE,
    registered_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT service_url_scheme CHECK (base_url ~ '^https?://'),
    CONSTRAINT service_name_format CHECK (service_name ~ '^[a-z][a-z0-9-]*$'),
    CONSTRAINT communication_style_valid
        CHECK (communication_style IN ('synchronous', 'asynchronous', 'hybrid'))
);

CREATE TABLE IF NOT EXISTS microservices_lab.service_dependencies (
    service_id BIGINT NOT NULL REFERENCES microservices_lab.services(service_id) ON DELETE CASCADE,
    dependency_id BIGINT NOT NULL REFERENCES microservices_lab.services(service_id) ON DELETE RESTRICT,
    dependency_reason TEXT NOT NULL,
    is_critical BOOLEAN NOT NULL DEFAULT FALSE,
    PRIMARY KEY (service_id, dependency_id),
    CONSTRAINT no_self_dependency CHECK (service_id <> dependency_id)
);

INSERT INTO microservices_lab.services
    (service_name, base_url, owning_team, bounded_context, communication_style)
VALUES
    ('identity', 'http://identity:8000', 'Platform', 'Authentication and identity', 'synchronous'),
    ('catalog', 'http://catalog:8000', 'Commerce', 'Product descriptions and search', 'hybrid'),
    ('inventory', 'http://inventory:8000', 'Operations', 'Stock ownership and reservation', 'hybrid'),
    ('orders', 'http://orders:8000', 'Commerce', 'Order lifecycle and orchestration', 'hybrid')
ON CONFLICT (service_name) DO UPDATE
SET base_url = EXCLUDED.base_url,
    owning_team = EXCLUDED.owning_team,
    bounded_context = EXCLUDED.bounded_context,
    communication_style = EXCLUDED.communication_style;

INSERT INTO microservices_lab.service_dependencies
    (service_id, dependency_id, dependency_reason, is_critical)
SELECT source.service_id, target.service_id, dependency.reason, dependency.critical
FROM (VALUES
    ('catalog', 'identity', 'Validate administrative product changes', FALSE),
    ('orders', 'identity', 'Authenticate the customer', TRUE),
    ('orders', 'catalog', 'Validate product information', TRUE),
    ('orders', 'inventory', 'Reserve stock', TRUE)
) AS dependency(source_name, target_name, reason, critical)
JOIN microservices_lab.services source ON source.service_name = dependency.source_name
JOIN microservices_lab.services target ON target.service_name = dependency.target_name
ON CONFLICT (service_id, dependency_id) DO UPDATE
SET dependency_reason = EXCLUDED.dependency_reason,
    is_critical = EXCLUDED.is_critical;

-- A logical-name lookup is a database-backed registry example, not a replacement
-- for DNS or an orchestrator's health-aware endpoint discovery.
SELECT service_name, base_url, owning_team, communication_style
FROM microservices_lab.services
WHERE active
ORDER BY service_name;

-- Inspect which services depend on each service.
SELECT target.service_name AS dependency,
       source.service_name AS consumer,
       edge.is_critical,
       edge.dependency_reason
FROM microservices_lab.service_dependencies edge
JOIN microservices_lab.services source ON source.service_id = edge.service_id
JOIN microservices_lab.services target ON target.service_id = edge.dependency_id
ORDER BY target.service_name, source.service_name;

-- Detect dependencies whose target is currently inactive.
SELECT source.service_name AS consumer, target.service_name AS unavailable_dependency
FROM microservices_lab.service_dependencies edge
JOIN microservices_lab.services source ON source.service_id = edge.service_id
JOIN microservices_lab.services target ON target.service_id = edge.dependency_id
WHERE source.active AND NOT target.active;

-- Recursive dependency expansion; path tracking prevents infinite recursion
-- if bad data introduces a cycle.
WITH RECURSIVE dependency_tree(service_id, service_name, depth, path) AS (
    SELECT s.service_id, s.service_name, 0, ARRAY[s.service_id]
    FROM microservices_lab.services s
    WHERE s.service_name = 'orders'
    UNION ALL
    SELECT child.service_id, child.service_name, parent.depth + 1,
           parent.path || child.service_id
    FROM dependency_tree parent
    JOIN microservices_lab.service_dependencies edge
      ON edge.service_id = parent.service_id
    JOIN microservices_lab.services child
      ON child.service_id = edge.dependency_id
    WHERE NOT child.service_id = ANY(parent.path)
)
SELECT depth, service_name
FROM dependency_tree
ORDER BY depth, service_name;

COMMIT;
