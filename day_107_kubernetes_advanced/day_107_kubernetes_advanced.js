"use strict";

/*
 * Kubernetes Advanced Configuration Validator and Simulator.
 *
 * Features:
 * - Ingress
 * - Horizontal Pod Autoscaling
 * - Health probes
 * - Rolling updates
 * - CPU and memory resource limits
 *
 * Run:
 * node kubernetes_advanced.js
 * node kubernetes_advanced.js config.json
 */

const fs = require("node:fs");

class ValidationError extends Error {
    constructor(message) {
        super(message);
        this.name = "ValidationError";
    }
}

function requireInteger(value, name, minimum = 0) {
    if (!Number.isSafeInteger(value) || value < minimum) {
        throw new ValidationError(
            `${name} must be an integer greater than or equal to ${minimum}.`
        );
    }
}

function validateProbe(probe, name) {
    const errors = [];

    if (!probe || typeof probe !== "object" || Array.isArray(probe)) {
        return [`${name}: probe must be an object.`];
    }

    if (typeof probe.path !== "string" || !probe.path.startsWith("/")) {
        errors.push(`${name}: path must start with '/'.`);
    }

    if (!Number.isInteger(probe.port) ||
        probe.port < 1 || probe.port > 65535) {
        errors.push(`${name}: invalid port.`);
    }

    for (const field of [
        "initial_delay_seconds",
        "period_seconds",
        "timeout_seconds",
        "failure_threshold"
    ]) {
        const value = probe[field] ?? {
            initial_delay_seconds: 5,
            period_seconds: 10,
            timeout_seconds: 2,
            failure_threshold: 3
        }[field];

        const minimum = field === "initial_delay_seconds" ? 0 : 1;

        if (!Number.isSafeInteger(value) || value < minimum) {
            errors.push(`${name}: invalid ${field}.`);
        }
    }

    return errors;
}

function validateResources(resources) {
    const errors = [];

    if (!resources || typeof resources !== "object") {
        return ["Resources configuration is required."];
    }

    const fields = [
        "cpu_request_millicores",
        "cpu_limit_millicores",
        "memory_request_mib",
        "memory_limit_mib"
    ];

    for (const field of fields) {
        try {
            requireInteger(resources[field], field, 1);
        } catch (error) {
            errors.push(error.message);
        }
    }

    if (
        Number.isSafeInteger(resources.cpu_request_millicores) &&
        Number.isSafeInteger(resources.cpu_limit_millicores) &&
        resources.cpu_limit_millicores < resources.cpu_request_millicores
    ) {
        errors.push("CPU limit cannot be below CPU request.");
    }

    if (
        Number.isSafeInteger(resources.memory_request_mib) &&
        Number.isSafeInteger(resources.memory_limit_mib) &&
        resources.memory_limit_mib < resources.memory_request_mib
    ) {
        errors.push("Memory limit cannot be below memory request.");
    }

    return errors;
}

function validateAutoscaling(config) {
    const errors = [];

    if (!config || typeof config !== "object") {
        return ["Autoscaling configuration is required."];
    }

    for (const field of ["min_replicas", "max_replicas"]) {
        try {
            requireInteger(config[field], field, 1);
        } catch (error) {
            errors.push(error.message);
        }
    }

    for (const field of [
        "target_cpu_utilization",
        "target_memory_utilization"
    ]) {
        if (!Number.isInteger(config[field]) ||
            config[field] < 1 || config[field] > 100) {
            errors.push(`${field} must be between 1 and 100.`);
        }
    }

    if (
        Number.isInteger(config.min_replicas) &&
        Number.isInteger(config.max_replicas) &&
        config.max_replicas < config.min_replicas
    ) {
        errors.push("Maximum replicas cannot be below minimum.");
    }

    return errors;
}

function calculateReplicas(
    current,
    cpu,
    memory,
    autoscaling
) {
    requireInteger(current, "Current replicas", 1);

    if (current < autoscaling.min_replicas ||
        current > autoscaling.max_replicas) {
        throw new ValidationError("Current replicas outside configured bounds.");
    }

    if (!Number.isFinite(cpu) || cpu < 0 ||
        !Number.isFinite(memory) || memory < 0) {
        throw new ValidationError("Utilization must be non-negative numbers.");
    }

    const cpuDesired = Math.ceil(
        current * cpu / autoscaling.target_cpu_utilization
    );

    const memoryDesired = Math.ceil(
        current * memory / autoscaling.target_memory_utilization
    );

    return Math.max(
        autoscaling.min_replicas,
        Math.min(
            autoscaling.max_replicas,
            cpuDesired,
            memoryDesired
        )
    ) === autoscaling.min_replicas
        ? autoscaling.min_replicas
        : Math.min(
            autoscaling.max_replicas,
            Math.max(cpuDesired, memoryDesired)
        );
}

