#!/usr/bin/env python3
"""
Day 113 - Monitoring
Calculates latency percentiles, throughput, error rate, saturation, and alerts.
Run: python day_113_monitoring.py
"""
from dataclasses import dataclass
from math import ceil
from typing import List


@dataclass(frozen=True)
class RequestSample:
    latency_ms: float
    status_code: int
    active_requests: int
    capacity: int


@dataclass
class Thresholds:
    p95_latency_ms: float = 500.0
    error_rate_percent: float = 2.0
    saturation_percent: float = 85.0


def percentile(values: List[float], percentile_value: float) -> float:
    if not values or not 0 < percentile_value <= 100:
        raise ValueError("Percentile requires data and a value in (0, 100].")
    ordered = sorted(values)
    index = max(0, ceil(percentile_value / 100 * len(ordered)) - 1)
    return ordered[index]


class ServiceMonitor:
    def __init__(self, thresholds: Thresholds) -> None:
        self.thresholds = thresholds
        self.samples: List[RequestSample] = []

    def record(self, sample: RequestSample) -> None:
        if sample.latency_ms < 0 or sample.capacity < 1:
            raise ValueError("Latency cannot be negative and capacity must be positive.")
        if not 0 <= sample.active_requests:
            raise ValueError("Active request count cannot be negative.")
        self.samples.append(sample)

    def report(self, window_seconds: float) -> dict:
        if not self.samples or window_seconds <= 0:
            raise ValueError("At least one sample and a positive window are required.")
        latencies = [sample.latency_ms for sample in self.samples]
        errors = sum(sample.status_code >= 500 for sample in self.samples)
        error_rate = 100 * errors / len(self.samples)
        saturation = 100 * max(s.active_requests / s.capacity for s in self.samples)
        return {
            "requests": len(self.samples),
            "throughput_rps": round(len(self.samples) / window_seconds, 2),
            "p50_latency_ms": percentile(latencies, 50),
            "p95_latency_ms": percentile(latencies, 95),
            "error_rate_percent": round(error_rate, 2),
            "max_saturation_percent": round(saturation, 2),
        }

    def alerts(self, report: dict) -> List[str]:
        alerts = []
        if report["p95_latency_ms"] > self.thresholds.p95_latency_ms:
            alerts.append("HIGH_P95_LATENCY")
        if report["error_rate_percent"] > self.thresholds.error_rate_percent:
            alerts.append("ERROR_BUDGET_BURN")
        if report["max_saturation_percent"] > self.thresholds.saturation_percent:
            alerts.append("HIGH_RESOURCE_SATURATION")
        return alerts


def main() -> None:
    monitor = ServiceMonitor(Thresholds())
    for latency, status, active, capacity in [
        (80, 200, 30, 100), (120, 200, 45, 100), (640, 503, 92, 100),
        (510, 200, 88, 100), (95, 201, 70, 100), (720, 500, 96, 100),
    ]:
        monitor.record(RequestSample(latency, status, active, capacity))
    report = monitor.report(window_seconds=10)
    print("MONITORING WINDOW REPORT")
    for key, value in report.items():
        print(f"{key}: {value}")
    print("ALERTS:", monitor.alerts(report) or ["none"])
    print("\nSLI = measured service behavior; SLO = target for that behavior.")
    print("A dashboard should show trends and alert on actionable, user-visible risk.")


if __name__ == "__main__":
    main()
