"use strict";

/*
 * Day 113 - Monitoring
 * Latency percentiles, throughput, error rate, saturation, and alert rules.
 * Run: node day_113_monitoring.js
 */

function percentile(values, p) {
    if (!values.length || p <= 0 || p > 100) throw new Error("Invalid percentile input.");
    const sorted = [...values].sort((a, b) => a - b);
    return sorted[Math.max(0, Math.ceil(p / 100 * sorted.length) - 1)];
}

class ServiceMonitor {
    constructor(thresholds = { p95: 500, errorRate: 2, saturation: 85 }) {
        this.thresholds = thresholds;
        this.samples = [];
    }
    record(sample) {
        if (sample.latencyMs < 0 || sample.capacity < 1 || sample.active < 0) {
            throw new Error("Invalid monitoring sample.");
        }
        this.samples.push(sample);
    }
    report(windowSeconds) {
        if (!this.samples.length || windowSeconds <= 0) throw new Error("Invalid window.");
        const latencies = this.samples.map(s => s.latencyMs);
        const errors = this.samples.filter(s => s.status >= 500).length;
        const saturation = Math.max(...this.samples.map(s => 100 * s.active / s.capacity));
        return {
            requests: this.samples.length,
            throughput_rps: Number((this.samples.length / windowSeconds).toFixed(2)),
            p50_latency_ms: percentile(latencies, 50),
            p95_latency_ms: percentile(latencies, 95),
            error_rate_percent: Number((100 * errors / this.samples.length).toFixed(2)),
            max_saturation_percent: Number(saturation.toFixed(2))
        };
    }
    alerts(report) {
        const alerts = [];
        if (report.p95_latency_ms > this.thresholds.p95) alerts.push("HIGH_P95_LATENCY");
        if (report.error_rate_percent > this.thresholds.errorRate) alerts.push("ERROR_BUDGET_BURN");
        if (report.max_saturation_percent > this.thresholds.saturation) alerts.push("HIGH_RESOURCE_SATURATION");
        return alerts;
    }
}

function main() {
    const monitor = new ServiceMonitor();
    [
        [80, 200, 30, 100], [120, 200, 45, 100], [640, 503, 92, 100],
        [510, 200, 88, 100], [95, 201, 70, 100], [720, 500, 96, 100]
    ].forEach(([latencyMs, status, active, capacity]) =>
        monitor.record({ latencyMs, status, active, capacity }));
    const report = monitor.report(10);
    console.log("MONITORING WINDOW REPORT");
    console.log(JSON.stringify(report, null, 2));
    console.log("ALERTS:", monitor.alerts(report));
    console.log("SLIs are measurements; SLOs are targets. Alert on symptoms that");
    console.log("matter to users and provide a clear action for the on-call engineer.");
}

main();
