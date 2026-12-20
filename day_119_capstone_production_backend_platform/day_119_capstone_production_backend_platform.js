"use strict";

/*
 * Day 119 - Capstone: Production Backend Platform
 * Order workflow with authorization, idempotency, inventory, outbox, cache,
 * and health checks. This is an in-memory domain simulation, not an HTTP server.
 * Run: node day_119_capstone_production_backend_platform.js
 */

class OrderPlatform {
    constructor() {
        this.products = new Map([["SKU-1001", {
            sku: "SKU-1001", name: "Mechanical Keyboard", priceCents: 7500, available: 10
        }]]);
        this.orders = new Map();
        this.idempotency = new Map();
        this.outbox = [];
        this.cache = new Map();
        this.nextOrderId = 1;
        this.dependencies = { database: true, cache: true, eventBroker: true };
    }

    createOrder(role, customerId, sku, quantity, idempotencyKey) {
        if (!["customer", "admin"].includes(role)) throw new Error("Role cannot create orders.");
        if (!customerId || !idempotencyKey) throw new Error("Customer and idempotency key required.");
        if (!Number.isInteger(quantity) || quantity < 1 || quantity > 20) {
            throw new Error("Quantity must be between 1 and 20.");
        }
        if (this.idempotency.has(idempotencyKey)) {
            return this.orders.get(this.idempotency.get(idempotencyKey));
        }
        const product = this.products.get(sku);
        if (!product) throw new Error("Product does not exist.");
        if (product.available < quantity) throw new Error("Insufficient stock.");

        // A real application performs these writes in one database transaction.
        product.available -= quantity;
        const order = {
            orderId: this.nextOrderId++, customerId, sku, quantity,
            totalCents: product.priceCents * quantity, status: "PENDING_PAYMENT"
        };
        this.orders.set(order.orderId, order);
        this.idempotency.set(idempotencyKey, order.orderId);
        this.outbox.push({
            eventId: "order-created-" + order.orderId,
            eventType: "order.created",
            aggregateId: order.orderId,
            published: false
        });
        this.cache.delete("product:" + sku);
        return order;
    }

    productView(sku) {
        const key = "product:" + sku;
        if (this.dependencies.cache && this.cache.has(key)) return this.cache.get(key);
        const product = this.products.get(sku);
        if (!product) throw new Error("Product does not exist.");
        const view = { ...product };
        if (this.dependencies.cache) this.cache.set(key, view);
        return view;
    }

    publishOutbox() {
        if (!this.dependencies.eventBroker) throw new Error("Broker unavailable; keep events pending.");
        let published = 0;
        for (const event of this.outbox) {
            if (!event.published) { event.published = true; published++; }
        }
        return published;
    }

    health() {
        const healthy = Object.values(this.dependencies).every(Boolean);
        return {
            status: healthy ? "healthy" : "degraded",
            dependencies: { ...this.dependencies },
            pendingOutboxEvents: this.outbox.filter(event => !event.published).length
        };
    }
}

function main() {
    const platform = new OrderPlatform();
    console.log("Product view:", platform.productView("SKU-1001"));
    const order = platform.createOrder("customer", "customer-42", "SKU-1001", 2, "checkout-abc");
    const replay = platform.createOrder("customer", "customer-42", "SKU-1001", 2, "checkout-abc");
    console.log("Created order:", order);
    console.log("Idempotent replay:", replay.orderId === order.orderId);
    console.log("Inventory after reservation:", platform.products.get("SKU-1001").available);
    console.log("Outbox published:", platform.publishOutbox());
    console.log("Health:", platform.health());
    try {
        platform.createOrder("guest", "guest-1", "SKU-1001", 1, "guest-key");
    } catch (error) {
        console.log("Expected authorization rejection:", error.message);
    }
}

main();
