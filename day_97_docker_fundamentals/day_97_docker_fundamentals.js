"use strict";

/*
 * Docker Fundamentals: Event-driven container orchestration model.
 *
 * Demonstrates:
 * - Image creation and immutable image references
 * - Dockerfile instruction validation
 * - Container state transitions
 * - Named volume persistence
 * - Bridge network connectivity
 * - Asynchronous image building
 * - Event-driven lifecycle notifications
 * - Resource validation and failure handling
 *
 * Runtime: Node.js 18+
 */

const crypto = require("node:crypto");
const fs = require("node:fs/promises");
const EventEmitter = require("node:events");

class DockerError extends Error {}
class ValidationError extends DockerError {}
class ResourceNotFoundError extends DockerError {}
class InvalidStateError extends DockerError {}

const ContainerState = Object.freeze({
    CREATED: "created",
    RUNNING: "running",
    STOPPED: "stopped",
    REMOVED: "removed"
});

const SUPPORTED_INSTRUCTIONS = new Set([
    "FROM", "WORKDIR", "COPY", "RUN", "ENV",
    "EXPOSE", "CMD", "ENTRYPOINT", "USER"
]);

function validateName(name) {
    if (
        typeof name !== "string" ||
        !/^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,62}$/.test(name)
    ) {
        throw new ValidationError(`Invalid resource name: ${name}`);
    }
}

function stableHash(value) {
    return crypto
        .createHash("sha256")
        .update(value)
        .digest("hex");
}

class DockerfileModel {
    constructor(instructions) {
        if (!Array.isArray(instructions) || instructions.length === 0) {
            throw new ValidationError("Dockerfile must contain instructions");
        }

        this.instructions = Object.freeze([...instructions]);
        this.validate();
    }

    validate() {
        let hasFrom = false;

        for (const rawLine of this.instructions) {
            if (typeof rawLine !== "string") {
                throw new ValidationError("Dockerfile lines must be strings");
            }

            const line = rawLine.trim();

            if (!line || line.startsWith("#")) continue;

            const match = line.match(/^([A-Za-z]+)\s+(.+)$/);

            if (!match) {
                throw new ValidationError(`Invalid instruction: ${line}`);
            }

            const instruction = match[1].toUpperCase();

            if (!SUPPORTED_INSTRUCTIONS.has(instruction)) {
                throw new ValidationError(
                    `Unsupported instruction: ${instruction}`
                );
            }

            if (instruction === "FROM") hasFrom = true;
        }

        if (!hasFrom) {
            throw new ValidationError("Dockerfile requires FROM");
        }
    }

    getLayers() {
        return this.instructions
            .map(line => line.trim())
            .filter(line => line && !line.startsWith("#"));
    }
}

class DockerEngine extends EventEmitter {
    #images = new Map();
    #containers = new Map();
    #volumes = new Map();
    #networks = new Map();
    #containerNames = new Map();

    constructor() {
        super();
        this.eventHistory = [];
    }

    #emitEvent(type, resource, details = {}) {
        const event = Object.freeze({
            type,
            resource,
            timestamp: new Date().toISOString(),
            details
        });

