/*
===============================================================================
CLOUD FUNDAMENTALS: INFRASTRUCTURE FOOTPRINT ANALYZER
Database: PostgreSQL 14+
===============================================================================

Analyzes:
1. Compute capacity (vCPU)
2. Storage capacity (GB)
3. Networking capacity (Mbps)
4. Cloud regions
5. Availability zones
6. Multi-AZ compute distribution
7. Public network endpoint exposure

The script is transactional and can be executed repeatedly.
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS cloud_fundamentals;

SET search_path TO cloud_fundamentals, public;

-- ============================================================================
-- 1. CLEAN UP PREVIOUS DEMONSTRATION DATA
-- ============================================================================

DROP VIEW IF EXISTS service_availability_report;
DROP VIEW IF EXISTS regional_infrastructure_report;
DROP VIEW IF EXISTS resource_distribution_report;

DROP TABLE IF EXISTS cloud_resources;
DROP TABLE IF EXISTS availability_zones;
DROP TABLE IF EXISTS cloud_regions;

-- ============================================================================
-- 2. CLOUD REGIONS
-- ============================================================================

CREATE TABLE cloud_regions (
    region_code VARCHAR(50) PRIMARY KEY,
    region_name VARCHAR(150) NOT NULL,
    country_code CHAR(2) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_region_code
        CHECK (region_code ~ '^[a-z0-9-]+$'),

    CONSTRAINT valid_country_code
        CHECK (country_code ~ '^[A-Z]{2}$')
);

-- ============================================================================
-- 3. AVAILABILITY ZONES
-- ============================================================================

CREATE TABLE availability_zones (
    zone_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    zone_name VARCHAR(100) NOT NULL UNIQUE,
    region_code VARCHAR(50) NOT NULL,

    CONSTRAINT fk_zone_region
        FOREIGN KEY (region_code)
        REFERENCES cloud_regions(region_code)
        ON DELETE RESTRICT,

    CONSTRAINT valid_zone_name
        CHECK (length(trim(zone_name)) > 0)
);

CREATE INDEX idx_zones_region
    ON availability_zones(region_code);

-- ============================================================================
-- 4. CLOUD RESOURCES
-- ============================================================================

CREATE TABLE cloud_resources (
    resource_id VARCHAR(50) PRIMARY KEY,
    service_name VARCHAR(100) NOT NULL,

    resource_type VARCHAR(20) NOT NULL,

    region_code VARCHAR(50) NOT NULL,
    zone_id BIGINT NOT NULL,

    capacity NUMERIC(15, 2) NOT NULL,

    is_public BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_resource_type
        CHECK (resource_type IN ('compute', 'storage', 'network')),

    CONSTRAINT valid_capacity
        CHECK (capacity > 0),

    CONSTRAINT valid_service_name
        CHECK (length(trim(service_name)) > 0),

    CONSTRAINT fk_resource_region
        FOREIGN KEY (region_code)
        REFERENCES cloud_regions(region_code)
        ON DELETE RESTRICT,

    CONSTRAINT fk_resource_zone
        FOREIGN KEY (zone_id)
        REFERENCES availability_zones(zone_id)
        ON DELETE RESTRICT,

    CONSTRAINT public_network_only
        CHECK (NOT is_public OR resource_type = 'network'),

    CONSTRAINT unique_resource_service
        UNIQUE (resource_id, service_name)
);

CREATE INDEX idx_resources_region
    ON cloud_resources(region_code);

CREATE INDEX idx_resources_zone
    ON cloud_resources(zone_id);

CREATE INDEX idx_resources_service
    ON cloud_resources(service_name);

CREATE INDEX idx_resources_type
    ON cloud_resources(resource_type);

CREATE INDEX idx_resources_public
    ON cloud_resources(is_public)
    WHERE is_public = TRUE;

-- ============================================================================
-- 5. INSERT CLOUD REGIONS
-- ============================================================================

INSERT INTO cloud_regions (
    region_code,
    region_name,
    country_code
)
VALUES
    ('ap-south-1', 'Asia Pacific South', 'IN'),
    ('us-east-1', 'United States East', 'US');

-- ============================================================================
-- 6. INSERT AVAILABILITY ZONES
-- ============================================================================

INSERT INTO availability_zones (
    zone_name,
    region_code
)
VALUES
    ('ap-south-1a', 'ap-south-1'),
    ('ap-south-1b', 'ap-south-1'),
    ('us-east-1a', 'us-east-1'),
    ('us-east-1b', 'us-east-1');

-- ============================================================================
-- 7. INSERT INFRASTRUCTURE RESOURCES
-- ============================================================================

INSERT INTO cloud_resources (
    resource_id,
    service_name,
    resource_type,
    region_code,
    zone_id,
    capacity,
    is_public
)
SELECT
    input.resource_id,
    input.service_name,
    input.resource_type,
    input.region_code,
    zones.zone_id,
    input.capacity,
    input.is_public
FROM (
    VALUES
        ('C001', 'web-platform', 'compute',
         'ap-south-1', 'ap-south-1a', 8.00, FALSE),

        ('C002', 'web-platform', 'compute',
         'ap-south-1', 'ap-south-1b', 8.00, FALSE),

        ('C003', 'analytics', 'compute',
         'us-east-1', 'us-east-1a', 16.00, FALSE),

        ('S001', 'web-platform', 'storage',
         'ap-south-1', 'ap-south-1a', 500.00, FALSE),

        ('S002', 'web-platform', 'storage',
         'ap-south-1', 'ap-south-1b', 500.00, FALSE),

        ('S003', 'analytics', 'storage',
         'us-east-1', 'us-east-1a', 1000.00, FALSE),

        ('N001', 'web-platform', 'network',
         'ap-south-1', 'ap-south-1a', 1000.00, TRUE),

        ('N002', 'analytics', 'network',
         'us-east-1', 'us-east-1a', 500.00, FALSE)

) AS input(
    resource_id,
    service_name,
    resource_type,
    region_code,
    zone_name,
    capacity,
    is_public
)
JOIN availability_zones zones
    ON zones.zone_name = input.zone_name
   AND zones.region_code = input.region_code;

-- ============================================================================
-- 8. RESOURCE DISTRIBUTION REPORT
-- ============================================================================

CREATE VIEW resource_distribution_report AS
SELECT
    resource_type,
    COUNT(*) AS resource_count,
    ROUND(SUM(capacity), 2) AS total_capacity
FROM cloud_resources
GROUP BY resource_type;

-- ============================================================================
-- 9. REGIONAL INFRASTRUCTURE REPORT
-- ============================================================================

CREATE VIEW regional_infrastructure_report AS
SELECT
    region.region_code,
    region.region_name,

    COUNT(DISTINCT zone.zone_id) AS availability_zone_count,

    COUNT(resource.resource_id) AS total_resources,

    COALESCE(
        SUM(resource.capacity)
        FILTER (WHERE resource.resource_type = 'compute'),
        0
    ) AS compute_vcpu,

    COALESCE(
        SUM(resource.capacity)
        FILTER (WHERE resource.resource_type = 'storage'),
        0
    ) AS storage_gb,

    COALESCE(
        SUM(resource.capacity)
        FILTER (WHERE resource.resource_type = 'network'),
        0
    ) AS network_mbps,

    COUNT(resource.resource_id)
        FILTER (WHERE resource.is_public = TRUE)
        AS public_endpoints

FROM cloud_regions region

LEFT JOIN availability_zones zone
    ON zone.region_code = region.region_code

LEFT JOIN cloud_resources resource
    ON resource.zone_id = zone.zone_id
   AND resource.region_code = region.region_code

GROUP BY
    region.region_code,
    region.region_name;

-- ============================================================================
-- 10. SERVICE AVAILABILITY REPORT
-- ============================================================================

CREATE VIEW service_availability_report AS
SELECT
    service_name,

    COUNT(DISTINCT zone_id) AS availability_zone_count,

    COUNT(*) FILTER (
        WHERE resource_type = 'compute'
    ) AS compute_instances,

    SUM(capacity) FILTER (
        WHERE resource_type = 'compute'
    ) AS compute_vcpu,

    SUM(capacity) FILTER (
        WHERE resource_type = 'storage'
    ) AS storage_gb,

    SUM(capacity) FILTER (
        WHERE resource_type = 'network'
    ) AS network_mbps,

    COUNT(*) FILTER (
        WHERE is_public = TRUE
    ) AS public_endpoints,

    CASE
        WHEN COUNT(DISTINCT zone_id) >= 2
         AND COUNT(*) FILTER (
             WHERE resource_type = 'compute'
         ) > 0
        THEN 'MULTI-AZ'

        ELSE 'NOT MULTI-AZ'
    END AS compute_deployment_status

FROM cloud_resources

GROUP BY service_name;

-- ============================================================================
-- 11. EXECUTE REPORTS
-- ============================================================================

SELECT
    'TOTAL RESOURCE COUNT' AS report,
    COUNT(*) AS result
FROM cloud_resources;

SELECT
    *
FROM resource_distribution_report
ORDER BY resource_type;

SELECT
    *
FROM regional_infrastructure_report
ORDER BY region_code;

SELECT
    *
FROM service_availability_report
ORDER BY service_name;

-- ============================================================================
-- 12. VALIDATION QUERIES
-- ============================================================================

-- Detect resources whose zone does not belong to their assigned region.
SELECT
    resource.resource_id,
    resource.region_code,
    zone.zone_name,
    zone.region_code AS actual_zone_region
FROM cloud_resources resource
JOIN availability_zones zone
    ON zone.zone_id = resource.zone_id
WHERE resource.region_code <> zone.region_code;

-- Identify services without multi-AZ compute distribution.
SELECT
    service_name,
    availability_zone_count,
    compute_instances,
    compute_deployment_status
FROM service_availability_report
WHERE compute_instances > 0
  AND compute_deployment_status <> 'MULTI-AZ';

-- Identify publicly exposed network resources.
SELECT
    resource_id,
    service_name,
    region_code,
    capacity
FROM cloud_resources
WHERE resource_type = 'network'
  AND is_public = TRUE;

-- ============================================================================
-- 13. TRANSACTION COMPLETION
-- ============================================================================

COMMIT;
