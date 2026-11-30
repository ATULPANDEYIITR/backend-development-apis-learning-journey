"use strict";

/**
 * gRPC RPC lifecycle and streaming model.
 *
 * Implements:
 * - Protocol Buffer-compatible message encoding
 * - RPC service descriptors
 * - Client stubs and server handlers
 * - Unary RPC
 * - Server-streaming RPC
 * - Client-streaming RPC
 * - Bidirectional-streaming RPC
 * - Async iterators and backpressure-aware consumption
 * - Metadata, deadlines, cancellation and status codes
 * - Interceptors, authorization and error handling
 *
 * Runtime: Node.js 20+
 * This is an in-memory educational RPC model, not an HTTP/2 gRPC server.
 */

const { EventEmitter } = require("node:events");

// ============================================================
// 1. STATUS CODES
// ============================================================

const Status = Object.freeze({
    OK: 0,
    CANCELLED: 1,
    INVALID_ARGUMENT: 3,
    DEADLINE_EXCEEDED: 4,
    NOT_FOUND: 5,
    ALREADY_EXISTS: 6,
    PERMISSION_DENIED: 7,
    RESOURCE_EXHAUSTED: 8,
    UNIMPLEMENTED: 12,
    INTERNAL: 13,
    UNAVAILABLE: 14
});

class RpcError extends Error {
    constructor(code, message) {
        super(message);
        this.name = "RpcError";
        this.code = code;
    }
}

// ============================================================
// 2. PROTOCOL BUFFER VARINT ENCODING
// ============================================================

function encodeVarint(input) {
    let value = BigInt(input);

    if (value < 0n) {
        throw new RangeError("Unsigned varint cannot be negative");
    }

    const bytes = [];

    while (value > 127n) {
        bytes.push(Number((value & 127n) | 128n));
        value >>= 7n;
    }

    bytes.push(Number(value));
    return Buffer.from(bytes);
}

function decodeVarint(buffer, offset = 0) {
    let result = 0n;
    let shift = 0n;

    while (offset < buffer.length && shift < 64n) {
        const byte = buffer[offset++];

        result |= BigInt(byte & 127) << shift;

        if ((byte & 128) === 0) {
            return { value: result, offset };
        }

        shift += 7n;
    }

    throw new Error("Invalid or incomplete varint");
}

function encodeInteger(field, value) {
    if (!Number.isSafeInteger(field) || field <= 0) {
        throw new RangeError("Invalid protobuf field number");
    }

    if (!Number.isSafeInteger(value) || value < 0) {
        throw new RangeError("Invalid integer value");
    }

    return Buffer.concat([
        encodeVarint((BigInt(field) << 3n)),
        encodeVarint(value)
    ]);
}

function encodeString(field, value) {
    if (!Number.isSafeInteger(field) || field <= 0) {
        throw new RangeError("Invalid protobuf field number");
    }

    const data = Buffer.from(value, "utf8");

    return Buffer.concat([
        encodeVarint((BigInt(field) << 3n) | 2n),
        encodeVarint(data.length),
        data
    ]);
}

function decodeFields(buffer) {
    const fields = new Map();
    let offset = 0;

    while (offset < buffer.length) {
        const keyResult = decodeVarint(buffer, offset);
        offset = keyResult.offset;

        const field = Number(keyResult.value >> 3n);
        const wire = Number(keyResult.value & 7n);

        if (field === 0) {
            throw new Error("Invalid protobuf field");
        }

        let value;

        if (wire === 0) {
            const result = decodeVarint(buffer, offset);
            value = result.value;
            offset = result.offset;
        } else if (wire === 2) {
            const result = decodeVarint(buffer, offset);
            const length = Number(result.value);
            offset = result.offset;

            if (length > buffer.length - offset) {
                throw new Error("Truncated protobuf field");
            }

            value = buffer.subarray(offset, offset + length);
            offset += length;
        } else {
            throw new Error(`Unsupported wire type: ${wire}`);
        }

        if (!fields.has(field)) {
            fields.set(field, []);
        }

        fields.get(field).push({ wire, value });
    }

    return fields;
}

// ============================================================
// 3. MESSAGE CONTRACTS
// ============================================================

