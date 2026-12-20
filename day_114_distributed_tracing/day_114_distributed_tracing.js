"use strict";

/*
 * Day 114 - Distributed Tracing
 * Parent-child spans and propagation of W3C-style trace context.
 * Run: node day_114_distributed_tracing.js
 */
const { randomBytes } = require("node:crypto");

const id = (bytes) => randomBytes(bytes).toString("hex");

class Tracer {
    constructor() {
        this.traceId = id(16);
        this.spans = [];
    }
    startSpan(name, service, parent, startMs, attributes = {}) {
        const span = {
            traceId: this.traceId,
            spanId: id(8),
            name,
            service,
            parentSpanId: parent ? parent.spanId : null,
            startMs,
            endMs: null,
            attributes
        };
        this.spans.push(span);
        return span;
    }
    finish(span, endMs) {
        if (endMs < span.startMs || span.endMs !== null) {
            throw new Error("Invalid or repeated span completion.");
        }
        span.endMs = endMs;
    }
    propagationHeaders(span) {
        return { traceparent: "00-" + span.traceId + "-" + span.spanId + "-01" };
    }
    summary() {
        return this.spans.map(s => {
            if (s.endMs === null) throw new Error("Unfinished span: " + s.name);
            return {
                service: s.service,
                operation: s.name,
                parent: s.parentSpanId || "ROOT",
                duration_ms: s.endMs - s.startMs
            };
        });
    }
}

function main() {
    const tracer = new Tracer();
    const root = tracer.startSpan("POST /orders", "api-gateway", null, 0);
    const auth = tracer.startSpan("validate-token", "identity", root, 2);
    tracer.finish(auth, 8);
    const stock = tracer.startSpan("reserve-stock", "inventory", root, 10, { sku: "SKU-1001" });
    tracer.finish(stock, 38);
    const persist = tracer.startSpan("insert-order", "orders", root, 40);
    tracer.finish(persist, 55);
    tracer.finish(root, 60);

    console.log("Trace ID:", tracer.traceId);
    console.log("Propagated context:", tracer.propagationHeaders(root));
    console.log("Trace spans:", JSON.stringify(tracer.summary(), null, 2));
}

main();
