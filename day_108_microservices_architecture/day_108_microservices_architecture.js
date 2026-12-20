"use strict";

/*
 * Day 108 - Microservices Architecture
 * Node.js standard-library service registry and dependency graph.
 * Run: node day_108_microservices_architecture.js
 */

class Service {
    constructor(name, baseUrl, owner, dependencies = []) {
        this.name = name;
        this.baseUrl = baseUrl;
        this.owner = owner;
        this.dependencies = dependencies;
    }

    validate() {
        if (!/^[a-z0-9-]+$/i.test(this.name)) {
            throw new Error("Service name must be alphanumeric.");
        }
        if (!/^https?:\/\//.test(this.baseUrl)) {
            throw new Error("Service URL must use HTTP or HTTPS.");
        }
        if (!this.owner.trim()) {
            throw new Error("A service must have an owning team.");
        }
    }
}

class ServiceRegistry {
    constructor() {
        this.services = new Map();
    }

    register(service) {
        service.validate();
        if (this.services.has(service.name)) {
            throw new Error("Duplicate service: " + service.name);
        }
        this.services.set(service.name, service);
    }

    resolve(name) {
        const service = this.services.get(name);
        if (!service) throw new Error("Service is not registered: " + name);
        return service.baseUrl;
    }

    validateDependencies() {
        const errors = [];
        for (const service of this.services.values()) {
            for (const dependency of service.dependencies) {
                if (!this.services.has(dependency)) {
                    errors.push(service.name + " depends on unknown service " + dependency);
                }
            }
        }
        return errors;
    }

    callPlan(start) {
        if (!this.services.has(start)) throw new Error("Unknown service: " + start);
        const visiting = new Set();
        const visited = new Set();
        const order = [];
        const visit = (name) => {
            if (visiting.has(name)) throw new Error("Dependency cycle at " + name);
            if (visited.has(name)) return;
            const service = this.services.get(name);
            if (!service) throw new Error("Unknown dependency: " + name);
            visiting.add(name);
            for (const dependency of service.dependencies) visit(dependency);
            visiting.delete(name);
            visited.add(name);
            order.push(name);
        };
        visit(start);
        return order;
    }
}

function main() {
    const registry = new ServiceRegistry();
    registry.register(new Service("identity", "http://identity:8000", "Platform"));
    registry.register(new Service("catalog", "http://catalog:8000", "Commerce", ["identity"]));
    registry.register(new Service("inventory", "http://inventory:8000", "Operations"));
    registry.register(new Service("orders", "http://orders:8000", "Commerce",
        ["identity", "catalog", "inventory"]));

    console.log("Discovery:", registry.resolve("orders"));
    console.log("Dependency checks:", registry.validateDependencies());
    console.log("Dependency-first plan:", registry.callPlan("orders").join(" -> "));
    try {
        registry.resolve("payments");
    } catch (error) {
        console.log("Expected discovery failure:", error.message);
    }
    console.log("Production note: replace this local Map with DNS, a platform");
    console.log("service registry, or orchestrator discovery and secure the calls.");
}

main();
