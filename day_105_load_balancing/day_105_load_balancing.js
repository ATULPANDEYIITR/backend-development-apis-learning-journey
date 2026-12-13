"use strict";

/*
 * Load Balancing Simulator
 * Runtime: Node.js 18+
 *
 * Features:
 * - Horizontal scaling
 * - Health checks
 * - Round-robin
 * - Least-connections
 * - Weighted round-robin
 * - Connection tracking
 * - Graceful server draining
 * - Input validation
 */

const Algorithm = Object.freeze({
    ROUND_ROBIN: "round_robin",
    LEAST_CONNECTIONS: "least_connections",
    WEIGHTED_ROUND_ROBIN: "weighted_round_robin"
});

class Server {
    constructor(id, address, weight = 1) {
        if (typeof id !== "string" || !id.trim()) {
            throw new TypeError("Server ID must be a non-empty string.");
        }

        if (typeof address !== "string" || !address.trim()) {
            throw new TypeError("Server address must be a non-empty string.");
        }

        if (!Number.isSafeInteger(weight) || weight <= 0) {
            throw new RangeError("Weight must be a positive integer.");
        }

        this.id = id.trim();
        this.address = address.trim();
        this.weight = weight;
        this.healthy = true;
        this.activeConnections = 0;
        this.totalRequests = 0;
        this.draining = false;
    }
}

class LoadBalancer {
    constructor(algorithm = Algorithm.ROUND_ROBIN) {
        this.validateAlgorithm(algorithm);

        this.algorithm = algorithm;
        this.servers = new Map();
        this.roundRobinIndex = 0;
        this.weightedIndex = 0;
    }

    validateAlgorithm(algorithm) {
        if (!Object.values(Algorithm).includes(algorithm)) {
            throw new Error(`Unsupported algorithm: ${algorithm}`);
        }
    }

    addServer(server) {
        if (!(server instanceof Server)) {
            throw new TypeError("Expected a Server instance.");
        }

        if (this.servers.has(server.id)) {
            throw new Error(`Server ${server.id} already exists.`);
        }

        this.servers.set(server.id, server);
        console.log(`Added server: ${server.id}`);
    }

    removeServer(id) {
        const server = this.getServer(id);

        if (server.activeConnections > 0) {
            server.draining = true;
            console.log(`Server ${id} marked for draining.`);
            return;
        }

        this.servers.delete(id);
        console.log(`Removed server: ${id}`);
    }

    getServer(id) {
        const server = this.servers.get(id);

        if (!server) {
            throw new Error(`Unknown server: ${id}`);
        }

        return server;
    }

    setHealth(id, healthy) {
        if (typeof healthy !== "boolean") {
            throw new TypeError("Health status must be boolean.");
        }

        const server = this.getServer(id);
        server.healthy = healthy;

        console.log(
            `${id}: ${healthy ? "HEALTHY" : "UNHEALTHY"}`
        );
    }

    healthCheckAll(probe) {
        if (typeof probe !== "function") {
            throw new TypeError("Health probe must be a function.");
        }

        for (const server of this.servers.values()) {
            if (server.draining) continue;

            try {
                const result = probe(server);
                server.healthy = result === true;
            } catch {
                server.healthy = false;
            }
        }
    }

    availableServers() {
        return [...this.servers.values()]
            .filter(server => server.healthy && !server.draining)
            .sort((a, b) => a.id.localeCompare(b.id));
    }

    selectRoundRobin(servers) {
        const server = servers[
            this.roundRobinIndex % servers.length
        ];

        this.roundRobinIndex =
            (this.roundRobinIndex + 1) % servers.length;

        return server;
    }

    selectLeastConnections(servers) {
        return servers.reduce((best, current) => {
            if (
                current.activeConnections < best.activeConnections ||
                (
                    current.activeConnections === best.activeConnections &&
                    current.totalRequests < best.totalRequests
                ) ||
                (
                    current.activeConnections === best.activeConnections &&
                    current.totalRequests === best.totalRequests &&
                    current.id < best.id
                )
            ) {
                return current;
            }

            return best;
        });
    }

