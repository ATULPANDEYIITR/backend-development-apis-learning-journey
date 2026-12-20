"use strict";

/*
 * Day 116 - Advanced API Performance
 * TTL/LRU cache, connection pool, batching, and bounded asynchronous calls.
 * Run: node day_116_advanced_api_performance.js
 */

class TTLCache {
    constructor(capacity, ttlMs) {
        if (capacity < 1 || ttlMs <= 0) throw new Error("Invalid cache configuration.");
        this.capacity = capacity;
        this.ttlMs = ttlMs;
        this.entries = new Map();
    }
    get(key, now) {
        const entry = this.entries.get(key);
        if (!entry) return null;
        if (now >= entry.expiresAt) {
            this.entries.delete(key);
            return null;
        }
        this.entries.delete(key);
        this.entries.set(key, entry); // move key to most-recent position
        return entry.value;
    }
    put(key, value, now) {
        this.entries.delete(key);
        this.entries.set(key, { value, expiresAt: now + this.ttlMs });
        while (this.entries.size > this.capacity) {
            this.entries.delete(this.entries.keys().next().value);
        }
    }
}

class ConnectionPool {
    constructor(size) {
        if (size < 1) throw new Error("Pool size must be positive.");
        this.connections = Array.from({ length: size }, (_, index) => ({
            id: index + 1, inUse: false
        }));
    }
    acquire() {
        const connection = this.connections.find(item => !item.inUse);
        if (!connection) return null;
        connection.inUse = true;
        return connection;
    }
    release(connection) {
        if (!this.connections.includes(connection) || !connection.inUse) {
            throw new Error("Connection is unknown or not leased.");
        }
        connection.inUse = false;
    }
}

async function fetchBatch(ids, concurrency) {
    if (concurrency < 1) throw new Error("Concurrency must be positive.");
    const results = new Array(ids.length);
    let next = 0;
    async function worker() {
        while (true) {
            const index = next++;
            if (index >= ids.length) return;
            await new Promise(resolve => setTimeout(resolve, 10)); // simulate I/O wait
            results[index] = "item-" + ids[index];
        }
    }
    await Promise.all(Array.from({ length: Math.min(concurrency, ids.length) }, worker));
    return results;
}

async function main() {
    const cache = new TTLCache(2, 10000);
    cache.put("product:1", "Keyboard", 100);
    console.log("Cache hit:", cache.get("product:1", 105));
    console.log("Expired entry:", cache.get("product:1", 10101));
    cache.put("product:2", "Mouse", 10200);
    cache.put("product:3", "Monitor", 10200);
    cache.put("product:4", "Dock", 10200);
    console.log("LRU keys:", [...cache.entries.keys()]);

    const pool = new ConnectionPool(2);
    const first = pool.acquire();
    const second = pool.acquire();
    console.log("Pool leases:", first.id, second.id);
    console.log("Third acquisition while full:", pool.acquire());
    pool.release(first);
    console.log("Acquired after release:", pool.acquire().id);

    console.log("Batched async results:", await fetchBatch([1, 2, 3, 4, 5], 2));
}

main().catch(error => {
    console.error(error.message);
    process.exitCode = 1;
});
