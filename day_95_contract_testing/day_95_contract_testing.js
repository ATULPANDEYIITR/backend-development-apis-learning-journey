"use strict";

/*
 * Contract Testing Platform
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library only.
 *
 * Focus:
 * - Consumer-driven contracts
 * - Asynchronous provider verification
 * - Contract publication events
 * - Schema compatibility
 * - Pull Request policy integration
 */

const { EventEmitter } = require("node:events");
const assert = require("node:assert/strict");

// ============================================================
// 1. Domain definitions
// ============================================================

const ContractState = Object.freeze({
    DRAFT: "DRAFT",
    PUBLISHED: "PUBLISHED",
    VERIFIED: "VERIFIED",
    FAILED: "FAILED"
});

const ReviewState = Object.freeze({
    APPROVED: "APPROVED",
    CHANGES_REQUESTED: "CHANGES_REQUESTED",
    COMMENTED: "COMMENTED"
});

class ContractValidationError extends Error {}
class ProviderExecutionError extends Error {}

// ============================================================
// 2. Schema validation
// ============================================================

const SUPPORTED_TYPES = new Set([
    "string",
    "integer",
    "number",
    "boolean",
    "object",
    "array"
]);

function validateSchema(schema) {
    if (!Array.isArray(schema)) {
        throw new ContractValidationError(
            "Schema must be an array."
        );
    }

    const names = new Set();

    for (const field of schema) {
        if (
            !field ||
            typeof field.name !== "string" ||
            !/^[A-Za-z_][A-Za-z0-9_]*$/.test(field.name)
        ) {
            throw new ContractValidationError(
                "Invalid field definition."
            );
        }

        if (names.has(field.name)) {
            throw new ContractValidationError(
                `Duplicate field: ${field.name}`
            );
        }

        if (!SUPPORTED_TYPES.has(field.type)) {
            throw new ContractValidationError(
                `Unsupported type: ${field.type}`
            );
        }

        if (
            field.enum &&
            (!Array.isArray(field.enum) || field.type !== "string")
        ) {
            throw new ContractValidationError(
                "Invalid enum declaration."
            );
        }

        names.add(field.name);
    }

    return true;
}

function matchesType(value, type) {
    switch (type) {
        case "string":
            return typeof value === "string";

        case "integer":
            return Number.isSafeInteger(value);

        case "number":
            return typeof value === "number" && Number.isFinite(value);

        case "boolean":
            return typeof value === "boolean";

        case "object":
            return (
                value !== null &&
                typeof value === "object" &&
                !Array.isArray(value)
            );

        case "array":
            return Array.isArray(value);

        default:
            return false;
    }
}

function validatePayload(payload, schema, label) {
    const errors = [];

    if (
        payload === null ||
        typeof payload !== "object" ||
        Array.isArray(payload)
    ) {
        return [`${label} must be an object.`];
    }

    for (const field of schema) {
        const exists = Object.hasOwn(payload, field.name);

        if (!exists) {
            if (field.required !== false) {
                errors.push(
                    `${label}: missing required field '${field.name}'.`
                );
            }
            continue;
        }

        const value = payload[field.name];

        if (value === null) {
            if (field.nullable !== true) {
                errors.push(
                    `${label}: '${field.name}' cannot be null.`
                );
            }
            continue;
        }

        if (!matchesType(value, field.type)) {
            errors.push(
                `${label}: '${field.name}' has an invalid type.`
            );
            continue;
        }

        if (
            field.enum &&
            !field.enum.includes(value)
        ) {
            errors.push(
                `${label}: '${field.name}' is outside its allowed values.`
            );
        }
    }

    return errors;
}

// ============================================================
// 3. Immutable contract representation
// ============================================================

