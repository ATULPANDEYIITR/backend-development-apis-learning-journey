"use strict";

/*
 * Day 112 - Observability
 * Structured JSON logs, correlation IDs, redaction, and request metrics.
 * Run: node day_112_observability.js
 */
const { randomUUID } = require("node:crypto");

const SENSITIVE_KEYS = new Set([
    "password", "authorization", "access_token", "refresh_token", "api_key"
]);

function redact(value) {
    if (Array.isArray(value)) return value.map(redact);
    if (value && typeof value === "object") {
        return Object.fromEntries(Object.entries(value).map(([key, item]) => [
            key, SENSITIVE_KEYS.has(key.toLowerCase()) ? "[REDACTED]" : redact(item)
        ]));
    }
    return value;
}

function emitLog(level, event, correlationId, fields = {}) {
    const record = {
        timestamp: new Date().toISOString(),
        level: level.toUpperCase(),
        event,
        correlation_id: correlationId,
        service: "orders-api",
        fields: redact(fields)
    };
    const line = JSON.stringify(record);
    console.log(line);
    return line;
}

class RequestMetrics {
    constructor() {
        this.requests = new Map();
        this.errors = new Map();
    }
    observe(route, statusCode) {
        this.requests.set(route, (this.requests.get(route) || 0) + 1);
        if (statusCode >= 500) this.errors.set(route, (this.errors.get(route) || 0) + 1);
    }
    snapshot() {
        return Object.fromEntries([...this.requests].map(([route, count]) => {
            const errors = this.errors.get(route) || 0;
            return [route, { requests: count, server_errors: errors,
                error_rate: Number((errors / count).toFixed(3)) }];
        }));
    }
}

function main() {
    const metrics = new RequestMetrics();
    const correlationId = randomUUID();
    emitLog("INFO", "order.accepted", correlationId, { order_id: "ORD-1001" });
    emitLog("INFO", "inventory.requested", correlationId,
        { dependency: "inventory", timeout_ms: 800 });
    metrics.observe("/orders", 201);
    emitLog("WARN", "authentication.rejected", correlationId,
        { authorization: "Bearer example-secret", reason: "expired token" });
    metrics.observe("/orders", 503);
    console.log("\nMetrics snapshot:", JSON.stringify(metrics.snapshot(), null, 2));
}

main();
