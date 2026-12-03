"use strict";

/**
 * Mocking, stubs, patches, and external API simulation.
 * Runtime: Node.js 18+
 *
 * Demonstrates:
 * - Dependency injection
 * - Configurable response stubs
 * - Interaction mocks
 * - Temporary method patching
 * - Event-driven request tracking
 * - Asynchronous API simulation
 * - Retry policies and failure injection
 * - Automated assertions
 */

const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const { performance } = require("node:perf_hooks");
const crypto = require("node:crypto");

// -------------------------------------------------------
// Domain errors
// -------------------------------------------------------

class ValidationError extends Error {}
class ApiError extends Error {}
class TimeoutError extends ApiError {}

// -------------------------------------------------------
// Response model
// -------------------------------------------------------

const Status = Object.freeze({
    SUCCESS: "success",
    FAILURE: "failure",
    TIMEOUT: "timeout",
    RATE_LIMITED: "rate_limited"
});

function createResponse(status, statusCode, data = {}) {
    return Object.freeze({
        status,
        statusCode,
        data: Object.freeze({ ...data })
    });
}

// -------------------------------------------------------
// External API simulator
// -------------------------------------------------------

class ApiSimulator extends EventEmitter {

    constructor(scenarios = []) {
        super();

        this.scenarios = [...scenarios];
        this.position = 0;
        this.calls = [];
    }

    async request(endpoint, payload) {

        if (!endpoint.startsWith("/")) {
            throw new ValidationError("Endpoint must start with /");
        }

        if (!payload || typeof payload !== "object") {
            throw new ValidationError("Invalid request payload");
        }

        const started = performance.now();

        const record = Object.freeze({
            id: crypto.randomUUID(),
            endpoint,
            payload: structuredClone(payload),
            timestamp: new Date().toISOString()
        });

        this.calls.push(record);
        this.emit("request", record);

        const scenario = this.scenarios[
            Math.min(this.position++, this.scenarios.length - 1)
        ];

        if (!scenario) {
            throw new ApiError("No simulation scenario configured");
        }

        if (scenario.status === Status.TIMEOUT) {
            this.emit("timeout", record);
            throw new TimeoutError("Simulated API timeout");
        }

        if (scenario.status === Status.FAILURE) {
            this.emit("failure", record);
            return createResponse(
                Status.FAILURE,
                scenario.statusCode || 503,
                scenario.data
            );
        }

        this.emit("response", record);

        return {
            ...createResponse(
                scenario.status,
                scenario.statusCode,
                scenario.data
            ),
            elapsedMs: performance.now() - started
        };
    }
}

// -------------------------------------------------------
// Stub: fixed response without interaction verification
// -------------------------------------------------------

class ApiStub {

    constructor(response) {
        this.response = response;
    }

    async request() {
        return this.response;
    }
}

// -------------------------------------------------------
// Mock: response control plus interaction verification
// -------------------------------------------------------

class ApiMock {

    constructor(response) {
        this.response = response;
        this.calls = [];
    }

    async request(endpoint, payload) {

        this.calls.push({
            endpoint,
            payload: structuredClone(payload)
        });

        return this.response;
    }

    verifyCallCount(expected) {
        assert.equal(this.calls.length, expected);
    }

    verifyEndpoint(endpoint) {
        assert.ok(
            this.calls.some(call => call.endpoint === endpoint),
            `Expected endpoint ${endpoint} was not called`
        );
    }
}

// -------------------------------------------------------
// Payment service
// -------------------------------------------------------

class PaymentService {

    constructor(gateway, maximumAmount = 100000) {
        if (!gateway || typeof gateway.request !== "function") {
            throw new ValidationError("Invalid gateway");
        }

        if (!Number.isFinite(maximumAmount) || maximumAmount <= 0) {
            throw new ValidationError("Invalid payment limit");
        }

        this.gateway = gateway;
        this.maximumAmount = maximumAmount;
    }

    async pay(customerId, amount) {

        if (typeof customerId !== "string" || !customerId.trim()) {
            throw new ValidationError("Customer ID is required");
        }

        if (
            !Number.isFinite(amount) ||
            amount <= 0 ||
            amount > this.maximumAmount
        ) {
            throw new ValidationError("Invalid payment amount");
        }

        const response = await this.gateway.request(
            "/v1/payments",
            {
                customerId,
                amount,
                currency: "INR"
            }
        );

        if (response.status === Status.TIMEOUT) {
            throw new TimeoutError("Provider timed out");
        }

        if (response.status !== Status.SUCCESS) {
            throw new ApiError(
                `Payment rejected: HTTP ${response.statusCode}`
            );
        }

        return Object.freeze({
            customerId,
            amount,
            transactionId: response.data.transactionId,
            status: "completed"
        });
    }
}

// -------------------------------------------------------
// Retry policy
// -------------------------------------------------------

