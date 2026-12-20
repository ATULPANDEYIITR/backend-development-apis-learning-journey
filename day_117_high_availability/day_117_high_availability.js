"use strict";

/*
 * Day 117 - High Availability
 * Primary/standby selection, replication lag, and failover simulation.
 * Run: node day_117_high_availability.js
 */

class Cluster {
    constructor(nodes) {
        if (nodes.filter(node => node.role === "PRIMARY").length !== 1) {
            throw new Error("Exactly one initial primary is required.");
        }
        if (new Set(nodes.map(node => node.name)).size !== nodes.length) {
            throw new Error("Node names must be unique.");
        }
        this.nodes = nodes;
        this.primary = nodes.find(node => node.role === "PRIMARY");
    }
    failover(maxLagSeconds, detectionSeconds) {
        if (this.primary.available) throw new Error("Failover is not required.");
        const candidates = this.nodes.filter(node =>
            node.available && node.role === "STANDBY" &&
            node.replicationLagSeconds <= maxLagSeconds
        );
        if (!candidates.length) throw new Error("No eligible standby is available.");
        candidates.sort((a, b) => a.replicationLagSeconds - b.replicationLagSeconds);
        const promoted = candidates[0];
        promoted.role = "PRIMARY";
        this.primary = promoted;
        return { promoted: promoted.name, rpoSeconds: promoted.replicationLagSeconds,
            rtoSeconds: detectionSeconds };
    }
    show() {
        this.nodes.forEach(node => console.log(node.name, node.role,
            "available=" + node.available, "lag=" + node.replicationLagSeconds + "s"));
    }
}

function main() {
    const cluster = new Cluster([
        { name: "db-primary", role: "PRIMARY", available: false, replicationLagSeconds: 0 },
        { name: "db-standby-a", role: "STANDBY", available: true, replicationLagSeconds: 2 },
        { name: "db-standby-b", role: "STANDBY", available: true, replicationLagSeconds: 0.5 }
    ]);
    console.log("Before failover:");
    cluster.show();
    const result = cluster.failover(5, 12);
    console.log("\nFailover result:", result);
    console.log("After failover:");
    cluster.show();
    console.log("Production failover also requires fencing to prevent split brain.");
}

main();
