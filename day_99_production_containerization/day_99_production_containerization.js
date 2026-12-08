"use strict";

/*
 * Production Containerization Policy Engine.
 * Runtime: Node.js 18+
 *
 * Implements an event-driven container build and deployment
 * evaluation system using multi-stage builds, image optimization,
 * non-root execution and health monitoring.
 */

const EventEmitter = require("node:events");
const crypto = require("node:crypto");


class ContainerError extends Error {
    constructor(message, code = "CONTAINER_ERROR") {
        super(message);
        this.name = "ContainerError";
        this.code = code;
    }
}


const StageKind = Object.freeze({
    BUILD: "BUILD",
    TEST: "TEST",
    RUNTIME: "RUNTIME"
});


const DeploymentState = Object.freeze({
    CREATED: "CREATED",
    BUILDING: "BUILDING",
    BUILT: "BUILT",
    DEPLOYING: "DEPLOYING",
    RUNNING: "RUNNING",
    FAILED: "FAILED",
    STOPPED: "STOPPED"
});


class ContainerStage {
    constructor({
        name,
        baseImage,
        kind,
        packages = [],
        artifacts = []
    }) {
        if (!name || !baseImage) {
            throw new ContainerError(
                "Stage name and base image are required.",
                "INVALID_STAGE"
            );
        }

        if (!Object.values(StageKind).includes(kind)) {
            throw new ContainerError(
                "Unsupported stage type.",
                "INVALID_STAGE_TYPE"
            );
        }

        this.name = name;
        this.baseImage = baseImage;
        this.kind = kind;
        this.packages = new Set(packages);
        this.artifacts = new Set(artifacts);
    }
}


class ContainerImage {
    constructor(config) {
        const required = [
            "name",
            "version",
            "stages",
            "runtimeUser",
            "port",
            "sizeMB",
            "healthPath"
        ];

        for (const key of required) {
            if (config[key] === undefined || config[key] === null) {
                throw new ContainerError(
                    `Missing configuration: ${key}`
                );
            }
        }

        this.name = config.name;
        this.version = config.version;
        this.stages = config.stages;
        this.runtimeUser = config.runtimeUser;
        this.port = config.port;
        this.sizeMB = config.sizeMB;
        this.healthPath = config.healthPath;
        this.digest = null;
    }
}


class ImagePolicy {
    constructor({
        maximumSizeMB = 250,
        requireNonRoot = true,
        requireMultiStage = true,
        requireHealthCheck = true,
        forbiddenRuntimePackages = [
            "gcc",
            "g++",
            "make",
            "git"
        ]
    } = {}) {
        this.maximumSizeMB = maximumSizeMB;
        this.requireNonRoot = requireNonRoot;
        this.requireMultiStage = requireMultiStage;
        this.requireHealthCheck = requireHealthCheck;

        this.forbiddenRuntimePackages =
            new Set(forbiddenRuntimePackages);
    }