        this.eventHistory.push(event);
        this.emit("docker:event", event);
    }

    async buildImage(name, tag, dockerfile) {
        validateName(name);
        validateName(tag);

        if (!(dockerfile instanceof DockerfileModel)) {
            throw new ValidationError("Invalid Dockerfile model");
        }

        // Simulate asynchronous layer processing.
        const layers = dockerfile.getLayers();
        const layerDigests = [];

        for (const layer of layers) {
            await Promise.resolve();

            layerDigests.push(
                stableHash(layer)
            );
        }

        const from = layers.find(
            line => line.toUpperCase().startsWith("FROM ")
        );

        const imageId = stableHash(
            `${name}:${tag}:${layerDigests.join(":")}`
        ).slice(0, 16);

        const image = Object.freeze({
            id: imageId,
            name,
            tag,
            reference: `${name}:${tag}`,
            baseImage: from.substring(5).trim(),
            layers: Object.freeze(layerDigests),
            createdAt: new Date().toISOString()
        });

        this.#images.set(imageId, image);

        this.#emitEvent("image:built", image.reference, {
            imageId,
            layerCount: layers.length
        });

        return image;
    }

    createVolume(name) {
        validateName(name);

        if (this.#volumes.has(name)) {
            throw new ValidationError(`Volume exists: ${name}`);
        }

        const volume = {
            name,
            data: new Map(),
            containers: new Set()
        };

        this.#volumes.set(name, volume);
        this.#emitEvent("volume:created", name);

        return volume;
    }

    createNetwork(name, driver = "bridge") {
        validateName(name);

        if (this.#networks.has(name)) {
            throw new ValidationError(`Network exists: ${name}`);
        }

        if (!["bridge", "host", "none"].includes(driver)) {
            throw new ValidationError(`Unsupported network driver: ${driver}`);
        }

        const network = {
            name,
            driver,
            containers: new Set()
        };

        this.#networks.set(name, network);
        this.#emitEvent("network:created", name);

        return network;
    }

    runContainer(options) {
        const {
            name,
            imageId,
            environment = {},
            volumes = [],
            networks = [],
            restartPolicy = "no"
        } = options;

        validateName(name);

        if (this.#containerNames.has(name)) {
            throw new ValidationError(`Container name exists: ${name}`);
        }

        if (!this.#images.has(imageId)) {
            throw new ResourceNotFoundError(`Image not found: ${imageId}`);
        }

        if (!["no", "always", "on-failure"].includes(restartPolicy)) {
            throw new ValidationError("Invalid restart policy");
        }

        if (new Set(volumes).size !== volumes.length) {
            throw new ValidationError("Duplicate volume attachment");
        }

        if (new Set(networks).size !== networks.length) {
            throw new ValidationError("Duplicate network attachment");
        }

        for (const key of Object.keys(environment)) {
            if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) {
                throw new ValidationError(`Invalid environment key: ${key}`);
            }

            if (typeof environment[key] !== "string") {
                throw new ValidationError("Environment values must be strings");
            }
        }

        for (const volume of volumes) {
            if (!this.#volumes.has(volume)) {
                throw new ResourceNotFoundError(`Volume not found: ${volume}`);
            }
        }

        for (const network of networks) {
            if (!this.#networks.has(network)) {
                throw new ResourceNotFoundError(`Network not found: ${network}`);
            }
        }

        // All resource references are validated before attachment.
        const id = crypto.randomUUID().replaceAll("-", "").slice(0, 12);

        const container = {
            id,
            name,
            imageId,
            state: ContainerState.RUNNING,
            environment: Object.freeze({ ...environment }),
            volumes: Object.freeze([...volumes]),
            networks: new Set(networks),
            restartPolicy,
            exitCode: null
        };

        this.#containers.set(id, container);
        this.#containerNames.set(name, id);

        for (const volume of volumes) {
            this.#volumes.get(volume).containers.add(id);
        }

        for (const network of networks) {
            this.#networks.get(network).containers.add(id);
        }

        this.#emitEvent("container:started", name, { id });

        return container;
    }

    #getContainer(id) {
        const container = this.#containers.get(id);

        if (!container) {
            throw new ResourceNotFoundError(`Container not found: ${id}`);
        }

        return container;
    }

    stopContainer(id) {
        const container = this.#getContainer(id);

        if (container.state !== ContainerState.RUNNING) {
            throw new InvalidStateError("Container is not running");
        }

        container.state = ContainerState.STOPPED;
        container.exitCode = 0;

        this.#emitEvent("container:stopped", container.name);
    }

    startContainer(id) {
        const container = this.#getContainer(id);

        if (container.state !== ContainerState.STOPPED) {
            throw new InvalidStateError("Container cannot be started");
        }

        container.state = ContainerState.RUNNING;
        container.exitCode = null;

        this.#emitEvent("container:started", container.name);
    }

    removeContainer(id) {
        const container = this.#getContainer(id);

        if (container.state === ContainerState.RUNNING) {
            throw new InvalidStateError("Stop before removing");
        }

        for (const volume of container.volumes) {
            this.#volumes.get(volume).containers.delete(id);
        }

        for (const network of container.networks) {
            this.#networks.get(network).containers.delete(id);
        }

        container.state = ContainerState.REMOVED;
        this.#containerNames.delete(container.name);

        this.#emitEvent("container:removed", container.name);
    }

    writeVolume(name, filename, content) {
        const volume = this.#volumes.get(name);

        if (!volume) {
            throw new ResourceNotFoundError(`Volume not found: ${name}`);
        }

        if (
            typeof filename !== "string" ||
            filename.length === 0 ||
            filename.startsWith("/") ||
            filename.split(/[\\/]/).includes("..")
        ) {
            throw new ValidationError("Unsafe volume filename");
        }

        volume.data.set(filename, String(content));
        this.#emitEvent("volume:written", name, { filename });
    }

    readVolume(name, filename) {
        const volume = this.#volumes.get(name);

        if (!volume || !volume.data.has(filename)) {
            throw new ResourceNotFoundError("Volume or file not found");
        }

        return volume.data.get(filename);
    }

    canCommunicate(firstId, secondId) {
        const first = this.#getContainer(firstId);
        const second = this.#getContainer(secondId);

        if (
            first.state !== ContainerState.RUNNING ||
            second.state !== ContainerState.RUNNING
        ) {
            return false;
        }

        for (const network of first.networks) {
            if (second.networks.has(network)) return true;
        }

        return false;
    }

    getStatistics() {
        const containers = [...this.#containers.values()];

        return {
            images: this.#images.size,
            containers: containers.length,
            running: containers.filter(
                c => c.state === ContainerState.RUNNING
            ).length,
            stopped: containers.filter(
                c => c.state === ContainerState.STOPPED
            ).length,
            volumes: this.#volumes.size,
            networks: this.#networks.size,
            events: this.eventHistory.length
        };
    }

    async exportInventory(filename) {
        const inventory = {
            images: [...this.#images.values()],
            containers: [...this.#containers.values()].map(c => ({
                ...c,
                networks: [...c.networks]
            })),
            volumes: [...this.#volumes.values()].map(v => ({
                name: v.name,
                files: Object.fromEntries(v.data),
                containers: [...v.containers]
            })),
            networks: [...this.#networks.values()].map(n => ({
                name: n.name,
                driver: n.driver,
                containers: [...n.containers]
            })),
            statistics: this.getStatistics(),
            events: this.eventHistory
        };

        await fs.writeFile(
            filename,
            JSON.stringify(inventory, null, 2),
            { encoding: "utf8", mode: 0o600 }
        );
    }
}

