/**
 * FastAPI Black-Box Integration Testing
 *
 * Runtime: Node.js 18+
 *
 * Start the FastAPI application separately:
 *   uvicorn fastapi_testing:app --host 127.0.0.1 --port 8000
 *
 * Execute:
 *   node fastapi_contract_test.js
 *
 * Optional:
 *   API_BASE_URL=http://127.0.0.1:8000 node fastapi_contract_test.js
 *
 * This implementation tests the HTTP contract independently
 * of FastAPI's internal Python dependency system.
 */

"use strict";

const assert = require("node:assert/strict");
const { performance } = require("node:perf_hooks");

// ============================================================
// 1. CONFIGURATION
// ============================================================

const CONFIG = Object.freeze({
    baseURL: (
        process.env.API_BASE_URL ||
        "http://127.0.0.1:8000"
    ).replace(/\/+$/, ""),

    timeoutMs: 5000,

    tokens: Object.freeze({
        user: "user-test-token",
        admin: "admin-test-token",
        invalid: "invalid-token"
    })
});

// ============================================================
// 2. HTTP CLIENT
// ============================================================

class APIError extends Error {
    constructor(message, statusCode, responseBody) {
        super(message);
        this.name = "APIError";
        this.statusCode = statusCode;
        this.responseBody = responseBody;
    }
}

class FastAPIClient {

    constructor(baseURL, timeoutMs = 5000) {
        if (!baseURL.startsWith("http://") &&
            !baseURL.startsWith("https://")) {
            throw new TypeError("Invalid API base URL");
        }

        this.baseURL = baseURL;
        this.timeoutMs = timeoutMs;
    }

    async request(method, path, options = {}) {
        const controller = new AbortController();

        const timeout = setTimeout(
            () => controller.abort(),
            this.timeoutMs
        );

        try {
            const headers = {
                Accept: "application/json",
                ...options.headers
            };

            const requestOptions = {
                method,
                headers,
                signal: controller.signal
            };

            if (options.body !== undefined) {
                headers["Content-Type"] = "application/json";
                requestOptions.body = JSON.stringify(options.body);
            }

            const response = await fetch(
                `${this.baseURL}${path}`,
                requestOptions
            );

            const contentType = response.headers.get(
                "content-type"
            ) || "";

            let body = null;

            if (contentType.includes("application/json")) {
                body = await response.json();
            } else {
                body = await response.text();
            }

            return {
                status: response.status,
                headers: response.headers,
                body
            };

        } catch (error) {
            if (error.name === "AbortError") {
                throw new Error(
                    `Request timed out after ${this.timeoutMs}ms`
                );
            }

            throw error;

        } finally {
            clearTimeout(timeout);
        }
    }

    get(path, token) {
        return this.request("GET", path, {
            headers: token
                ? { Authorization: `Bearer ${token}` }
                : {}
        });
    }

    post(path, data, token) {
        return this.request("POST", path, {
            body: data,
            headers: token
                ? { Authorization: `Bearer ${token}` }
                : {}
        });
    }
}

// ============================================================
// 3. ASSERTION HELPERS
// ============================================================

function assertStatus(response, expected) {
    assert.equal(
        response.status,
        expected,
        `Expected HTTP ${expected}, received ${response.status}`
    );
}

function assertJSON(response) {
    assert.ok(
        response.headers.get("content-type")?.includes(
            "application/json"
        ),
        "Expected JSON content type"
    );
}

function assertErrorDetail(response, expectedStatus) {
    assertStatus(response, expectedStatus);

    assertJSON(response);

    assert.equal(typeof response.body.detail, "string");
}

// ============================================================
// 4. TEST RUNNER
// ============================================================

class TestRunner {

    constructor(client) {
        this.client = client;
        this.tests = [];
        this.results = [];
    }

    add(name, testFunction) {
        this.tests.push({
            name,
            testFunction
        });
    }

    async run() {
        console.log("\nFASTAPI HTTP CONTRACT TESTS");
        console.log("=".repeat(60));

        for (const test of this.tests) {
            const start = performance.now();

            try {
                await test.testFunction(this.client);

                const duration = (
                    performance.now() - start
                ).toFixed(2);

                this.results.push({
                    name: test.name,
                    passed: true,
                    duration
                });

                console.log(
                    `PASS ${test.name} (${duration} ms)`
                );

            } catch (error) {
                const duration = (
                    performance.now() - start
                ).toFixed(2);

                this.results.push({
                    name: test.name,
                    passed: false,
                    duration,
                    error: error.message
                });

                console.error(
                    `FAIL ${test.name}: ${error.message}`
                );
            }
        }

        this.report();
    }

    report() {
        const passed = this.results.filter(
            result => result.passed
        ).length;

        const failed = this.results.length - passed;

        console.log("\nTEST REPORT");
        console.log("-".repeat(60));
        console.log(`Total:  ${this.results.length}`);
        console.log(`Passed: ${passed}`);
        console.log(`Failed: ${failed}`);

        if (failed > 0) {
            process.exitCode = 1;
        }
    }
}

// ============================================================
// 5. HEALTH ENDPOINT TESTS
// ============================================================

