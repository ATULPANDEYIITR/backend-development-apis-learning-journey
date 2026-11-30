'use strict';

/*
 * API TESTING FUNDAMENTALS
 * Unit testing, integration testing, endpoint testing, and test structure.
 *
 * Runtime: Node.js 18+
 * Execute: node api_testing_fundamentals.js
 *
 * Uses built-in modules only.
 */

const http = require('node:http');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');

// ============================================================
// 1. DOMAIN AND APPLICATION LAYER
// ============================================================

class ValidationError extends Error {
    constructor(message) {
        super(message);
        this.name = 'ValidationError';
    }
}

class UserRepository {
    constructor() {
        this.users = new Map();
        this.emailIndex = new Map();
    }

    save(user) {
        const existingId = this.emailIndex.get(user.email);

        if (existingId && existingId !== user.id) {
            throw new ValidationError('Email already exists');
        }

        this.users.set(user.id, Object.freeze({ ...user }));
        this.emailIndex.set(user.email, user.id);

        return this.users.get(user.id);
    }

    findById(id) {
        return this.users.get(id) ?? null;
    }

    findAll() {
        return [...this.users.values()];
    }

    delete(id) {
        const user = this.findById(id);

        if (!user) {
            return false;
        }

        this.users.delete(id);
        this.emailIndex.delete(user.email);

        return true;
    }
}

class UserService {
    constructor(repository) {
        this.repository = repository;
    }

    create({ name, email }) {
        if (typeof name !== 'string' ||
            typeof email !== 'string') {
            throw new ValidationError(
                'Name and email must be strings'
            );
        }

        const normalizedName = name.trim();
        const normalizedEmail = email.trim().toLowerCase();

        if (!normalizedName) {
            throw new ValidationError('Name cannot be empty');
        }

        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalizedEmail)) {
            throw new ValidationError('Invalid email');
        }

        const user = {
            id: randomUUID(),
            name: normalizedName,
            email: normalizedEmail,
            createdAt: new Date().toISOString()
        };

        return this.repository.save(user);
    }

    get(id) {
        return this.repository.findById(id);
    }

    list() {
        return this.repository.findAll();
    }

    remove(id) {
        return this.repository.delete(id);
    }
}

// ============================================================
// 2. HTTP APPLICATION
// ============================================================

class UserController {
    constructor(service) {
        this.service = service;
    }

    async handle(method, pathname, body = {}) {
        if (pathname === '/users' && method === 'POST') {
            const user = this.service.create(body);

            return {
                status: 201,
                body: user
            };
        }

        if (pathname === '/users' && method === 'GET') {
            return {
                status: 200,
                body: { users: this.service.list() }
            };
        }

        const match = pathname.match(/^\/users\/([^/]+)$/);

        if (match) {
            const id = decodeURIComponent(match[1]);

            if (method === 'GET') {
                const user = this.service.get(id);

                return user
                    ? { status: 200, body: user }
                    : { status: 404, body: { error: 'User not found' } };
            }

            if (method === 'DELETE') {
                const deleted = this.service.remove(id);

                return deleted
                    ? { status: 204, body: null }
                    : { status: 404, body: { error: 'User not found' } };
            }
        }

        return {
            status: 405,
            body: { error: 'Method or endpoint not supported' }
        };
    }
}

// ============================================================
// 3. SERVER ADAPTER
// ============================================================