async function main() {
    const engine = new DockerEngine();

    engine.on("docker:event", event => {
        console.log(`[EVENT] ${event.type}: ${event.resource}`);
    });

    const dockerfile = new DockerfileModel([
        "FROM node:22-alpine",
        "WORKDIR /app",
        "COPY package.json .",
        "RUN npm install --omit=dev",
        "COPY . .",
        "ENV NODE_ENV=production",
        "EXPOSE 3000",
        'CMD ["node", "server.js"]'
    ]);

    const image = await engine.buildImage(
        "inventory-service",
        "1.0",
        dockerfile
    );

    engine.createVolume("inventory-data");
    engine.createNetwork("backend-network");

    const database = engine.runContainer({
        name: "inventory-db",
        imageId: image.id,
        volumes: ["inventory-data"],
        networks: ["backend-network"],
        environment: { DATABASE_NAME: "inventory" }
    });

    const application = engine.runContainer({
        name: "inventory-api",
        imageId: image.id,
        networks: ["backend-network"],
        environment: { NODE_ENV: "production" },
        restartPolicy: "on-failure"
    });

    engine.writeVolume(
        "inventory-data",
        "products.json",
        JSON.stringify({ products: 125, active: true })
    );

    if (!engine.canCommunicate(database.id, application.id)) {
        throw new DockerError("Expected network connectivity");
    }

    console.log("\nPersistent storage:");
    console.log(engine.readVolume("inventory-data", "products.json"));

    console.log("\nStopping application...");
    engine.stopContainer(application.id);

    console.log(
        "Connectivity after stop:",
        engine.canCommunicate(database.id, application.id)
    );

    engine.startContainer(application.id);

    console.log(
        "Connectivity after restart:",
        engine.canCommunicate(database.id, application.id)
    );

    await engine.exportInventory("docker_inventory.json");

    console.log("\nStatistics:");
    console.log(engine.getStatistics());

    engine.stopContainer(application.id);
    engine.removeContainer(application.id);

    console.log(
        "Volume survives container removal:",
        engine.readVolume("inventory-data", "products.json")
    );

    console.log("\nInventory exported successfully.");
}

main().catch(error => {
    console.error(`Docker simulation failed: ${error.message}`);
    process.exitCode = 1;
});
