"use strict";

/**
 * Cloud Fundamentals: Infrastructure Footprint Analyzer
 * Runtime: Node.js 18+
 *
 * Analyzes compute, storage, networking, regions and availability zones.
 */

class CloudInfrastructureAnalyzer {
    static VALID_TYPES = new Set(["compute", "storage", "network"]);

    constructor(zones, resources) {
        this.zones = zones;
        this.resources = resources;
        this.validate();
    }

    validate() {
        if (!Array.isArray(this.zones) ||
            !Array.isArray(this.resources)) {
            throw new TypeError("Zones and resources must be arrays.");
        }

        if (this.zones.length === 0 || this.resources.length === 0) {
            throw new Error("Infrastructure inventory cannot be empty.");
        }

        const zoneLookup = new Map();
        const resourceIds = new Set();

        for (const zone of this.zones) {
            if (!zone.name || !zone.region) {
                throw new Error("Zone name and region are required.");
            }

            if (zoneLookup.has(zone.name)) {
                throw new Error(`Duplicate availability zone: ${zone.name}`);
            }

            zoneLookup.set(zone.name, zone.region);
        }

        for (const resource of this.resources) {
            if (!resource.id || !resource.service) {
                throw new Error("Resource ID and service are required.");
            }

            if (resourceIds.has(resource.id)) {
                throw new Error(`Duplicate resource ID: ${resource.id}`);
            }

            resourceIds.add(resource.id);

            if (!CloudInfrastructureAnalyzer.VALID_TYPES.has(
                resource.type
            )) {
                throw new Error(`Invalid resource type: ${resource.type}`);
            }

            if (!Number.isFinite(resource.capacity) ||
                resource.capacity <= 0) {
                throw new Error(
                    `${resource.id}: capacity must be a positive number.`
                );
            }

            if (zoneLookup.get(resource.zone) !== resource.region) {
                throw new Error(
                    `${resource.id}: invalid region and availability zone.`
                );
            }

            if (resource.type !== "network" && resource.public === true) {
                throw new Error(
                    `${resource.id}: only network resources can be public.`
                );
            }

            if (typeof resource.public !== "boolean") {
                throw new Error(
                    `${resource.id}: public must be a boolean.`
                );
            }
        }
    }

    analyze() {
        const report = {
            totalResources: this.resources.length,
            resourceTypes: {},
            regions: new Map(),
            services: new Map()
        };

        for (const resource of this.resources) {
            report.resourceTypes[resource.type] =
                (report.resourceTypes[resource.type] || 0) + 1;

            if (!report.regions.has(resource.region)) {
                report.regions.set(resource.region, {
                    resources: 0,
                    zones: new Set(),
                    compute: 0,
                    storage: 0,
                    network: 0,
                    publicEndpoints: 0
                });
            }

            if (!report.services.has(resource.service)) {
                report.services.set(resource.service, {
                    zones: new Set(),
                    compute: 0,
                    storage: 0,
                    network: 0,
                    publicEndpoints: 0
                });
            }

            const region = report.regions.get(resource.region);
            const service = report.services.get(resource.service);

            region.resources++;
            region.zones.add(resource.zone);
            service.zones.add(resource.zone);

            const capacityKey = resource.type;

            region[capacityKey] += resource.capacity;
            service[capacityKey] += resource.capacity;

            if (resource.public) {
                region.publicEndpoints++;
                service.publicEndpoints++;
            }
        }

        return report;
    }

    printReport(report) {
        console.log("\n" + "=".repeat(65));
        console.log("       CLOUD INFRASTRUCTURE FOOTPRINT REPORT");
        console.log("=".repeat(65));

        console.log(`\nTotal resources: ${report.totalResources}`);

        console.log("\nRESOURCE DISTRIBUTION");

        for (const [type, count] of Object.entries(report.resourceTypes)) {
            console.log(`  ${type.padEnd(12)}: ${count}`);
        }

        console.log("\nREGIONAL INFRASTRUCTURE");

        for (const [name, data] of [...report.regions.entries()].sort()) {
            console.log(`\nRegion: ${name}`);
            console.log(`  Resources:          ${data.resources}`);
            console.log(`  Availability zones: ${data.zones.size}`);
            console.log(`  Compute capacity:   ${data.compute.toFixed(2)} vCPU`);
            console.log(`  Storage capacity:   ${data.storage.toFixed(2)} GB`);
            console.log(`  Network capacity:   ${data.network.toFixed(2)} Mbps`);
            console.log(`  Public endpoints:   ${data.publicEndpoints}`);
        }

        console.log("\nSERVICE AVAILABILITY ANALYSIS");

        for (const [name, data] of [...report.services.entries()].sort()) {
            const multiAZ = data.zones.size >= 2 && data.compute > 0;

            console.log(`\nService: ${name}`);
            console.log(`  Availability zones: ${data.zones.size}`);
            console.log(
                `  Compute deployment: ${multiAZ ? "MULTI-AZ" : "NOT MULTI-AZ"}`
            );
            console.log(`  Compute: ${data.compute.toFixed(2)} vCPU`);
            console.log(`  Storage: ${data.storage.toFixed(2)} GB`);
            console.log(`  Network: ${data.network.toFixed(2)} Mbps`);
            console.log(`  Public endpoints: ${data.publicEndpoints}`);
        }

        console.log("\n" + "=".repeat(65));
    }
}

function createSampleInfrastructure() {
    const zones = [
        { name: "ap-south-1a", region: "ap-south-1" },
        { name: "ap-south-1b", region: "ap-south-1" },
        { name: "us-east-1a", region: "us-east-1" },
        { name: "us-east-1b", region: "us-east-1" }
    ];

    const resources = [
        { id: "C001", service: "web-platform", type: "compute",
          region: "ap-south-1", zone: "ap-south-1a",
          capacity: 8, public: false },
        { id: "C002", service: "web-platform", type: "compute",
          region: "ap-south-1", zone: "ap-south-1b",
          capacity: 8, public: false },
        { id: "C003", service: "analytics", type: "compute",
          region: "us-east-1", zone: "us-east-1a",
          capacity: 16, public: false },
        { id: "S001", service: "web-platform", type: "storage",
          region: "ap-south-1", zone: "ap-south-1a",
          capacity: 500, public: false },
        { id: "S002", service: "web-platform", type: "storage",
          region: "ap-south-1", zone: "ap-south-1b",
          capacity: 500, public: false },
        { id: "S003", service: "analytics", type: "storage",
          region: "us-east-1", zone: "us-east-1a",
          capacity: 1000, public: false },
        { id: "N001", service: "web-platform", type: "network",
          region: "ap-south-1", zone: "ap-south-1a",
          capacity: 1000, public: true },
        { id: "N002", service: "analytics", type: "network",
          region: "us-east-1", zone: "us-east-1a",
          capacity: 500, public: false }
    ];

    return { zones, resources };
}

function main() {
    try {
        const { zones, resources } = createSampleInfrastructure();
        const analyzer = new CloudInfrastructureAnalyzer(zones, resources);
        analyzer.printReport(analyzer.analyze());
    } catch (error) {
        console.error(`ERROR: ${error.message}`);
        process.exitCode = 1;
    }
}

if (require.main === module) {
    main();
}

module.exports = { CloudInfrastructureAnalyzer };
