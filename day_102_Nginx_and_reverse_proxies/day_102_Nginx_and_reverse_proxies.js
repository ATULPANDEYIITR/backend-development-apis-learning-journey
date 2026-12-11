"use strict";

/*
 * Nginx and Reverse Proxy Engineering
 *
 * Node.js implementation:
 * - HTTP reverse proxy
 * - HTTPS/TLS termination
 * - Round-robin and least-connections balancing
 * - Health monitoring
 * - Static file delivery
 * - Request and response streaming
 * - Upstream failure handling
 * - Event-driven health transitions
 *
 * Run:
 * node reverse_proxy.js
 *
 * TLS:
 * TLS_CERT=server.crt TLS_KEY=server.key node reverse_proxy.js
 *
 * No third-party dependencies.
 */

const http = require("node:http");
const https = require("node:https");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { URL } = require("node:url");
const { EventEmitter } = require("node:events");

const CONFIG = Object.freeze({
    host: "127.0.0.1",
    port: 8080,
    staticRoot: path.resolve("public"),
    algorithm: "round_robin",
    requestTimeout: 5000,
    healthInterval: 10000,
    failureThreshold: 3,
    maximumBody: 2 * 1024 * 1024,
    upstreams: [
        { id: "api-1", url: "http://127.0.0.1:8001" },
        { id: "api-2", url: "http://127.0.0.1:8002" }
    ]
});

class ProxyError extends Error {
    constructor(message, statusCode = 502) {
        super(message);
        this.name = "ProxyError";
        this.statusCode = statusCode;
    }
}

class Upstream {
    constructor(id, address) {
        this.id = id;
        this.url = new URL(address);
        this.active = 0;
        this.requests = 0;
        this.failures = 0;
        this.consecutiveFailures = 0;
        this.healthy = true;
    }

    acquire() {
        this.active++;
        this.requests++;
    }

    release(success) {
        this.active = Math.max(0, this.active - 1);

        if (success) {
            this.consecutiveFailures = 0;
            this.healthy = true;
        } else {
            this.failures++;
            this.consecutiveFailures++;

            if (this.consecutiveFailures >= CONFIG.failureThreshold) {
                this.healthy = false;
            }
        }
    }

    snapshot() {
        return {
            id: this.id,
            address: this.url.origin,
            healthy: this.healthy,
            active: this.active,
            requests: this.requests,
            failures: this.failures
        };
    }
}

class LoadBalancer extends EventEmitter {
    constructor(upstreams, algorithm) {
        super();

        if (!upstreams.length) {
            throw new Error("At least one upstream is required.");
        }

        if (!["round_robin", "least_connections"].includes(algorithm)) {
            throw new Error("Unsupported load balancing algorithm.");
        }

        this.upstreams = upstreams;
        this.algorithm = algorithm;
        this.index = 0;
    }

    select() {
        const healthy = this.upstreams.filter(item => item.healthy);

        if (!healthy.length) {
            throw new ProxyError("No healthy upstream available.");
        }

        let selected;

        if (this.algorithm === "least_connections") {
            selected = healthy.reduce((best, current) =>
                current.active < best.active ? current : best
            );
        } else {
            selected = healthy[this.index % healthy.length];
            this.index++;
        }

        return selected;
    }
}

class ReverseProxy {
    constructor(config) {
        this.config = config;

        if (!Number.isInteger(config.port) ||
            config.port < 1 || config.port > 65535) {
            throw new Error("Invalid listening port.");
        }

        if (!fs.existsSync(config.staticRoot) ||
            !fs.statSync(config.staticRoot).isDirectory()) {
            throw new Error("Static root must be an existing directory.");
        }

        this.upstreams = config.upstreams.map(item => {
            const url = new URL(item.url);

            if (!["http:", "https:"].includes(url.protocol) ||
                url.username || url.password) {
                throw new Error(`Invalid upstream: ${item.id}`);
            }

            return new Upstream(item.id, item.url);
        });

        this.balancer = new LoadBalancer(
            this.upstreams,
            config.algorithm
        );

        this.server = null;
        this.healthTimer = null;

        this.balancer.on("health-change", event => {
            console.log("UPSTREAM HEALTH:", event);
        });
    }

    async handle(req, res) {
        try {
            if (req.url.length > 8192) {
                throw new ProxyError("Request URI too long.", 414);
            }

            if (req.url === "/health") {
                return this.healthResponse(res);
            }

            if (req.url.startsWith("/static/")) {
                return await this.serveStatic(req, res);
            }

            return await this.proxyRequest(req, res);

        } catch (error) {
            console.error("Request failed:", error.message);

            if (!res.headersSent && !res.destroyed) {
                res.writeHead(error.statusCode || 502, {
                    "Content-Type": "application/json",
                    "Connection": "close"
                });

                res.end(JSON.stringify({
                    error: error.message
                }));
            } else if (!res.destroyed) {
                res.destroy(error);
            }
        }
    }