function registerHealthTests(runner) {

    runner.add(
        "Health endpoint returns HTTP 200",
        async client => {
            const response = await client.get("/health");

            assertStatus(response, 200);
            assertJSON(response);

            assert.deepEqual(
                response.body,
                { status: "healthy" }
            );
        }
    );

    runner.add(
        "Health response has valid status",
        async client => {
            const response = await client.get("/health");

            assertStatus(response, 200);
            assert.equal(response.body.status, "healthy");
        }
    );
}

// ============================================================
// 6. AUTHENTICATION TESTS
// ============================================================

function registerAuthenticationTests(runner) {

    runner.add(
        "Missing authentication returns 401",
        async client => {
            const response = await client.get("/items");

            assertErrorDetail(response, 401);
        }
    );

    runner.add(
        "Invalid bearer token returns 401",
        async client => {
            const response = await client.get(
                "/items",
                CONFIG.tokens.invalid
            );

            assertErrorDetail(response, 401);
        }
    );

    runner.add(
        "Regular user can retrieve items",
        async client => {
            const response = await client.get(
                "/items",
                CONFIG.tokens.user
            );

            assertStatus(response, 200);
            assertJSON(response);
            assert.ok(Array.isArray(response.body));
        }
    );

    runner.add(
        "Admin can retrieve items",
        async client => {
            const response = await client.get(
                "/items",
                CONFIG.tokens.admin
            );

            assertStatus(response, 200);
            assert.ok(Array.isArray(response.body));
        }
    );
}

// ============================================================
// 7. AUTHORIZATION TESTS
// ============================================================

function registerAuthorizationTests(runner) {

    runner.add(
        "Regular user cannot access admin dashboard",
        async client => {
            const response = await client.get(
                "/admin",
                CONFIG.tokens.user
            );

            assertErrorDetail(response, 403);
        }
    );

    runner.add(
        "Administrator can access admin dashboard",
        async client => {
            const response = await client.get(
                "/admin",
                CONFIG.tokens.admin
            );

            assertStatus(response, 200);

            assert.equal(
                response.body.username,
                "test_admin"
            );
        }
    );

    runner.add(
        "Regular user cannot create items",
        async client => {
            const response = await client.post(
                "/items",
                {
                    name: "Test Mouse",
                    price: 500
                },
                CONFIG.tokens.user
            );

            assertErrorDetail(response, 403);
        }
    );
}

// ============================================================
// 8. REQUEST VALIDATION TESTS
// ============================================================

function registerValidationTests(runner) {

    runner.add(
        "Administrator creates valid item",
        async client => {
            const response = await client.post(
                "/items",
                {
                    name: "Test Keyboard",
                    price: 2500
                },
                CONFIG.tokens.admin
            );

            assertStatus(response, 201);
            assertJSON(response);

            assert.equal(
                response.body.name,
                "Test Keyboard"
            );
        }
    );

    runner.add(
        "Negative price is rejected",
        async client => {
            const response = await client.post(
                "/items",
                {
                    name: "Invalid Item",
                    price: -100
                },
                CONFIG.tokens.admin
            );

            assertErrorDetail(response, 422);
        }
    );

    runner.add(
        "Missing required name is rejected",
        async client => {
            const response = await client.post(
                "/items",
                { price: 100 },
                CONFIG.tokens.admin
            );

            assertErrorDetail(response, 422);
        }
    );

    runner.add(
        "Invalid price type is rejected",
        async client => {
            const response = await client.post(
                "/items",
                {
                    name: "Keyboard",
                    price: "invalid"
                },
                CONFIG.tokens.admin
            );

            assertErrorDetail(response, 422);
        }
    );
}

// ============================================================
// 9. RESPONSE CONTRACT TESTS
// ============================================================

function registerContractTests(runner) {

    runner.add(
        "Item response contains required fields",
        async client => {
            const response = await client.get(
                "/items",
                CONFIG.tokens.user
            );

            assertStatus(response, 200);

            if (response.body.length > 0) {
                const item = response.body[0];

                assert.deepEqual(
                    Object.keys(item).sort(),
                    ["item_id", "name", "price"].sort()
                );
            }
        }
    );

    runner.add(
        "Item identifiers are integers",
        async client => {
            const response = await client.get(
                "/items",
                CONFIG.tokens.user
            );

            assertStatus(response, 200);

            for (const item of response.body) {
                assert.ok(Number.isInteger(item.item_id));
            }
        }
    );

    runner.add(
        "Item prices are positive numbers",
        async client => {
            const response = await client.get(
                "/items",
                CONFIG.tokens.user
            );

            assertStatus(response, 200);

            for (const item of response.body) {
                assert.ok(
                    typeof item.price === "number" &&
                    Number.isFinite(item.price) &&
                    item.price > 0
                );
            }
        }
    );
}

// ============================================================
// 10. EXECUTION
// ============================================================

async function main() {

    const client = new FastAPIClient(
        CONFIG.baseURL,
        CONFIG.timeoutMs
    );

    const runner = new TestRunner(client);

    registerHealthTests(runner);
    registerAuthenticationTests(runner);
    registerAuthorizationTests(runner);
    registerValidationTests(runner);
    registerContractTests(runner);

    try {
        await runner.run();

    } catch (error) {
        console.error("Test execution failed:", error.message);
        process.exitCode = 1;
    }
}

main();
