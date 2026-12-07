"use strict";

/*
 * Docker Compose Event-Driven Orchestration Model
 *
 * Implements:
 * - Service registry
 * - Dependency graph
 * - Startup and shutdown orchestration
 * - Health-check events
 * - Environment interpolation
 * - Profile activation
 * - Restart decisions
 * - Failure propagation
 * - Deployment audit events
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const EventEmitter = require("node:events");
const fs = require("node:fs");
const path = require("node:path");

class ComposeError extends Error {}

class ConfigurationError extends ComposeError {}

class DependencyError extends ComposeError {}

const State = Object.freeze({
    CREATED: "created",
    STARTING: "starting",
    RUNNING: "running",
    HEALTHY: "healthy",
    UNHEALTHY: "unhealthy",
    FAILED: "failed",
    STOPPING: "stopping",
    STOPPED: "stopped"
});

const Condition = Object.freeze({
    STARTED: "service_started",
    HEALTHY: "service_healthy",
    COMPLETED: "service_completed_successfully"
});

const RestartPolicy = Object.freeze({
    NO: "no",
    ALWAYS: "always",
    ON_FAILURE: "on-failure",
    UNLESS_STOPPED: "unless-stopped"
});

class Service {
    constructor(configuration) {
        const {
            name,
            image,
            dependencies = [],
            environment = {},
            ports = [],
            profiles = [],
            healthcheck = null,
            restart = RestartPolicy.NO,
            command = null
        } = configuration;

        this.name = name;
        this.image = image;
        this.dependencies = dependencies.map(item => ({
            service: item.service,
            condition: item.condition || Condition.STARTED
        }));

        this.environment = Object.freeze({ ...environment });
        this.ports = ports.map(port => ({ ...port }));
        this.profiles = new Set(profiles);
        this.healthcheck = healthcheck;
        this.restart = restart;
        this.command = command;
        this.state = State.CREATED;
        this.failureReason = null;
        this.failureCount = 0;

        this.validate();
    }

    validate() {
        if (!/^[a-zA-Z0-9_-]+$/.test(this.name || "")) {
            throw new ConfigurationError("Invalid service name");
        }

        if (typeof this.image !== "string" || !this.image.trim()) {
            throw new ConfigurationError(
                `Image is required for ${this.name}`
            );
        }

        if (!Object.values(RestartPolicy).includes(this.restart)) {
            throw new ConfigurationError(
                `Invalid restart policy for ${this.name}`
            );
        }

        for (const port of this.ports) {
            if (
                !Number.isInteger(port.host) ||
                !Number.isInteger(port.container) ||
                port.host < 1 ||
                port.host > 65535 ||
                port.container < 1 ||
                port.container > 65535
            ) {
                throw new ConfigurationError(
                    `Invalid port mapping in ${this.name}`
                );
            }
        }

        if (this.healthcheck) {
            if (
                !Number.isInteger(this.healthcheck.retries) ||
                this.healthcheck.retries < 1
            ) {
                throw new ConfigurationError(
                    `Invalid health-check retries for ${this.name}`
                );
            }
        }
    }
}

class EnvironmentResolver {
    static resolve(configuration, processEnvironment = {}) {
        const output = {};

        const available = {
            ...processEnvironment,
            ...configuration
        };

        for (const [key, rawValue] of Object.entries(configuration)) {
            if (typeof rawValue !== "string") {
                throw new ConfigurationError(
                    `Environment value ${key} must be a string`
                );
            }

            output[key] = rawValue.replace(
                /\$\{([A-Za-z_][A-Za-z0-9_]*)(?::([-?])(.*?))?\}/g,
                (_, variable, operator, argument) => {
                    const value = available[variable];

                    if (value !== undefined && value !== "") {
                        return String(value);
                    }

                    if (operator === "-") {
                        return argument;
                    }

                    if (operator === "?") {
                        throw new ConfigurationError(
                            argument || `Missing ${variable}`
                        );
                    }

                    throw new ConfigurationError(
                        `Environment variable ${variable} is undefined`
                    );
                }
            );
        }

        return Object.freeze(output);
    }

    static loadFile(filePath) {
        const absolutePath = path.resolve(filePath);

        if (!fs.existsSync(absolutePath)) {
            throw new ConfigurationError(
                `Environment file not found: ${absolutePath}`
            );
        }

        const result = {};

        for (const [index, rawLine] of fs
            .readFileSync(absolutePath, "utf8")
            .split(/\r?\n/)
            .entries()) {

            const line = rawLine.trim();

            if (!line || line.startsWith("#")) {
                continue;
            }

            const match = line.match(
                /^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/
            );

            if (!match) {
                throw new ConfigurationError(
                    `Invalid environment entry at line ${index + 1}`
                );
            }

            result[match[1]] = match[2].replace(
                /^(['"])(.*)\1$/,
                "$2"
            );
        }

        return result;
    }
}

class ComposeEngine extends EventEmitter {
    constructor(projectName) {
        super();

        if (!projectName || !projectName.trim()) {
            throw new ConfigurationError("Project name is required");
        }

        this.projectName = projectName;
        this.services = new Map();
        this.events = [];
        this.started = false;
        this.stopped = false;
        this.operationLock = Promise.resolve();
    }

    addService(service) {
        if (!(service instanceof Service)) {
            throw new ConfigurationError("Expected a Service instance");
        }

        if (this.services.has(service.name)) {
            throw new ConfigurationError(
                `Duplicate service: ${service.name}`
            );
        }

        this.services.set(service.name, service);
        return this;
    }

    log(type, service, details = "") {
        const event = Object.freeze({
            sequence: this.events.length + 1,
            timestamp: new Date().toISOString(),
            type,
            service,
            details
        });

        this.events.push(event);
        this.emit("service-event", event);
    }

    validate() {
        if (this.services.size === 0) {
            throw new ConfigurationError("No services configured");
        }

        const hostPorts = new Map();

        for (const service of this.services.values()) {
            for (const dependency of service.dependencies) {
                if (!this.services.has(dependency.service)) {
                    throw new DependencyError(
                        `${service.name} depends on missing service ` +
                        dependency.service
                    );
                }

                if (dependency.service === service.name) {
                    throw new DependencyError(
                        `${service.name} cannot depend on itself`
                    );
                }

                if (!Object.values(Condition).includes(dependency.condition)) {
                    throw new ConfigurationError(
                        `Invalid dependency condition: ${dependency.condition}`
                    );
                }
            }

            for (const port of service.ports) {
                if (hostPorts.has(port.host)) {
                    throw new ConfigurationError(
                        `Host port ${port.host} is duplicated`
                    );
                }

                hostPorts.set(port.host, service.name);
            }
        }

        this.topologicalOrder();
    }

    topologicalOrder(enabledProfiles = []) {
        const profiles = new Set(enabledProfiles);

        const active = new Set(
            [...this.services.values()]
                .filter(service =>
                    service.profiles.size === 0 ||
                    [...service.profiles].some(profile =>
                        profiles.has(profile)
                    )
                )
                .map(service => service.name)
        );

        const indegree = new Map();
        const adjacency = new Map();

        for (const name of active) {
            indegree.set(name, 0);
            adjacency.set(name, []);
        }

        for (const name of active) {
            const service = this.services.get(name);

            for (const dependency of service.dependencies) {
                if (!active.has(dependency.service)) {
                    throw new DependencyError(
                        `${name} requires inactive service ${dependency.service}`
                    );
                }

                adjacency.get(dependency.service).push(name);
                indegree.set(name, indegree.get(name) + 1);
            }
        }

        const queue = [...active]
            .filter(name => indegree.get(name) === 0)
            .sort();

        const order = [];

        while (queue.length > 0) {
            const current = queue.shift();
            order.push(current);

            for (const dependent of adjacency.get(current)) {
                const nextDegree = indegree.get(dependent) - 1;
                indegree.set(dependent, nextDegree);

                if (nextDegree === 0) {
                    queue.push(dependent);
                }
            }
        }

        if (order.length !== active.size) {
            throw new DependencyError(
                "Circular dependency detected"
            );
        }

        return order;
    }

    dependencySatisfied(dependency) {
        const parent = this.services.get(dependency.service);

        switch (dependency.condition) {
            case Condition.STARTED:
                return [
                    State.STARTING,
                    State.RUNNING,
                    State.HEALTHY
                ].includes(parent.state);

            case Condition.HEALTHY:
                return parent.state === State.HEALTHY;

            case Condition.COMPLETED:
                return parent.state === State.STOPPED;

            default:
                return false;
        }
    }

    async startService(service) {
        for (const dependency of service.dependencies) {
            if (!this.dependencySatisfied(dependency)) {
                throw new DependencyError(
                    `${service.name} cannot start: ${dependency.service} ` +
                    `has not satisfied ${dependency.condition}`
                );
            }
        }

        service.state = State.STARTING;
        this.log("starting", service.name, service.image);

        // A real engine would invoke Docker Engine API here.
        await Promise.resolve();

        service.state = State.RUNNING;
        this.log("running", service.name);

        if (service.healthcheck) {
            const healthy = await this.performHealthCheck(service);

            if (!healthy) {
                service.state = State.UNHEALTHY;
                throw new ComposeError(
                    `${service.name} failed its health check`
                );
            }

            service.state = State.HEALTHY;
            this.log("healthy", service.name);
        }

        return service;
    }

    async performHealthCheck(service) {
        const retries = service.healthcheck.retries;

        for (let attempt = 1; attempt <= retries; attempt++) {
            try {
                // Demonstration health probe.
                await Promise.resolve(true);
                this.log(
                    "health_probe_passed",
                    service.name,
                    `Attempt ${attempt}`
                );
                return true;
            } catch (error) {
                this.log(
                    "health_probe_failed",
                    service.name,
                    error.message
                );
            }
        }

        return false;
    }

    async start(enabledProfiles = []) {
        // Serialize concurrent lifecycle operations.
        const operation = this.operationLock.then(async () => {
            this.validate();

            if (this.started && !this.stopped) {
                throw new ComposeError("Project is already running");
            }

            const order = this.topologicalOrder(enabledProfiles);

            this.stopped = false;
            const successfullyStarted = [];

            try {
                for (const name of order) {
                    const service = this.services.get(name);

                    await this.startService(service);
                    successfullyStarted.push(name);
                }

                this.started = true;

                this.log(
                    "project_started",
                    this.projectName,
                    order.join(", ")
                );

                return order;
            } catch (error) {
                this.log("project_start_failed", this.projectName, error.message);

                // Roll back services started during this deployment attempt.
                for (const name of successfullyStarted.reverse()) {
                    const service = this.services.get(name);
                    service.state = State.STOPPED;
                    this.log("rollback_stopped", name);
                }

                throw error;
            }
        });

        this.operationLock = operation.catch(() => {});
        return operation;
    }

    async stop(enabledProfiles = []) {
        const operation = this.operationLock.then(async () => {
            const order = this.topologicalOrder(enabledProfiles);

            for (const name of order.reverse()) {
                const service = this.services.get(name);

                if (
                    service.state === State.RUNNING ||
                    service.state === State.HEALTHY ||
                    service.state === State.UNHEALTHY ||
                    service.state === State.FAILED
                ) {
                    service.state = State.STOPPING;
                    this.log("stopping", name);

                    await Promise.resolve();

                    service.state = State.STOPPED;
                    this.log("stopped", name);
                }
            }

            this.started = false;
            this.stopped = true;

            this.log("project_stopped", this.projectName);
        });

        this.operationLock = operation.catch(() => {});
        return operation;
    }

    recordFailure(name, reason) {
        const service = this.services.get(name);

        if (!service) {
            throw new ConfigurationError(`Unknown service: ${name}`);
        }

        service.state = State.FAILED;
        service.failureReason = reason;
        service.failureCount++;

        this.log("failure", name, reason);

        const shouldRestart =
            service.restart === RestartPolicy.ALWAYS ||
            service.restart === RestartPolicy.UNLESS_STOPPED ||
            service.restart === RestartPolicy.ON_FAILURE;

        return {
            service: name,
            restartRequired: shouldRestart,
            restartPolicy: service.restart,
            failureCount: service.failureCount
        };
    }

    report() {
        return {
            project: this.projectName,
            services: [...this.services.values()].map(service => ({
                name: service.name,
                image: service.image,
                state: service.state,
                dependencies: service.dependencies,
                ports: service.ports,
                profiles: [...service.profiles],
                failureReason: service.failureReason
            })),
            events: this.events
        };
    }
}

function createApplication() {
    const engine = new ComposeEngine("enterprise-platform");

    engine.addService(new Service({
        name: "database",
        image: "postgres:18",
        ports: [{ host: 5432, container: 5432 }],
        environment: {
            POSTGRES_DB: "enterprise",
            POSTGRES_USER: "appuser"
        },
        healthcheck: {
            retries: 5,
            interval: 5,
            test: "pg_isready"
        },
        restart: RestartPolicy.UNLESS_STOPPED
    }));

    engine.addService(new Service({
        name: "cache",
        image: "redis:8",
        healthcheck: {
            retries: 3,
            interval: 5,
            test: "redis-cli ping"
        },
        restart: RestartPolicy.ALWAYS
    }));

    engine.addService(new Service({
        name: "api",
        image: "enterprise-api:1.0",
        dependencies: [
            {
                service: "database",
                condition: Condition.HEALTHY
            },
            {
                service: "cache",
                condition: Condition.HEALTHY
            }
        ],
        ports: [{ host: 8000, container: 8000 }],
        environment: {
            APP_ENV: "${APP_ENV:-production}",
            DATABASE_HOST: "database",
            REDIS_HOST: "cache"
        },
        healthcheck: {
            retries: 3,
            interval: 10,
            test: "GET /health"
        },
        restart: RestartPolicy.ON_FAILURE
    }));

    engine.addService(new Service({
        name: "web",
        image: "nginx:alpine",
        dependencies: [
            {
                service: "api",
                condition: Condition.HEALTHY
            }
        ],
        ports: [{ host: 8080, container: 80 }],
        restart: RestartPolicy.UNLESS_STOPPED
    }));

    engine.addService(new Service({
        name: "worker",
        image: "enterprise-worker:1.0",
        dependencies: [
            {
                service: "database",
                condition: Condition.HEALTHY
            },
            {
                service: "cache",
                condition: Condition.HEALTHY
            }
        ],
        profiles: ["background"],
        restart: RestartPolicy.ON_FAILURE
    }));

    return engine;
}

async function runTests() {
    const engine = createApplication();

    const order = engine.topologicalOrder();

    if (
        order.indexOf("database") > order.indexOf("api") ||
        order.indexOf("api") > order.indexOf("web")
    ) {
        throw new Error("Dependency ordering test failed");
    }

    const resolved = EnvironmentResolver.resolve({
        APP_ENV: "${MISSING:-development}"
    });

    if (resolved.APP_ENV !== "development") {
        throw new Error("Environment interpolation test failed");
    }

    const cyclic = new ComposeEngine("cycle-test");

    cyclic.addService(new Service({
        name: "a",
        image: "image-a",
        dependencies: [{ service: "b" }]
    }));

    cyclic.addService(new Service({
        name: "b",
        image: "image-b",
        dependencies: [{ service: "a" }]
    }));

    let cycleDetected = false;

    try {
        cyclic.validate();
    } catch (error) {
        cycleDetected = error instanceof DependencyError;
    }

    if (!cycleDetected) {
        throw new Error("Cycle detection test failed");
    }

    const failure = engine.recordFailure(
        "api",
        "Simulated process termination"
    );

    if (!failure.restartRequired) {
        throw new Error("Restart policy test failed");
    }

    console.log("All JavaScript assertions passed.");
}

async function main() {
    try {
        await runTests();

        const engine = createApplication();

        engine.on("service-event", event => {
            console.log(
                `[${event.sequence}] ${event.type}: ` +
                `${event.service} ${event.details}`
            );
        });

        await engine.start(["background"]);

        console.log(
            "\nDeployment report:\n",
            JSON.stringify(engine.report(), null, 2)
        );

        await engine.stop(["background"]);

        console.log("\nDeployment simulation completed.");
    } catch (error) {
        console.error("Deployment error:", error.message);
        process.exitCode = 1;
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    Service,
    ComposeEngine,
    EnvironmentResolver,
    State,
    Condition,
    RestartPolicy
};