class APIContract {
    constructor({
        id,
        consumer,
        provider,
        endpoint,
        method,
        version,
        requestSchema = [],
        responseSchema = [],
        expectedStatus = 200
    }) {
        if (!id || !consumer || !provider) {
            throw new ContractValidationError(
                "Contract identity is incomplete."
            );
        }

        if (!endpoint.startsWith("/")) {
            throw new ContractValidationError(
                "Endpoint must start with '/'."
            );
        }

        if (!["GET", "POST", "PUT", "PATCH", "DELETE"].includes(method)) {
            throw new ContractValidationError(
                "Unsupported HTTP method."
            );
        }

        if (!/^\d+\.\d+\.\d+$/.test(version)) {
            throw new ContractValidationError(
                "Invalid semantic version."
            );
        }

        if (
            !Number.isInteger(expectedStatus) ||
            expectedStatus < 100 ||
            expectedStatus > 599
        ) {
            throw new ContractValidationError(
                "Invalid HTTP status."
            );
        }

        validateSchema(requestSchema);
        validateSchema(responseSchema);

        this.id = id;
        this.consumer = consumer;
        this.provider = provider;
        this.endpoint = endpoint;
        this.method = method;
        this.version = version;
        this.requestSchema = structuredClone(requestSchema);
        this.responseSchema = structuredClone(responseSchema);
        this.expectedStatus = expectedStatus;

        Object.freeze(this.requestSchema);
        Object.freeze(this.responseSchema);
        Object.freeze(this);
    }
}

// ============================================================
// 4. Event-driven contract registry
// ============================================================

class ContractRegistry extends EventEmitter {
    #contracts = new Map();
    #states = new Map();

    register(contract) {
        if (!(contract instanceof APIContract)) {
            throw new ContractValidationError(
                "Expected an APIContract."
            );
        }

        if (this.#contracts.has(contract.id)) {
            throw new ContractValidationError(
                "Contract already exists."
            );
        }

        this.#contracts.set(contract.id, contract);
        this.#states.set(contract.id, ContractState.DRAFT);

        this.emit("contract:registered", {
            contractId: contract.id
        });
    }

    publish(id) {
        const contract = this.#contracts.get(id);

        if (!contract) {
            throw new ContractValidationError(
                "Unknown contract."
            );
        }

        if (this.#states.get(id) !== ContractState.DRAFT) {
            throw new ContractValidationError(
                "Only draft contracts can be published."
            );
        }

        this.#states.set(id, ContractState.PUBLISHED);

        this.emit("contract:published", {
            contractId: id,
            provider: contract.provider
        });
    }

    updateState(id, state) {
        if (!this.#contracts.has(id)) {
            throw new ContractValidationError(
                "Unknown contract."
            );
        }

        this.#states.set(id, state);

        this.emit("contract:state-changed", {
            contractId: id,
            state
        });
    }

    get(id) {
        return this.#contracts.get(id);
    }

    getPublishedFor(provider) {
        return [...this.#contracts.values()].filter(
            contract =>
                contract.provider === provider &&
                this.#states.get(contract.id) !== ContractState.DRAFT
        );
    }
}

// ============================================================
// 5. Provider with asynchronous request handling
// ============================================================

class UserProvider {
    #users = new Map([
        [101, {
            id: 101,
            name: "Ananya Sharma",
            email: "ananya@example.com",
            status: "active"
        }]
    ]);

    async request(method, endpoint, body = {}) {
        // Simulate asynchronous network or service execution.
        await Promise.resolve();

        if (method === "GET" && /^\/users\/\d+$/.test(endpoint)) {
            const id = Number(endpoint.split("/").at(-1));
            const user = this.#users.get(id);

            if (!user) {
                return {
                    status: 404,
                    body: { error: "User not found" }
                };
            }

            return {
                status: 200,
                body: structuredClone(user)
            };
        }

        if (method === "POST" && endpoint === "/users") {
            if (
                typeof body.name !== "string" ||
                !body.name.trim() ||
                typeof body.email !== "string" ||
                !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(body.email)
            ) {
                return {
                    status: 400,
                    body: { error: "Invalid registration" }
                };
            }

            const id = Math.max(100, ...this.#users.keys()) + 1;

            const user = {
                id,
                name: body.name,
                email: body.email,
                status: "active"
            };

            this.#users.set(id, user);

            return {
                status: 201,
                body: structuredClone(user)
            };
        }

        return {
            status: 404,
            body: { error: "Endpoint not found" }
        };
    }
}

// ============================================================
// 6. Concurrent contract verification
// ============================================================

class ContractVerifier extends EventEmitter {
    async verify(contract, provider, requestBody = {}) {
        const requestErrors = validatePayload(
            requestBody,
            contract.requestSchema,
            "Request"
        );

        if (requestErrors.length > 0) {
            return this.#finish(contract, requestErrors);
        }

        let response;

        try {
            response = await provider.request(
                contract.method,
                contract.endpoint,
                requestBody
            );
        } catch (error) {
            throw new ProviderExecutionError(
                `Provider execution failed: ${error.message}`
            );
        }

        const errors = [];

        if (response.status !== contract.expectedStatus) {
            errors.push(
                `Expected ${contract.expectedStatus}; received ${response.status}.`
            );
        } else {
            errors.push(
                ...validatePayload(
                    response.body,
                    contract.responseSchema,
                    "Response"
                )
            );
        }

        return this.#finish(contract, errors);
    }