class UserRequest {
    constructor(userId) {
        if (!Number.isSafeInteger(userId) || userId <= 0) {
            throw new RpcError(
                Status.INVALID_ARGUMENT,
                "userId must be a positive integer"
            );
        }

        this.userId = userId;
        Object.freeze(this);
    }

    serialize() {
        return encodeInteger(1, this.userId);
    }

    static deserialize(buffer) {
        const fields = decodeFields(buffer);
        const entry = fields.get(1)?.[0];

        if (!entry || entry.wire !== 0) {
            throw new Error("Missing user_id field");
        }

        return new UserRequest(Number(entry.value));
    }
}

class User {
    constructor(userId, name, email) {
        if (!Number.isSafeInteger(userId) || userId <= 0) {
            throw new RpcError(Status.INVALID_ARGUMENT, "Invalid user ID");
        }

        if (typeof name !== "string" || !name.trim()) {
            throw new RpcError(Status.INVALID_ARGUMENT, "Invalid name");
        }

        if (
            typeof email !== "string" ||
            !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)
        ) {
            throw new RpcError(Status.INVALID_ARGUMENT, "Invalid email");
        }

        this.userId = userId;
        this.name = name;
        this.email = email;

        Object.freeze(this);
    }

    serialize() {
        return Buffer.concat([
            encodeInteger(1, this.userId),
            encodeString(2, this.name),
            encodeString(3, this.email)
        ]);
    }

    static deserialize(buffer) {
        const fields = decodeFields(buffer);

        const get = (number, wire) => {
            const entry = fields.get(number)?.[0];

            if (!entry || entry.wire !== wire) {
                throw new Error(`Missing or invalid field ${number}`);
            }

            return entry.value;
        };

        return new User(
            Number(get(1, 0)),
            get(2, 2).toString("utf8"),
            get(3, 2).toString("utf8")
        );
    }
}

// ============================================================
// 4. RPC CONTEXT
// ============================================================

class RpcContext {
    constructor({ metadata = {}, timeout = 5000, signal } = {}) {
        if (!Number.isFinite(timeout) || timeout <= 0) {
            throw new RangeError("Timeout must be positive");
        }

        this.metadata = Object.freeze({ ...metadata });
        this.deadline = Date.now() + timeout;
        this.signal = signal;
    }

    checkActive() {
        if (this.signal?.aborted) {
            throw new RpcError(Status.CANCELLED, "RPC cancelled");
        }

        if (Date.now() > this.deadline) {
            throw new RpcError(
                Status.DEADLINE_EXCEEDED,
                "RPC deadline exceeded"
            );
        }
    }

    remainingTime() {
        return Math.max(0, this.deadline - Date.now());
    }
}

// ============================================================
// 5. ASYNCHRONOUS STREAM
// ============================================================

class AsyncChannel {
    constructor(maxBuffer = 16) {
        this.maxBuffer = maxBuffer;
        this.queue = [];
        this.waitingReaders = [];
        this.waitingWriters = [];
        this.closed = false;
        this.failure = null;
    }

    async write(value) {
        if (this.closed) {
            throw new RpcError(Status.CANCELLED, "Channel closed");
        }

        if (this.waitingReaders.length > 0) {
            this.waitingReaders.shift()({
                value,
                done: false
            });
            return;
        }

        while (this.queue.length >= this.maxBuffer) {
            await new Promise((resolve, reject) => {
                this.waitingWriters.push({ resolve, reject });
            });

            if (this.closed) {
                throw new RpcError(Status.CANCELLED, "Channel closed");
            }
        }

        this.queue.push(value);
    }

    async next() {
        if (this.queue.length > 0) {
            const value = this.queue.shift();

            this.waitingWriters.shift()?.resolve();

            return { value, done: false };
        }

        if (this.failure) {
            throw this.failure;
        }

        if (this.closed) {
            return { done: true, value: undefined };
        }

        return new Promise(resolve => {
            this.waitingReaders.push(resolve);
        });
    }

    close() {
        if (this.closed) return;

        this.closed = true;

        while (this.waitingReaders.length > 0) {
            this.waitingReaders.shift()({
                done: true,
                value: undefined
            });
        }

        while (this.waitingWriters.length > 0) {
            this.waitingWriters.shift().resolve();
        }
    }

    fail(error) {
        this.failure = error;
        this.close();
    }

    [Symbol.asyncIterator]() {
        return this;
    }
}