    selectWeightedRoundRobin(servers) {
        const totalWeight = servers.reduce(
            (sum, server) => sum + server.weight,
            0
        );

        const position = this.weightedIndex % totalWeight;
        this.weightedIndex = (this.weightedIndex + 1) % totalWeight;

        let currentPosition = 0;

        for (const server of servers) {
            currentPosition += server.weight;

            if (position < currentPosition) {
                return server;
            }
        }

        throw new Error("Weighted selection failed.");
    }

    selectServer() {
        const available = this.availableServers();

        if (available.length === 0) {
            throw new Error("No healthy servers available.");
        }

        switch (this.algorithm) {
            case Algorithm.ROUND_ROBIN:
                return this.selectRoundRobin(available);

            case Algorithm.LEAST_CONNECTIONS:
                return this.selectLeastConnections(available);

            case Algorithm.WEIGHTED_ROUND_ROBIN:
                return this.selectWeightedRoundRobin(available);

            default:
                throw new Error("Invalid balancing algorithm.");
        }
    }

    dispatchRequest() {
        const server = this.selectServer();

        if (
            server.activeConnections >= Number.MAX_SAFE_INTEGER ||
            server.totalRequests >= Number.MAX_SAFE_INTEGER
        ) {
            throw new RangeError("Server counter limit reached.");
        }

        server.activeConnections++;
        server.totalRequests++;

        console.log(`Request routed to ${server.id}`);

        return server.id;
    }

    completeRequest(id) {
        const server = this.getServer(id);

        if (server.activeConnections <= 0) {
            throw new Error(`No active request on ${id}.`);
        }

        server.activeConnections--;

        if (server.draining && server.activeConnections === 0) {
            this.servers.delete(id);
            console.log(`Drained server removed: ${id}`);
        }
    }

    scaleOut(id, address, weight = 1) {
        this.addServer(new Server(id, address, weight));
    }

    scaleIn(id) {
        this.removeServer(id);
    }

    setAlgorithm(algorithm) {
        this.validateAlgorithm(algorithm);
        this.algorithm = algorithm;
    }

    displayStatus() {
        console.log("\nLOAD BALANCER STATUS");

        for (const server of this.servers.values()) {
            console.log({
                id: server.id,
                address: server.address,
                healthy: server.healthy,
                activeConnections: server.activeConnections,
                totalRequests: server.totalRequests,
                weight: server.weight,
                draining: server.draining
            });
        }
    }
}

function demonstrate() {
    const balancer = new LoadBalancer();

    balancer.addServer(new Server("S1", "10.0.0.1:8080", 3));
    balancer.addServer(new Server("S2", "10.0.0.2:8080", 2));
    balancer.addServer(new Server("S3", "10.0.0.3:8080", 1));

    console.log("\nROUND ROBIN");

    const requests = [];

    for (let i = 0; i < 6; i++) {
        requests.push(balancer.dispatchRequest());
    }

    balancer.displayStatus();

    for (const id of requests) {
        balancer.completeRequest(id);
    }

    console.log("\nHEALTH CHECK");
    balancer.setHealth("S2", false);

    console.log("\nLEAST CONNECTIONS");
    balancer.setAlgorithm(Algorithm.LEAST_CONNECTIONS);

    const activeRequests = [];

    for (let i = 0; i < 5; i++) {
        activeRequests.push(balancer.dispatchRequest());
    }

    balancer.displayStatus();

    console.log("\nHORIZONTAL SCALING OUT");
    balancer.scaleOut("S4", "10.0.0.4:8080", 2);

    balancer.setHealth("S2", true);

    console.log("\nWEIGHTED ROUND ROBIN");
    balancer.setAlgorithm(Algorithm.WEIGHTED_ROUND_ROBIN);

    for (let i = 0; i < 6; i++) {
        const id = balancer.dispatchRequest();
        balancer.completeRequest(id);
    }

    console.log("\nHORIZONTAL SCALING IN");
    balancer.scaleIn("S4");

    for (const id of activeRequests) {
        balancer.completeRequest(id);
    }

    balancer.displayStatus();
}

try {
    demonstrate();
} catch (error) {
    console.error("Load balancer error:", error.message);
    process.exitCode = 1;
}