    #finish(contract, errors) {
        const result = Object.freeze({
            contractId: contract.id,
            passed: errors.length === 0,
            errors: Object.freeze([...errors]),
            timestamp: new Date().toISOString()
        });

        this.emit(
            result.passed ? "verification:passed" : "verification:failed",
            result
        );

        return result;
    }

    async verifyMany(contracts, provider) {
        // Promise.allSettled prevents one rejected provider call
        // from hiding the results of other consumer contracts.
        return Promise.allSettled(
            contracts.map(contract =>
                this.verify(contract, provider)
            )
        );
    }
}

// ============================================================
// 7. Compatibility testing
// ============================================================

function analyzeCompatibility(previous, current) {
    const errors = [];

    if (
        previous.endpoint !== current.endpoint ||
        previous.method !== current.method ||
        previous.expectedStatus !== current.expectedStatus
    ) {
        errors.push("Endpoint, method, or status changed.");
    }

    const oldFields = new Map(
        previous.responseSchema.map(field => [field.name, field])
    );

    const newFields = new Map(
        current.responseSchema.map(field => [field.name, field])
    );

    for (const [name, oldField] of oldFields) {
        const newField = newFields.get(name);

        if (!newField) {
            errors.push(`Response field removed: ${name}`);
            continue;
        }

        if (oldField.type !== newField.type) {
            errors.push(`Response type changed: ${name}`);
        }

        if (
            oldField.nullable !== true &&
            newField.nullable === true
        ) {
            errors.push(`Response became nullable: ${name}`);
        }

        if (
            oldField.required === false &&
            newField.required === true
        ) {
            errors.push(`Response field became required: ${name}`);
        }

        if (
            oldField.enum &&
            newField.enum &&
            !oldField.enum.every(value =>
                newField.enum.includes(value)
            )
        ) {
            errors.push(`Response enum narrowed: ${name}`);
        }
    }

    for (const [name, newField] of newFields) {
        if (
            !oldFields.has(name) &&
            newField.required !== false
        ) {
            errors.push(`New required response field: ${name}`);
        }
    }

    const oldRequest = new Map(
        previous.requestSchema.map(field => [field.name, field])
    );

    for (const field of current.requestSchema) {
        const old = oldRequest.get(field.name);

        if (
            !old &&
            field.required !== false
        ) {
            errors.push(`New required request field: ${field.name}`);
        } else if (old && old.type !== field.type) {
            errors.push(`Request type changed: ${field.name}`);
        }
    }

    return Object.freeze({
        compatible: errors.length === 0,
        classification: errors.length
            ? "BREAKING"
            : "COMPATIBLE",
        errors: Object.freeze(errors)
    });
}

// ============================================================
// 8. Review and repository policy
// ============================================================

class Review {
    constructor(reviewer, state) {
        if (!reviewer || !Object.values(ReviewState).includes(state)) {
            throw new ContractValidationError(
                "Invalid review."
            );
        }

        this.reviewer = reviewer;
        this.state = state;
        Object.freeze(this);
    }
}

class RepositoryPolicy {
    constructor({
        requiredApprovals = 1,
        requiredChecks = ["contract-tests"],
        requireResolvedConversations = true,
        blockDirectPush = true,
        blockForcePush = true
    } = {}) {
        if (!Number.isInteger(requiredApprovals) || requiredApprovals < 0) {
            throw new ContractValidationError(
                "Invalid approval requirement."
            );
        }

        this.requiredApprovals = requiredApprovals;
        this.requiredChecks = new Set(requiredChecks);
        this.requireResolvedConversations =
            requireResolvedConversations;
        this.blockDirectPush = blockDirectPush;
        this.blockForcePush = blockForcePush;
    }