// ============================================================
// 6. SERVICE IMPLEMENTATION
// ============================================================

class UserService {
    constructor() {
        this.users = new Map([
            [1, new User(1, "Alice", "alice@example.com")],
            [2, new User(2, "Bob", "bob@example.com")],
            [3, new User(3, "Charlie", "charlie@example.com")],
            [4, new User(4, "Diana", "diana@example.com")]
        ]);
    }

    async getUser(request, context) {
        context.checkActive();

        const user = this.users.get(request.userId);

        if (!user) {
            throw new RpcError(Status.NOT_FOUND, "User not found");
        }

        return user;
    }

    async *listUsers(request, context) {
        for (const user of this.users.values()) {
            context.checkActive();
            yield user;
        }
    }

    async uploadUsers(stream, context) {
        let count = 0;
        const seen = new Set();

        for await (const user of stream) {
            context.checkActive();

            if (seen.has(user.userId)) {
                throw new RpcError(
                    Status.INVALID_ARGUMENT,
                    "Duplicate user in stream"
                );
            }

            seen.add(user.userId);
            count++;
        }

        return { received: count };
    }

    async *synchronizeUsers(requestStream, context) {
        for await (const request of requestStream) {
            context.checkActive();

            const user = await this.getUser(request, context);
            yield user;
        }
    }
}

// ============================================================
// 7. SERVICE REGISTRY AND INTERCEPTORS
// ============================================================

class RpcServer extends EventEmitter {
    constructor() {
        super();
        this.methods = new Map();
        this.interceptors = [];
        this.running = false;
    }

    register(name, type, handler) {
        const allowed = new Set([
            "UNARY",
            "SERVER_STREAMING",
            "CLIENT_STREAMING",
            "BIDI_STREAMING"
        ]);

        if (!allowed.has(type)) {
            throw new TypeError("Unsupported RPC type");
        }

        if (this.methods.has(name)) {
            throw new Error(`Duplicate RPC method: ${name}`);
        }

        this.methods.set(name, Object.freeze({ type, handler }));
    }

    use(interceptor) {
        this.interceptors.push(interceptor);
    }

    start() {
        this.running = true;
        this.emit("started");
    }

    stop() {
        this.running = false;
        this.emit("stopped");
    }

    async invoke(name, request, context) {
        if (!this.running) {
            throw new RpcError(Status.UNAVAILABLE, "Server unavailable");
        }

        const descriptor = this.methods.get(name);

        if (!descriptor) {
            throw new RpcError(Status.UNIMPLEMENTED, "Unknown method");
        }

        const execute = async () => {
            context.checkActive();
            return descriptor.handler(request, context);
        };

        let next = execute;

        for (const interceptor of [...this.interceptors].reverse()) {
            const current = next;
            next = () => interceptor(name, context, current);
        }

        try {
            return await next();
        } catch (error) {
            if (error instanceof RpcError) throw error;

            throw new RpcError(Status.INTERNAL, "Internal server failure");
        }
    }
}

// ============================================================
// 8. CLIENT STUB
// ============================================================

class UserServiceStub {
    constructor(server) {
        this.server = server;
    }

    context(options = {}) {
        return new RpcContext(options);
    }

    async getUser(userId, options = {}) {
        const context = this.context(options);

        const request = UserRequest.deserialize(
            new UserRequest(userId).serialize()
        );

        const response = await this.server.invoke(
            "GetUser",
            request,
            context
        );

        return User.deserialize(response.serialize());
    }

    async *listUsers(options = {}) {
        const context = this.context(options);

        const stream = await this.server.invoke(
            "ListUsers",
            new UserRequest(1),
            context
        );

        for await (const user of stream) {
            context.checkActive();
            yield User.deserialize(user.serialize());
        }
    }

    async uploadUsers(users, options = {}) {
        const context = this.context(options);
        const channel = new AsyncChannel(4);

        const producer = (async () => {
            try {
                for await (const user of users) {
                    context.checkActive();

                    await channel.write(
                        User.deserialize(user.serialize())
                    );
                }

                channel.close();
            } catch (error) {
                channel.fail(error);
            }
        })();

        try {
            const result = await this.server.invoke(
                "UploadUsers",
                channel,
                context
            );

            await producer;
            return result;
        } catch (error) {
            channel.fail(error);
            await producer;
            throw error;
        }
    }