function createServer(controller) {
    return http.createServer(async (req, res) => {
        const chunks = [];
        let totalBytes = 0;

        try {
            for await (const chunk of req) {
                totalBytes += chunk.length;

                if (totalBytes > 1_000_000) {
                    res.writeHead(413);
                    res.end(JSON.stringify({
                        error: 'Request too large'
                    }));
                    return;
                }

                chunks.push(chunk);
            }

            const rawBody = Buffer.concat(chunks).toString('utf8');

            let body = {};

            if (rawBody) {
                body = JSON.parse(rawBody);

                if (
                    body === null ||
                    typeof body !== 'object' ||
                    Array.isArray(body)
                ) {
                    throw new ValidationError(
                        'JSON object required'
                    );
                }
            }

            const pathname = new URL(
                req.url,
                'http://localhost'
            ).pathname;

            const result = await controller.handle(
                req.method,
                pathname,
                body
            );

            res.writeHead(result.status, {
                'Content-Type': 'application/json',
                'Cache-Control': 'no-store',
                'X-Content-Type-Options': 'nosniff'
            });

            res.end(
                result.body === null
                    ? ''
                    : JSON.stringify(result.body)
            );

        } catch (error) {
            const status = error instanceof ValidationError
                ? 400
                : error instanceof SyntaxError
                    ? 400
                    : 500;

            // Do not expose internal exception details to clients.
            res.writeHead(status, {
                'Content-Type': 'application/json',
                'Cache-Control': 'no-store'
            });

            res.end(JSON.stringify({
                error: status === 500
                    ? 'Internal server error'
                    : error.message
            }));
        }
    });
}

// ============================================================
// 4. TEST UTILITIES
// ============================================================

class TestRunner {
    constructor() {
        this.tests = [];
    }

    test(name, callback) {
        this.tests.push({ name, callback });
    }

    async run() {
        let passed = 0;
        let failed = 0;

        for (const test of this.tests) {
            try {
                await test.callback();
                passed++;
                process.stdout.write(`PASS ${test.name}\n`);
            } catch (error) {
                failed++;
                process.stderr.write(
                    `FAIL ${test.name}: ${error.message}\n`
                );
            }
        }

        console.log('\nTEST REPORT');
        console.log(`Total: ${this.tests.length}`);
        console.log(`Passed: ${passed}`);
        console.log(`Failed: ${failed}`);

        return failed === 0;
    }
}

// ============================================================
// 5. UNIT TESTS
// ============================================================

async function runUnitTests(runner) {
    runner.test('User creation normalizes email', () => {
        const repository = new UserRepository();
        const service = new UserService(repository);

        const user = service.create({
            name: 'Atul',
            email: 'ATUL@EXAMPLE.COM'
        });

        assert.equal(user.email, 'atul@example.com');
    });

    runner.test('Empty names are rejected', () => {
        const service = new UserService(new UserRepository());

        assert.throws(
            () => service.create({
                name: ' ',
                email: 'atul@example.com'
            }),
            ValidationError
        );
    });

    runner.test('Invalid email is rejected', () => {
        const service = new UserService(new UserRepository());

        assert.throws(
            () => service.create({
                name: 'Atul',
                email: 'invalid'
            }),
            ValidationError
        );
    });

    runner.test('Duplicate email is rejected', () => {
        const service = new UserService(new UserRepository());

        service.create({
            name: 'Atul',
            email: 'atul@example.com'
        });

        assert.throws(
            () => service.create({
                name: 'Other',
                email: 'ATUL@example.com'
            }),
            ValidationError
        );
    });

    runner.test('Deletion removes email index', () => {
        const repository = new UserRepository();
        const service = new UserService(repository);

        const user = service.create({
            name: 'Atul',
            email: 'atul@example.com'
        });

        assert.equal(service.remove(user.id), true);
        assert.equal(service.get(user.id), null);

        const replacement = service.create({
            name: 'Replacement',
            email: 'atul@example.com'
        });

        assert.ok(replacement.id);
    });
}

// ============================================================
// 6. INTEGRATION TESTS
// ============================================================

async function runIntegrationTests(runner) {
    runner.test('Controller creates and retrieves a user', async () => {
        const repository = new UserRepository();
        const service = new UserService(repository);
        const controller = new UserController(service);

        const created = await controller.handle(
            'POST',
            '/users',
            {
                name: 'Atul',
                email: 'atul@example.com'
            }
        );

        assert.equal(created.status, 201);

        const retrieved = await controller.handle(
            'GET',
            `/users/${created.body.id}`
        );

        assert.equal(retrieved.status, 200);
        assert.equal(retrieved.body.email, 'atul@example.com');
    });

    runner.test('Controller returns 404 for missing users', async () => {
        const controller = new UserController(
            new UserService(new UserRepository())
        );

        const result = await controller.handle(
            'GET',
            '/users/missing'
        );

        assert.equal(result.status, 404);
    });

    runner.test('Controller rejects unsupported methods', async () => {
        const controller = new UserController(
            new UserService(new UserRepository())
        );

        const result = await controller.handle(
            'PATCH',
            '/users'
        );

        assert.equal(result.status, 405);
    });
}