    healthResponse(res) {
        const body = Buffer.from(JSON.stringify({
            status: "running",
            upstreams: this.upstreams.map(item => item.snapshot())
        }));

        res.writeHead(200, {
            "Content-Type": "application/json",
            "Content-Length": body.length
        });

        res.end(body);
    }

    async serveStatic(req, res) {
        if (!["GET", "HEAD"].includes(req.method)) {
            throw new ProxyError("Method not allowed.", 405);
        }

        let decoded;

        try {
            decoded = decodeURIComponent(
                new URL(req.url, "http://localhost").pathname
            );
        } catch {
            throw new ProxyError("Invalid URL encoding.", 400);
        }

        const relative = decoded.slice("/static/".length) || "index.html";
        const root = path.resolve(this.config.staticRoot);
        const filename = path.resolve(root, relative);

        if (filename !== root &&
            !filename.startsWith(root + path.sep)) {
            throw new ProxyError("Static path traversal rejected.", 403);
        }

        let stat;

        try {
            stat = await fs.promises.stat(filename);
        } catch {
            throw new ProxyError("Static file not found.", 404);
        }

        if (!stat.isFile()) {
            throw new ProxyError("Not a regular file.", 404);
        }

        const contentTypes = {
            ".html": "text/html; charset=utf-8",
            ".css": "text/css; charset=utf-8",
            ".js": "text/javascript; charset=utf-8",
            ".json": "application/json",
            ".png": "image/png",
            ".jpg": "image/jpeg",
            ".svg": "image/svg+xml",
            ".txt": "text/plain; charset=utf-8"
        };

        const contentType =
            contentTypes[path.extname(filename).toLowerCase()] ||
            "application/octet-stream";

        res.writeHead(200, {
            "Content-Type": contentType,
            "Content-Length": stat.size,
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "public, max-age=300"
        });

        if (req.method === "HEAD") {
            return res.end();
        }

        await new Promise((resolve, reject) => {
            const stream = fs.createReadStream(filename);

            stream.on("error", reject);
            res.on("error", reject);
            res.on("finish", resolve);

            stream.pipe(res);
        });
    }

    proxyRequest(req, res) {
        return new Promise((resolve, reject) => {
            let upstream;

            try {
                upstream = this.balancer.select();
            } catch (error) {
                return reject(error);
            }

            upstream.acquire();

            let finished = false;
            let completed = false;

            const finish = success => {
                if (finished) return;
                finished = true;
                upstream.release(success);
            };

            const transport = upstream.url.protocol === "https:"
                ? https
                : http;

            const targetPath = upstream.url.pathname.replace(/\/$/, "") +
                req.url;

            const headers = { ...req.headers };

            delete headers.connection;
            delete headers["proxy-authorization"];
            delete headers["proxy-authenticate"];
            delete headers.upgrade;
            delete headers.host;

            headers.host = upstream.url.host;
            headers["x-forwarded-for"] = [
                headers["x-forwarded-for"],
                req.socket.remoteAddress
            ].filter(Boolean).join(", ");

            headers["x-forwarded-proto"] =
                req.socket.encrypted ? "https" : "http";

            headers["x-forwarded-host"] = req.headers.host || "";

            const options = {
                protocol: upstream.url.protocol,
                hostname: upstream.url.hostname,
                port: upstream.url.port || undefined,
                method: req.method,
                path: targetPath,
                headers,
                timeout: this.config.requestTimeout
            };

            const upstreamRequest = transport.request(
                options,
                upstreamResponse => {
                    completed = true;

                    const responseHeaders = { ...upstreamResponse.headers };

                    delete responseHeaders.connection;
                    delete responseHeaders["transfer-encoding"];

                    res.writeHead(
                        upstreamResponse.statusCode || 502,
                        responseHeaders
                    );

                    upstreamResponse.on("end", () => finish(
                        (upstreamResponse.statusCode || 500) < 500
                    ));

                    upstreamResponse.on("error", error => {
                        finish(false);
                        reject(error);
                    });

                    upstreamResponse.pipe(res);

                    res.on("finish", () => {
                        finish((upstreamResponse.statusCode || 500) < 500);
                        resolve();
                    });
                }
            );

            upstreamRequest.on("error", error => {
                finish(false);
                reject(error);
            });

            upstreamRequest.on("timeout", () => {
                upstreamRequest.destroy(
                    new Error("Upstream request timed out.")
                );
            });

            req.on("aborted", () => {
                upstreamRequest.destroy();
                finish(false);
            });

            res.on("close", () => {
                if (!res.writableFinished) {
                    upstreamRequest.destroy();
                    finish(false);
                }
            });

            req.pipe(upstreamRequest);

            if (req.method === "GET" || req.method === "HEAD") {
                // Empty requests are completed by the incoming stream.
            }

            if (completed && upstreamRequest.destroyed) {
                finish(false);
            }
        });
    }