    async *synchronizeUsers(requests, options = {}) {
        const context = this.context(options);

        const channel = new AsyncChannel(4);

        const producer = (async () => {
            try {
                for await (const request of requests) {
                    context.checkActive();

                    await channel.write(
                        UserRequest.deserialize(request.serialize())
                    );
                }

                channel.close();
            } catch (error) {
                channel.fail(error);
            }
        })();

        try {
            const responseStream = await this.server.invoke(
                "SynchronizeUsers",
                channel,
                context
            );

            for await (const user of responseStream) {
                context.checkActive();
                yield user;
            }
        } finally {
            channel.close();
            await producer;
        }
    }
}

// ============================================================
// 9. AUTHORIZATION INTERCEPTOR
// ============================================================

async function authenticationInterceptor(name, context, next) {
    const token = context.metadata.authorization;

    if (token !== "service-secret") {
        throw new RpcError(
            Status.PERMISSION_DENIED,
            "Invalid service credentials"
        );
    }

    return next();
}

// ============================================================
// 10. TESTS
// ============================================================

async function runTests() {
    const user = new User(10, "Test", "test@example.com");

    const decoded = User.deserialize(user.serialize());

    console.assert(decoded.userId === 10);
    console.assert(decoded.name === "Test");

    const request = new UserRequest(25);
    console.assert(
        UserRequest.deserialize(request.serialize()).userId === 25
    );

    const channel = new AsyncChannel(2);

    await channel.write("A");
    await channel.write("B");
    channel.close();

    console.assert((await channel.next()).value === "A");
    console.assert((await channel.next()).value === "B");
    console.assert((await channel.next()).done === true);

    try {
        new User(0, "Invalid", "invalid@example.com");
        throw new Error("Invalid user accepted");
    } catch (error) {
        console.assert(error instanceof RpcError);
    }

    console.log("All JavaScript tests passed.");
}

// ============================================================
// 11. APPLICATION
// ============================================================

async function main() {
    await runTests();

    const service = new UserService();
    const server = new RpcServer();

    server.register(
        "GetUser",
        "UNARY",
        service.getUser.bind(service)
    );

    server.register(
        "ListUsers",
        "SERVER_STREAMING",
        service.listUsers.bind(service)
    );

    server.register(
        "UploadUsers",
        "CLIENT_STREAMING",
        service.uploadUsers.bind(service)
    );

    server.register(
        "SynchronizeUsers",
        "BIDI_STREAMING",
        service.synchronizeUsers.bind(service)
    );

    server.use(authenticationInterceptor);

    server.on("started", () => console.log("RPC server started"));
    server.on("stopped", () => console.log("RPC server stopped"));

    server.start();

    const stub = new UserServiceStub(server);
    const options = {
        timeout: 5000,
        metadata: {
            authorization: "service-secret",
            client: "node-client"
        }
    };

    try {
        console.log("\nUNARY RPC");

        console.log(await stub.getUser(1, options));

        console.log("\nSERVER STREAMING RPC");

        for await (const user of stub.listUsers(options)) {
            console.log(user);
        }

        console.log("\nCLIENT STREAMING RPC");

        async function* uploadStream() {
            yield new User(10, "Emma", "emma@example.com");
            yield new User(11, "Frank", "frank@example.com");
        }

        console.log(
            await stub.uploadUsers(uploadStream(), options)
        );

        console.log("\nBIDIRECTIONAL STREAMING RPC");

        async function* requestStream() {
            yield new UserRequest(1);
            yield new UserRequest(2);
            yield new UserRequest(3);
        }

        for await (
            const user of stub.synchronizeUsers(requestStream(), options)
        ) {
            console.log(user);
        }

        console.log("\nERROR HANDLING");

        try {
            await stub.getUser(999, options);
        } catch (error) {
            console.log(error.name, error.code, error.message);
        }

        console.log("\nAUTHORIZATION FAILURE");

        try {
            await stub.getUser(1, {
                metadata: { authorization: "invalid" }
            });
        } catch (error) {
            console.log(error.name, error.code, error.message);
        }

    } finally {
        server.stop();
    }
}

main().catch(error => {
    console.error("Application failure:", error);
    process.exitCode = 1;
});