    evaluate(image) {
        const errors = [];
        const warnings = [];

        if (!/^[a-z0-9][a-z0-9._-]*$/.test(image.name)) {
            errors.push("Invalid image name.");
        }

        if (!image.version.trim()) {
            errors.push("Image version is empty.");
        }

        if (this.requireNonRoot &&
            ["root", "0", ""].includes(image.runtimeUser)) {
            errors.push("Non-root runtime user is mandatory.");
        }

        if (this.requireMultiStage &&
            image.stages.length < 2) {
            errors.push("Multi-stage build is mandatory.");
        }

        if (!Number.isInteger(image.port) ||
            image.port < 1 ||
            image.port > 65535) {
            errors.push("Invalid container port.");
        }

        if (!Number.isFinite(image.sizeMB) ||
            image.sizeMB <= 0) {
            errors.push("Invalid image size.");
        } else if (image.sizeMB > this.maximumSizeMB) {
            errors.push("Image exceeds the size limit.");
        }

        if (this.requireHealthCheck &&
            !image.healthPath.startsWith("/")) {
            errors.push("Health endpoint must be an absolute path.");
        }

        const stageNames = new Set();

        for (const stage of image.stages) {
            if (stageNames.has(stage.name)) {
                errors.push(`Duplicate stage: ${stage.name}`);
            }

            stageNames.add(stage.name);

            if (stage.kind === StageKind.RUNTIME) {
                for (const packageName of stage.packages) {
                    if (this.forbiddenRuntimePackages.has(
                        packageName
                    )) {
                        errors.push(
                            `Forbidden runtime package: ${packageName}`
                        );
                    }
                }
            }
        }

        if (!image.stages.some(
            stage => stage.kind === StageKind.BUILD
        )) {
            errors.push("Build stage is missing.");
        }

        if (!image.stages.some(
            stage => stage.kind === StageKind.RUNTIME
        )) {
            errors.push("Runtime stage is missing.");
        }

        if (!image.stages.some(
            stage => stage.kind === StageKind.RUNTIME
        )) {
            warnings.push("Runtime artifacts cannot be evaluated.");
        }

        return {
            accepted: errors.length === 0,
            errors,
            warnings
        };
    }
}


class ImageOptimizer {
    static calculate({
        baseSizeMB,
        dependencies,
        removablePackages
    }) {
        if (!Number.isFinite(baseSizeMB) || baseSizeMB <= 0) {
            throw new ContainerError("Invalid base image size.");
        }

        let size = baseSizeMB;

        for (const dependency of dependencies) {
            if (!Number.isFinite(dependency.sizeMB) ||
                dependency.sizeMB < 0) {
                throw new ContainerError(
                    "Invalid dependency size."
                );
            }

            size += dependency.sizeMB;
        }

        const removable = new Set(removablePackages);

        for (const dependency of dependencies) {
            if (removable.has(dependency.name)) {
                size -= dependency.sizeMB;
            }
        }

        return Math.max(0.1, Number(size.toFixed(2)));
    }
}


class HealthMonitor extends EventEmitter {
    constructor({
        failureThreshold = 3,
        timeoutMs = 1000
    } = {}) {
        super();

        if (failureThreshold < 1 || timeoutMs <= 0) {
            throw new ContainerError(
                "Invalid health-monitor configuration."
            );
        }

        this.failureThreshold = failureThreshold;
        this.timeoutMs = timeoutMs;
        this.failures = 0;
        this.status = "STARTING";
    }

    record(response) {
        const valid =
            response.available === true &&
            Number.isFinite(response.latencyMs) &&
            response.latencyMs >= 0 &&
            response.latencyMs <= this.timeoutMs;

        if (valid) {
            this.failures = 0;
            this.status = "HEALTHY";
        } else {
            this.failures += 1;

            this.status =
                this.failures >= this.failureThreshold
                    ? "UNHEALTHY"
                    : "STARTING";
        }

        const result = {
            status: this.status,
            failures: this.failures,
            timestamp: new Date().toISOString()
        };

        this.emit("health", result);

        return result;
    }
}


class DeploymentManager extends EventEmitter {
    constructor(policy) {
        super();

        this.policy = policy;
        this.deployments = new Map();
    }

    transition(deployment, nextState) {
        const allowed = {
            CREATED: ["BUILDING", "FAILED"],
            BUILDING: ["BUILT", "FAILED"],
            BUILT: ["DEPLOYING", "FAILED"],
            DEPLOYING: ["RUNNING", "FAILED"],
            RUNNING: ["STOPPED", "FAILED"],
            FAILED: ["STOPPED"],
            STOPPED: []
        };

        if (!allowed[deployment.state].includes(nextState)) {
            throw new ContainerError(
                `Invalid transition: ${deployment.state} -> ${nextState}`
            );
        }

        deployment.state = nextState;

        this.emit("stateChanged", {
            id: deployment.id,
            state: nextState
        });
    }

