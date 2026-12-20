#!/usr/bin/env python3
"""
Day 112 - Observability
Structured JSON logs, request correlation, basic metrics, and secret redaction.
Run: python day_112_observability.py
Standard library only.
"""
from collections import Counter
from datetime import datetime, timezone
import json
import uuid
from typing import Any

SENSITIVE_KEYS = {"password", "authorization", "access_token", "refresh_token", "api_key"}


def redact(value: Any) -> Any:
    """Redact sensitive dictionary fields recursively before logging."""
    if isinstance(value, dict):
        return {
            key: ("[REDACTED]" if key.lower() in SENSITIVE_KEYS else redact(item))
            for key, item in value.items()
        }
    if isinstance(value, list):
        return [redact(item) for item in value]
    return value


def emit_log(level: str, event: str, correlation_id: str, fields: dict[str, Any]) -> str:
    record = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "level": level.upper(),
        "event": event,
        "correlation_id": correlation_id,
        "service": "orders-api",
        "fields": redact(fields),
    }
    line = json.dumps(record, sort_keys=True)
    print(line)
    return line


class RequestMetrics:
    def __init__(self) -> None:
        self.requests = Counter()
        self.errors = Counter()

    def observe(self, route: str, status_code: int) -> None:
        self.requests[route] += 1
        if status_code >= 500:
            self.errors[route] += 1

    def snapshot(self) -> dict[str, Any]:
        return {
            route: {
                "requests": count,
                "server_errors": self.errors[route],
                "error_rate": round(self.errors[route] / count, 3),
            }
            for route, count in self.requests.items()
        }


def handle_order(order_id: str, correlation_id: str, metrics: RequestMetrics) -> None:
    emit_log("INFO", "order.accepted", correlation_id, {"order_id": order_id})
    # A child service should receive this same correlation identifier.
    emit_log("INFO", "inventory.requested", correlation_id,
             {"dependency": "inventory", "timeout_ms": 800})
    metrics.observe("/orders", 201)


def main() -> None:
    metrics = RequestMetrics()
    correlation_id = str(uuid.uuid4())
    handle_order("ORD-1001", correlation_id, metrics)
    emit_log("WARN", "authentication.rejected", correlation_id, {
        "authorization": "Bearer example-secret",
        "reason": "expired token",
    })
    metrics.observe("/orders", 503)
    print("\nMetrics snapshot:")
    print(json.dumps(metrics.snapshot(), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