async function withRetry(operation, maximumAttempts = 3) {

    if (!Number.isInteger(maximumAttempts) || maximumAttempts < 1) {
        throw new ValidationError("Invalid retry count");
    }

    let lastError;

    for (let attempt = 1; attempt <= maximumAttempts; attempt++) {

        try {
            return await operation();

        } catch (error) {

            if (!(error instanceof TimeoutError)) {
                throw error;
            }

            lastError = error;
        }
    }

    throw new TimeoutError(
        `Failed after ${maximumAttempts} attempts: ${lastError.message}`
    );
}

// -------------------------------------------------------
// Temporary patching
// -------------------------------------------------------

async function withPatch(target, method, replacement, operation) {

    if (typeof target[method] !== "function") {
        throw new ValidationError("Method does not exist");
    }

    const original = target[method];
    const hadOwnProperty = Object.hasOwn(target, method);

    target[method] = replacement;

    try {
        return await operation();
    } finally {
        // Restore the original method even when the test fails.
        if (hadOwnProperty) {
            target[method] = original;
        } else {
            delete target[method];
        }
    }
}

// -------------------------------------------------------
// Tests
// -------------------------------------------------------

async function runTests() {

    let passed = 0;

    async function test(name, operation) {
        try {
            await operation();
            passed++;
            console.log(`PASS: ${name}`);
        } catch (error) {
            console.error(`FAIL: ${name}: ${error.message}`);
            throw error;
        }
    }

    await test("Successful stub response", async () => {

        const stub = new ApiStub(
            createResponse(Status.SUCCESS, 200, {
                transactionId: "STUB-001"
            })
        );

        const service = new PaymentService(stub);
        const result = await service.pay("C101", 500);

        assert.equal(result.status, "completed");
        assert.equal(result.transactionId, "STUB-001");
    });

    await test("Mock interaction verification", async () => {

        const mock = new ApiMock(
            createResponse(Status.SUCCESS, 200, {
                transactionId: "MOCK-001"
            })
        );

        const service = new PaymentService(mock);

        await service.pay("C102", 750);

        mock.verifyCallCount(1);
        mock.verifyEndpoint("/v1/payments");

        assert.equal(mock.calls[0].payload.amount, 750);
    });

    await test("External API failure", async () => {

        const stub = new ApiStub(
            createResponse(Status.FAILURE, 503, {
                error: "Service unavailable"
            })
        );

        const service = new PaymentService(stub);

        await assert.rejects(
            () => service.pay("C103", 100),
            ApiError
        );
    });

    await test("Timeout and retry", async () => {

        const simulator = new ApiSimulator([
            { status: Status.TIMEOUT },
            {
                status: Status.SUCCESS,
                statusCode: 200,
                data: { transactionId: "RETRY-001" }
            }
        ]);

        const service = new PaymentService(simulator);

        const result = await withRetry(
            () => service.pay("C104", 900),
            2
        );

        assert.equal(result.transactionId, "RETRY-001");
        assert.equal(simulator.calls.length, 2);
    });

    await test("Input validation", async () => {

        const service = new PaymentService(
            new ApiStub(createResponse(Status.SUCCESS, 200))
        );

        await assert.rejects(
            () => service.pay("C105", -10),
            ValidationError
        );
    });

    await test("Temporary method patching", async () => {

        const gateway = new ApiSimulator([
            { status: Status.FAILURE, statusCode: 503 }
        ]);

        const original = gateway.request;

        const result = await withPatch(
            gateway,
            "request",
            async () => createResponse(Status.SUCCESS, 200, {
                transactionId: "PATCH-001"
            }),
            async () => gateway.request("/v1/payments", {})
        );

        assert.equal(result.data.transactionId, "PATCH-001");
        assert.equal(gateway.request, original);
    });

    console.log(`\n${passed} tests passed.`);
}

// -------------------------------------------------------
// Event-driven demonstration
// -------------------------------------------------------

async function main() {

    console.log("MOCKING AND EXTERNAL API SIMULATION");
    console.log("===================================");

    const simulator = new ApiSimulator([
        {
            status: Status.SUCCESS,
            statusCode: 200,
            data: { transactionId: "LIVE-SIM-001" }
        },
        {
            status: Status.RATE_LIMITED,
            statusCode: 429,
            data: { error: "Rate limit exceeded" }
        }
    ]);

    simulator.on("request", event => {
        console.log("Request:", event.endpoint, event.id);
    });

    simulator.on("response", () => {
        console.log("Successful simulated response");
    });

    simulator.on("failure", () => {
        console.log("Simulated provider failure");
    });

    const service = new PaymentService(simulator);

    try {
        console.log(
            await service.pay("CUSTOMER-001", 1500)
        );

        await service.pay("CUSTOMER-002", 2000);

    } catch (error) {
        console.error("Handled error:", error.message);
    }

    console.log("\nRecorded API requests:", simulator.calls.length);

    await runTests();
}

main().catch(error => {
    console.error("Execution failed:", error);
    process.exitCode = 1;
});