    async deploy(image, healthProbe) {
        const id = crypto.randomUUID();

        const deployment = {
            id,
            image,
            state: DeploymentState.CREATED,
            createdAt: new Date().toISOString()
        };

        this.deployments.set(id, deployment);

        try {
            const evaluation = this.policy.evaluate(image);

            if (!evaluation.accepted) {
                throw new ContainerError(
                    evaluation.errors.join("; "),
                    "POLICY_REJECTED"
                );
            }

            this.transition(deployment, DeploymentState.BUILDING);

            // Digest identifies the exact configuration being deployed.
            image.digest = crypto
                .createHash("sha256")
                .update(JSON.stringify({
                    name: image.name,
                    version: image.version,
                    sizeMB: image.sizeMB,
                    runtimeUser: image.runtimeUser
                }))
                .digest("hex");

            await Promise.resolve();

            this.transition(deployment, DeploymentState.BUILT);
            this.transition(deployment, DeploymentState.DEPLOYING);

            const monitor = new HealthMonitor();

            monitor.on("health", result => {
                this.emit("healthEvent", {
                    deploymentId: id,
                    ...result
                });
            });

            const healthResult = monitor.record(
                await healthProbe()
            );

            if (healthResult.status !== "HEALTHY") {
                throw new ContainerError(
                    "Container failed its initial health check.",
                    "HEALTH_FAILURE"
                );
            }

            this.transition(deployment, DeploymentState.RUNNING);

            return {
                id,
                state: deployment.state,
                digest: image.digest,
                health: healthResult.status
            };

        } catch (error) {
            if (deployment.state !== DeploymentState.FAILED &&
                deployment.state !== DeploymentState.STOPPED) {
                this.transition(
                    deployment,
                    DeploymentState.FAILED
                );
            }

            this.emit("deploymentFailed", {
                id,
                message: error.message
            });

            throw error;
        }
    }

    stop(id) {
        const deployment = this.deployments.get(id);

        if (!deployment) {
            throw new ContainerError("Deployment not found.");
        }

        this.transition(deployment, DeploymentState.STOPPED);
    }
}


async function main() {
    const stages = [
        new ContainerStage({
            name: "builder",
            baseImage: "node:22-alpine",
            kind: StageKind.BUILD,
            packages: ["npm", "typescript", "gcc"],
            artifacts: ["dist"]
        }),
        new ContainerStage({
            name: "runtime",
            baseImage: "node:22-alpine",
            kind: StageKind.RUNTIME,
            packages: ["node-runtime"],
            artifacts: ["dist"]
        })
    ];

    const image = new ContainerImage({
        name: "orders-api",
        version: "2.1.0",
        stages,
        runtimeUser: "node",
        port: 8080,
        sizeMB: 115,
        healthPath: "/health"
    });

    const policy = new ImagePolicy({
        maximumSizeMB: 200
    });

    const manager = new DeploymentManager(policy);

    manager.on("stateChanged", event => {
        console.log("STATE:", event);
    });

    manager.on("deploymentFailed", event => {
        console.error("DEPLOYMENT FAILURE:", event);
    });

    manager.on("healthEvent", event => {
        console.log("HEALTH:", event);
    });

    const optimizedSize = ImageOptimizer.calculate({
        baseSizeMB: 100,
        dependencies: [
            { name: "runtime", sizeMB: 20 },
            { name: "compiler", sizeMB: 35 },
            { name: "git", sizeMB: 10 }
        ],
        removablePackages: ["compiler", "git"]
    });

    console.log("Optimized size:", optimizedSize, "MB");

    const deployment = await manager.deploy(
        image,
        async () => ({
            available: true,
            latencyMs: 85
        })
    );

    console.log("DEPLOYMENT:", deployment);
}


main().catch(error => {
    console.error("Application error:", error.message);
    process.exitCode = 1;
});
