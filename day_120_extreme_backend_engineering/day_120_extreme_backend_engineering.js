"use strict";

/*
 * Day 120 - Extreme Backend Engineering
 * Weighted production-readiness gates and failure-drill evaluation.
 * Run: node day_120_extreme_backend_engineering.js
 */

class ReadinessAssessment {
    constructor(controls, drills) {
        if (controls.some(control => control.weight <= 0)) throw new Error("Weights must be positive.");
        this.controls = controls;
        this.drills = drills;
    }
    evaluate() {
        const totalWeight = this.controls.reduce((sum, item) => sum + item.weight, 0);
        const earned = this.controls.filter(item => item.passed)
            .reduce((sum, item) => sum + item.weight, 0);
        const score = Number((100 * earned / totalWeight).toFixed(1));
        const criticalFailures = this.controls
            .filter(item => item.critical && !item.passed).map(item => item.name);
        const failedDrills = this.drills.filter(drill => drill.expected !== drill.observed)
            .map(drill => drill.scenario);
        const decision = criticalFailures.length || failedDrills.length ? "NO-GO"
            : score >= 90 ? "GO - subject to owner approval"
            : "CONDITIONAL - remediation required";
        return {
            score_percent: score, decision, critical_failures: criticalFailures,
            failed_drills: failedDrills,
            passed_controls: this.controls.filter(item => item.passed).length,
            total_controls: this.controls.length,
            passed_drills: this.drills.filter(drill => drill.expected === drill.observed).length,
            total_drills: this.drills.length
        };
    }
    printReport() {
        this.controls.forEach(item => console.log(
            "[" + (item.passed ? "PASS" : "FAIL") + "]", item.category, item.name));
        this.drills.forEach(drill => console.log(
            "[" + (drill.expected === drill.observed ? "PASS" : "FAIL") + "] DRILL", drill.scenario));
        console.log("\nREADINESS SUMMARY");
        console.log(JSON.stringify(this.evaluate(), null, 2));
    }
}

function main() {
    const controls = [
        { name: "Token validation and resource authorization", category: "security", weight: 10, passed: true, critical: true },
        { name: "TLS and managed secret rotation", category: "security", weight: 10, passed: true, critical: true },
        { name: "Input validation and rate limits", category: "security", weight: 8, passed: true },
        { name: "Capacity test at 3x expected peak", category: "scalability", weight: 8, passed: true },
        { name: "Database query and connection-pool limits", category: "performance", weight: 7, passed: true },
        { name: "Timeouts, retries, breaker, and bulkheads", category: "resilience", weight: 8, passed: true, critical: true },
        { name: "Logs, metrics, and distributed traces", category: "observability", weight: 7, passed: true, critical: true },
        { name: "Backup restore test and measured recovery objective", category: "recovery", weight: 10, passed: false, critical: true },
        { name: "Dependency and container vulnerability review", category: "security", weight: 7, passed: true },
        { name: "Rollback and deployment rehearsal", category: "operations", weight: 7, passed: true }
    ];
    const drills = [
        { scenario: "API instance termination", expected: "traffic moved to healthy replica", observed: "traffic moved to healthy replica" },
        { scenario: "Database primary loss", expected: "fenced standby promoted", observed: "standby promoted without fencing" },
        { scenario: "Message broker outage", expected: "outbox retained and replayed", observed: "outbox retained and replayed" }
    ];
    console.log("INITIAL PRODUCTION READINESS REVIEW");
    new ReadinessAssessment(controls, drills).printReport();

    console.log("\nREMEDIATION: restore test completed and database fencing drill repeated.");
    controls[7] = { ...controls[7], passed: true };
    drills[1] = { ...drills[1], observed: "fenced standby promoted" };
    console.log("\nUPDATED ASSESSMENT");
    new ReadinessAssessment(controls, drills).printReport();
}

main();
