"use strict";

/*
 * Day 111 - Reliability Engineering
 * Retry, circuit breaker, bulkhead, and graceful fallback simulation.
 * Run: node day_111_reliability_engineering.js
 */

class RetryPolicy {
    constructor(maxAttempts = 4, baseDelay = 0.5, maxDelay = 4) {
        if (!Number.isInteger(maxAttempts) || maxAttempts < 1 || baseDelay < 0 || maxDelay < 0) {
            throw new Error("Invalid retry policy.");
        }
        Object.assign(this, { maxAttempts, baseDelay, maxDelay });
    }
    delays(seed = 7) {
        let state = seed >>> 0;
        const random = () => {
            state = (1664525 * state + 1013904223) >>> 0;
            return state / 4294967296;
        };
        return Array.from({ length: this.maxAttempts - 1 }, (_, i) => {
            const cap = Math.min(this.maxDelay, this.baseDelay * (2 ** i));
            return Number((random() * cap).toFixed(3)); // deterministic full jitter
        });
    }
}

class CircuitBreaker {
    constructor(failureThreshold, resetTimeout) {
        if (failureThreshold < 1 || resetTimeout <= 0) throw new Error("Invalid breaker settings.");
        this.failureThreshold = failureThreshold;
        this.resetTimeout = resetTimeout;
        this.failures = 0;
        this.state = "CLOSED";
        this.openedAt = null;
    }
    allow(now) {
        if (this.state === "OPEN") {
            if (now - this.openedAt >= this.resetTimeout) {
                this.state = "HALF_OPEN";
                return true; // one trial request
            }
            return false;
        }
        return this.state !== "HALF_OPEN";
    }
    success() {
        this.failures = 0;
        this.state = "CLOSED";
        this.openedAt = null;
    }
    failure(now) {
        this.failures += 1;
        if (this.state === "HALF_OPEN" || this.failures >= this.failureThreshold) {
            this.state = "OPEN";
            this.openedAt = now;
        }
    }
}

class Bulkhead {
    constructor(capacity) {
        if (!Number.isInteger(capacity) || capacity < 1) throw new Error("Capacity must be positive.");
        this.capacity = capacity;
        this.inFlight = 0;
    }
    acquire() {
        if (this.inFlight >= this.capacity) return false;
        this.inFlight += 1;
        return true;
    }
    release() {
        if (this.inFlight === 0) throw new Error("No slot is held.");
        this.inFlight -= 1;
    }
}

function main() {
    console.log("Retry delays:", new RetryPolicy().delays());
    const breaker = new CircuitBreaker(2, 5);
    [1, 2].forEach(now => {
        if (breaker.allow(now)) breaker.failure(now);
        console.log("time", now, "state", breaker.state);
    });
    console.log("time 3 allowed:", breaker.allow(3));
    console.log("time 7.1 allowed:", breaker.allow(7.1), "state", breaker.state);
    breaker.success();
    console.log("after successful trial:", breaker.state);

    const bulkhead = new Bulkhead(2);
    console.log("Bulkhead slots:", bulkhead.acquire(), bulkhead.acquire(), bulkhead.acquire());
    bulkhead.release();
    console.log("After release:", bulkhead.acquire());

    const fallback = (primary, cached) => {
        try { return primary(); } catch (error) { return cached; }
    };
    console.log("Graceful degradation:", fallback(() => { throw new Error("timeout"); }, "cached response"));
}

main();