function validateIngress(ingress) {
    const errors = [];

    if (!ingress || typeof ingress !== "object") {
        return ["Ingress configuration is required."];
    }

    const hostnamePattern =
        /^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)(?:\.(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?))*$/i;

    if (typeof ingress.host !== "string" ||
        !hostnamePattern.test(ingress.host)) {
        errors.push("Invalid ingress hostname.");
    }

    if (typeof ingress.path !== "string" ||
        !ingress.path.startsWith("/")) {
        errors.push("Ingress path must start with '/'.");
    }

    if (typeof ingress.service_name !== "string" ||
        ingress.service_name.length === 0) {
        errors.push("Service name is required.");
    }

    if (!Number.isInteger(ingress.service_port) ||
        ingress.service_port < 1 || ingress.service_port > 65535) {
        errors.push("Invalid service port.");
    }

    if (typeof ingress.tls_enabled !== "boolean") {
        errors.push("TLS setting must be boolean.");
    }

    return errors;
}

function calculateRollingUpdate(replicas, policy) {
    requireInteger(replicas, "Replicas", 1);

    requireInteger(policy.max_surge, "max_surge");
    requireInteger(policy.max_unavailable, "max_unavailable");

    if (policy.max_unavailable >= replicas &&
        policy.max_surge === 0) {
        throw new ValidationError(
            "Rolling update could temporarily remove all available replicas."
        );
    }

    return {
        desired_replicas: replicas,
        maximum_during_update: replicas + policy.max_surge,
        minimum_available: replicas - policy.max_unavailable
    };
}

function validateConfiguration(config) {
    const errors = [];

    if (!config || typeof config !== "object" || Array.isArray(config)) {
        throw new ValidationError("Configuration must be a JSON object.");
    }

    if (typeof config.name !== "string" ||
        !/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(config.name) ||
        config.name.length > 63) {
        errors.push("Invalid deployment name.");
    }

    if (typeof config.namespace !== "string" ||
        !/^[a-z0-9]([-a-z0-9]*[a-z0-9])?$/.test(config.namespace) ||
        config.namespace.length > 63) {
        errors.push("Invalid namespace.");
    }

    try {
        requireInteger(config.replicas, "Replicas", 1);
    } catch (error) {
        errors.push(error.message);
    }

    errors.push(...validateResources(config.resources));
    errors.push(...validateAutoscaling(config.autoscaling));
    errors.push(...validateIngress(config.ingress));

    for (const name of ["liveness", "readiness", "startup"]) {
        errors.push(...validateProbe(config.probes?.[name], name));
    }

    try {
        calculateRollingUpdate(config.replicas, config.rolling_update);
    } catch (error) {
        errors.push(error.message);
    }

    if (
        config.autoscaling &&
        Number.isInteger(config.replicas) &&
        Number.isInteger(config.autoscaling.min_replicas) &&
        Number.isInteger(config.autoscaling.max_replicas) &&
        (
            config.replicas < config.autoscaling.min_replicas ||
            config.replicas > config.autoscaling.max_replicas
        )
    ) {
        errors.push("Initial replicas must be within autoscaling bounds.");
    }

    return errors;
}

function main() {
    const sample = {
        name: "advanced-web",
        namespace: "production",
        replicas: 3,
        resources: {
            cpu_request_millicores: 250,
            cpu_limit_millicores: 1000,
            memory_request_mib: 256,
            memory_limit_mib: 512
        },
        autoscaling: {
            min_replicas: 2,
            max_replicas: 10,
            target_cpu_utilization: 70,
            target_memory_utilization: 75
        },
        rolling_update: {
            max_surge: 1,
            max_unavailable: 1
        },
        ingress: {
            host: "app.example.com",
            path: "/",
            service_name: "web-service",
            service_port: 8080,
            tls_enabled: true
        },
        probes: {
            liveness: { path: "/health/live", port: 8080 },
            readiness: { path: "/health/ready", port: 8080 },
            startup: {
                path: "/health/startup",
                port: 8080,
                failure_threshold: 30,
                period_seconds: 10
            }
        }
    };

    if (process.argv.length > 3) {
        throw new ValidationError(
            "Usage: node kubernetes_advanced.js [config.json]"
        );
    }

    const config = process.argv[2]
        ? JSON.parse(fs.readFileSync(process.argv[2], "utf8"))
        : sample;

    const errors = validateConfiguration(config);

    const report = {
        deployment: config.name,
        namespace: config.namespace,
        valid: errors.length === 0,
        errors,
        ingress: config.ingress,
        autoscaling: config.autoscaling,
        resources: config.resources,
        rolling_update: errors.length === 0
            ? calculateRollingUpdate(config.replicas, config.rolling_update)
            : null
    };

    console.log(JSON.stringify(report, null, 2));

    if (errors.length > 0) {
        process.exitCode = 1;
        return;
    }

    const desired = calculateReplicas(
        config.replicas,
        85,
        60,
        config.autoscaling
    );

    console.log("\nAutoscaling simulation:");
    console.log(`Current replicas: ${config.replicas}`);
    console.log(`Desired replicas: ${desired}`);
}

try {
    main();
} catch (error) {
    console.error(`Error: ${error.message}`);
    process.exitCode = 1;
}