    async checkHealth(upstream) {
        const client = upstream.url.protocol === "https:" ? https : http;

        return new Promise(resolve => {
            const request = client.get(
                new URL("/health", upstream.url),
                { timeout: 3000 },
                response => {
                    response.resume();

                    const success = response.statusCode >= 200 &&
                        response.statusCode < 400;

                    const previous = upstream.healthy;
                    upstream.release(success);

                    if (previous !== upstream.healthy) {
                        this.balancer.emit("health-change", {
                            upstream: upstream.id,
                            healthy: upstream.healthy
                        });
                    }

                    resolve(success);
                }
            );

            request.on("error", () => {
                const previous = upstream.healthy;
                upstream.release(false);

                if (previous !== upstream.healthy) {
                    this.balancer.emit("health-change", {
                        upstream: upstream.id,
                        healthy: upstream.healthy
                    });
                }

                resolve(false);
            });

            request.on("timeout", () => request.destroy());
        });
    }

    startHealthMonitoring() {
        this.healthTimer = setInterval(() => {
            Promise.all(
                this.upstreams.map(item => this.checkHealth(item))
            ).catch(error => console.error(error));
        }, this.config.healthInterval);

        this.healthTimer.unref();
    }

    async start() {
        const tlsCert = process.env.TLS_CERT;
        const tlsKey = process.env.TLS_KEY;

        if (Boolean(tlsCert) !== Boolean(tlsKey)) {
            throw new Error("TLS_CERT and TLS_KEY must be supplied together.");
        }

        if (tlsCert && (!fs.existsSync(tlsCert) || !fs.existsSync(tlsKey))) {
            throw new Error("TLS certificate or private key not found.");
        }

        const listener = (req, res) => {
            this.handle(req, res).catch(error => {
                console.error(error);
                if (!res.headersSent) {
                    res.writeHead(500);
                    res.end();
                }
            });
        };

        if (tlsCert) {
            this.server = https.createServer({
                key: fs.readFileSync(tlsKey),
                cert: fs.readFileSync(tlsCert),
                minVersion: "TLSv1.2"
            }, listener);
        } else {
            this.server = http.createServer(listener);
        }

        await new Promise((resolve, reject) => {
            this.server.once("error", reject);
            this.server.listen(
                this.config.port,
                this.config.host,
                resolve
            );
        });

        this.startHealthMonitoring();

        console.log(
            `Reverse proxy listening on ${this.config.host}:${this.config.port}`
        );
    }

    async stop() {
        if (this.healthTimer) {
            clearInterval(this.healthTimer);
        }

        if (this.server) {
            await new Promise(resolve => this.server.close(resolve));
        }
    }
}

function runTests() {
    const servers = [
        new Upstream("one", "http://127.0.0.1:8001"),
        new Upstream("two", "http://127.0.0.1:8002")
    ];

    const roundRobin = new LoadBalancer(servers, "round_robin");

    if (roundRobin.select().id !== "one") {
        throw new Error("Round-robin test failed.");
    }

    if (roundRobin.select().id !== "two") {
        throw new Error("Round-robin test failed.");
    }

    const least = new LoadBalancer(servers, "least_connections");

    servers[0].acquire();

    if (least.select().id !== "two") {
        throw new Error("Least-connections test failed.");
    }

    servers[0].release(true);

    for (let i = 0; i < CONFIG.failureThreshold; i++) {
        servers[0].release(false);
    }

    if (servers[0].healthy) {
        throw new Error("Health threshold test failed.");
    }

    console.log("All JavaScript tests passed.");
}

async function main() {
    if (process.argv.includes("--test")) {
        runTests();
        return;
    }

    const proxy = new ReverseProxy(CONFIG);

    const shutdown = async () => {
        await proxy.stop();
        process.exit(0);
    };

    process.on("SIGINT", shutdown);
    process.on("SIGTERM", shutdown);

    await proxy.start();
}

if (require.main === module) {
    main().catch(error => {
        console.error("Startup failed:", error.message);
        process.exitCode = 1;
    });
}

module.exports = {
    Upstream,
    LoadBalancer,
    ReverseProxy,
    ProxyError,
    runTests
};