    evaluate(pullRequest) {
        const failures = [];

        if (pullRequest.draft) {
            failures.push("Draft Pull Request.");
        }

        const approvals = new Set(
            pullRequest.reviews
                .filter(review =>
                    review.state === ReviewState.APPROVED
                )
                .map(review => review.reviewer)
        );

        for (const review of pullRequest.reviews) {
            if (review.state === ReviewState.CHANGES_REQUESTED) {
                failures.push("Changes requested by reviewer.");
                break;
            }
        }

        if (approvals.size < this.requiredApprovals) {
            failures.push("Insufficient distinct approvals.");
        }

        for (const check of this.requiredChecks) {
            if (pullRequest.checks.get(check) !== "PASSED") {
                failures.push(`Required check not passed: ${check}`);
            }
        }

        if (
            this.requireResolvedConversations &&
            pullRequest.unresolvedConversations > 0
        ) {
            failures.push("Unresolved review conversations.");
        }

        return Object.freeze({
            eligible: failures.length === 0,
            failures: Object.freeze(failures)
        });
    }
}

// ============================================================
// 9. Demonstration and executable tests
// ============================================================

async function main() {
    const registry = new ContractRegistry();
    const verifier = new ContractVerifier();
    const provider = new UserProvider();

    registry.on("contract:published", event => {
        console.log("Published:", event.contractId);
    });

    verifier.on("verification:failed", result => {
        console.log("Failed verification:", result.contractId);
    });

    const userContract = new APIContract({
        id: "USER-001",
        consumer: "OrderService",
        provider: "UserService",
        endpoint: "/users/101",
        method: "GET",
        version: "1.0.0",
        responseSchema: [
            { name: "id", type: "integer" },
            { name: "name", type: "string" },
            { name: "email", type: "string" },
            {
                name: "status",
                type: "string",
                enum: ["active", "inactive"]
            }
        ]
    });

    const registrationContract = new APIContract({
        id: "USER-002",
        consumer: "RegistrationService",
        provider: "UserService",
        endpoint: "/users",
        method: "POST",
        version: "1.0.0",
        requestSchema: [
            { name: "name", type: "string" },
            { name: "email", type: "string" }
        ],
        responseSchema: [
            { name: "id", type: "integer" },
            { name: "name", type: "string" },
            { name: "email", type: "string" },
            { name: "status", type: "string" }
        ],
        expectedStatus: 201
    });

    registry.register(userContract);
    registry.register(registrationContract);

    registry.publish("USER-001");
    registry.publish("USER-002");

    const contracts = registry.getPublishedFor("UserService");

    const results = await verifier.verifyMany(
        contracts,
        provider
    );

    console.log("\nCONTRACT VERIFICATION RESULTS");

    for (const result of results) {
        console.log(result.status, result.value || result.reason);
    }

    const previous = userContract;

    const updated = new APIContract({
        id: "USER-003",
        consumer: "OrderService",
        provider: "UserService",
        endpoint: "/users/101",
        method: "GET",
        version: "2.0.0",
        responseSchema: [
            { name: "id", type: "integer" },
            { name: "name", type: "string" }
        ]
    });

    console.log("\nCOMPATIBILITY ANALYSIS");
    console.log(analyzeCompatibility(previous, updated));

    const pullRequest = {
        number: 42,
        draft: false,
        reviews: [
            new Review("reviewer-1", ReviewState.APPROVED)
        ],
        checks: new Map([
            ["contract-tests", "PASSED"],
            ["security-tests", "PASSED"]
        ]),
        unresolvedConversations: 0
    };

    const policy = new RepositoryPolicy({
        requiredApprovals: 1,
        requiredChecks: ["contract-tests", "security-tests"]
    });

    console.log("\nMERGE POLICY");
    console.log(policy.evaluate(pullRequest));

    // Assertions exercise both valid and invalid behavior.
    assert.equal(
        validatePayload(
            { id: 101 },
            [{ name: "id", type: "integer" }],
            "Response"
        ).length,
        0
    );

    assert.equal(
        validatePayload(
            { id: "101" },
            [{ name: "id", type: "integer" }],
            "Response"
        ).length,
        1
    );

    assert.equal(
        analyzeCompatibility(previous, updated).compatible,
        false
    );

    assert.equal(
        policy.evaluate(pullRequest).eligible,
        true
    );

    pullRequest.checks.set("contract-tests", "FAILED");

    assert.equal(
        policy.evaluate(pullRequest).eligible,
        false
    );

    console.log("\nAll assertions passed.");
}

main().catch(error => {
    console.error("Execution failed:", error.message);
    process.exitCode = 1;
});