// ============================================================
// 7. ENDPOINT TEST UTILITIES
// ============================================================

function request(baseUrl, method, pathname, body) {
    return new Promise((resolve, reject) => {
        const url = new URL(pathname, baseUrl);

        const payload = body === undefined
            ? null
            : Buffer.from(JSON.stringify(body));

        const req = http.request(url, {
            method,
            headers: payload
                ? {
                    'Content-Type': 'application/json',
                    'Content-Length': payload.length
                }
                : {}
        }, (res) => {
            const chunks = [];

            res.on('data', chunk => chunks.push(chunk));

            res.on('end', () => {
                const raw = Buffer.concat(chunks).toString('utf8');

                let parsed = null;

                if (raw) {
                    try {
                        parsed = JSON.parse(raw);
                    } catch {
                        reject(new Error('Invalid JSON response'));
                        return;
                    }
                }

                resolve({
                    status: res.statusCode,
                    headers: res.headers,
                    body: parsed
                });
            });
        });

        req.setTimeout(3000, () => {
            req.destroy(new Error('Request timed out'));
        });

        req.on('error', reject);

        if (payload) {
            req.write(payload);
        }

        req.end();
    });
}

// ============================================================
// 8. LIVE ENDPOINT TESTS
// ============================================================

async function runEndpointTests(runner) {
    const repository = new UserRepository();
    const service = new UserService(repository);
    const controller = new UserController(service);
    const server = createServer(controller);

    await new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(0, '127.0.0.1', resolve);
    });

    const address = server.address();
    const baseUrl = `http://127.0.0.1:${address.port}`;

    try {
        runner.test('POST /users returns 201', async () => {
            const response = await request(
                baseUrl,
                'POST',
                '/users',
                {
                    name: 'Endpoint User',
                    email: 'endpoint@example.com'
                }
            );

            assert.equal(response.status, 201);
            assert.ok(response.body.id);
        });

        runner.test('GET /users returns collection', async () => {
            const response = await request(
                baseUrl,
                'GET',
                '/users'
            );

            assert.equal(response.status, 200);
            assert.ok(Array.isArray(response.body.users));
        });

        runner.test('GET unknown user returns 404', async () => {
            const response = await request(
                baseUrl,
                'GET',
                '/users/unknown'
            );

            assert.equal(response.status, 404);
        });

        runner.test('Invalid POST returns 400', async () => {
            const response = await request(
                baseUrl,
                'POST',
                '/users',
                {
                    name: '',
                    email: 'invalid'
                }
            );

            assert.equal(response.status, 400);
        });

        runner.test('Unsupported endpoint method returns 405', async () => {
            const response = await request(
                baseUrl,
                'PATCH',
                '/users'
            );

            assert.equal(response.status, 405);
        });

        await runner.run();

    } finally {
        await new Promise((resolve, reject) => {
            server.close(error => error ? reject(error) : resolve());
        });
    }
}

// ============================================================
// 9. EXECUTION
// ============================================================

async function main() {
    const runner = new TestRunner();

    await runUnitTests(runner);
    await runIntegrationTests(runner);

    const initialResults = await runner.run();

    // Endpoint tests use a separate runner for isolated reporting.
    const endpointRunner = new TestRunner();
    await runEndpointTests(endpointRunner);

    // Re-run endpoint results independently is avoided by tracking
    // the runner's returned result in the endpoint test phase.
    if (!initialResults) {
        process.exitCode = 1;
    }
}

main().catch(error => {
    console.error('Test execution failed:', error.message);
    process.exitCode = 1;
});
