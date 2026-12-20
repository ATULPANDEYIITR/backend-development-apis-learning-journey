/*
 Day 118 - System Design
 PostgreSQL schema for URL shortener, redirect lookup, and click events.
*/
BEGIN;
CREATE SCHEMA IF NOT EXISTS system_design_lab;

CREATE TABLE IF NOT EXISTS system_design_lab.short_urls (
    url_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    short_code VARCHAR(16) NOT NULL UNIQUE,
    original_url TEXT NOT NULL,
    owner_id BIGINT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expires_at TIMESTAMPTZ,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    CONSTRAINT valid_short_code CHECK (short_code ~ '^[0-9A-Za-z]+$'),
    CONSTRAINT valid_original_url CHECK (original_url ~ '^https?://'),
    CONSTRAINT expiry_after_creation CHECK (expires_at IS NULL OR expires_at > created_at)
);

CREATE TABLE IF NOT EXISTS system_design_lab.click_events (
    click_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    url_id BIGINT NOT NULL REFERENCES system_design_lab.short_urls(url_id) ON DELETE CASCADE,
    clicked_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    country_code CHAR(2),
    referrer_domain TEXT,
    user_agent_family VARCHAR(80)
);

INSERT INTO system_design_lab.short_urls (short_code, original_url, owner_id)
VALUES ('G8', 'https://example.com/articles/backend-design', 1001)
ON CONFLICT (short_code) DO NOTHING;

-- Redirect path: indexed exact lookup should be fast and return only required fields.
SELECT url_id, original_url, expires_at
FROM system_design_lab.short_urls
WHERE short_code = 'G8'
  AND is_active
  AND (expires_at IS NULL OR expires_at > CURRENT_TIMESTAMP);

-- Record a click asynchronously in a real implementation so the redirect path stays fast.
INSERT INTO system_design_lab.click_events (url_id, country_code, referrer_domain, user_agent_family)
SELECT url_id, 'IN', 'example-search.test', 'Desktop'
FROM system_design_lab.short_urls
WHERE short_code = 'G8';

-- Analytics can be handled from a separate event pipeline or pre-aggregated table.
SELECT url.short_code, COUNT(click.click_id) AS clicks,
       MAX(click.clicked_at) AS last_clicked_at
FROM system_design_lab.short_urls url
LEFT JOIN system_design_lab.click_events click USING (url_id)
GROUP BY url.url_id, url.short_code
ORDER BY clicks DESC;

CREATE INDEX IF NOT EXISTS idx_click_events_url_time
ON system_design_lab.click_events (url_id, clicked_at DESC);

COMMIT;
