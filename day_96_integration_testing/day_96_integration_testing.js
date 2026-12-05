'use strict';

/**
 * Integration Testing: Event-driven service architecture.
 *
 * Demonstrates:
 * - Asynchronous service interactions.
 * - Database adapter behavior.
 * - Message queue integration.
 * - Event-driven processing.
 * - Retry and dead-letter handling.
 * - Idempotency.
 * - Consumer failure isolation.
 * - End-to-end assertions using Node.js.
 */

const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const { randomUUID } = require('node:crypto');

class IntegrationError extends Error {}
class ValidationError extends IntegrationError {}
class DatabaseError extends IntegrationError {}
class QueueError extends IntegrationError {}

class DatabaseAdapter {
    constructor() {
        this.orders = new Map();
        this.outbox = new Map();
        this.processed = new Set();
        this.available = true;
    }

    checkAvailability() {
        if (!this.available) {
            throw new DatabaseError('Database unavailable');
        }
    }

    async transaction(operation) {
        this.checkAvailability();

        // Copy-on-write provides rollback behavior in this adapter.
        const orders = new Map(this.orders);
        const outbox = new Map(this.outbox);

        try {
            return await operation();
        } catch (error) {
            this.orders = orders;
            this.outbox = outbox;
            throw error;
        }
    }

    async insertOrder(order, event) {
        return this.transaction(async () => {
            if (this.orders.has(order.id)) {
                throw new DatabaseError('Duplicate order');
            }

            this.orders.set(order.id, { ...order });
            this.outbox.set(event.id, {
                ...event,
                published: false
            });

            return order;
        });
    }

    async findOrder(id) {
        this.checkAvailability();

        const order = this.orders.get(id);
        return order ? { ...order } : null;
    }

    async pendingEvents() {
        this.checkAvailability();

        return [...this.outbox.values()]
            .filter(event => !event.published)
            .map(event => structuredClone(event));
    }

    async markPublished(id) {
        this.checkAvailability();

        const event = this.outbox.get(id);

        if (!event) {
            throw new DatabaseError('Outbox event not found');
        }

        event.published = true;
    }

    async confirmOrder(event) {
        return this.transaction(async () => {
            if (this.processed.has(event.id)) {
                return false;
            }

            const order = this.orders.get(event.payload.orderId);

            if (!order) {
                throw new DatabaseError('Referenced order not found');
            }

            this.processed.add(event.id);
            order.status = 'CONFIRMED';

            return true;
        });
    }
}

class MessageBroker extends EventEmitter {
    constructor() {
        super();
        this.messages = [];
        this.deadLetters = [];
        this.available = true;
    }

    async publish(event) {
        if (!this.available) {
            throw new QueueError('Broker unavailable');
        }

        this.messages.push(structuredClone(event));
        this.emit('published', event);
    }

    async consume() {
        if (!this.available) {
            throw new QueueError('Broker unavailable');
        }

        return this.messages.shift() ?? null;
    }

    async deadLetter(event, reason) {
        this.deadLetters.push({
            event: structuredClone(event),
            reason
        });
    }
}

class OrderService {
    constructor(database) {
        this.database = database;
    }

    async createOrder(customer, amount) {
        if (typeof customer !== 'string' || !customer.trim()) {
            throw new ValidationError('Customer is required');
        }

        if (
            typeof amount !== 'number' ||
            !Number.isFinite(amount) ||
            amount <= 0 ||
            amount > 1_000_000
        ) {
            throw new ValidationError('Invalid order amount');
        }

        const order = {
            id: randomUUID(),
            customer: customer.trim(),
            amount,
            status: 'PENDING'
        };

        const event = {
            id: randomUUID(),
            type: 'ORDER_CREATED',
            payload: {
                orderId: order.id,
                customer: order.customer,
                amount
            }
        };

        await this.database.insertOrder(order, event);

        return order;
    }
}

class OutboxPublisher {
    constructor(database, broker) {
        this.database = database;
        this.broker = broker;
    }

    async dispatch() {
        const events = await this.database.pendingEvents();
        let count = 0;

        for (const event of events) {
            await this.broker.publish(event);
            await this.database.markPublished(event.id);
            count++;
        }

        return count;
    }
}

class OrderWorker {
    constructor(database, broker, maxAttempts = 3) {
        this.database = database;
        this.broker = broker;
        this.maxAttempts = maxAttempts;
    }

    async processOne() {
        const event = await this.broker.consume();

        if (!event) {
            return false;
        }

        if (event.type !== 'ORDER_CREATED') {
            await this.broker.deadLetter(
                event,
                'Unsupported event type'
            );
            return false;
        }

        try {
            await this.database.confirmOrder(event);
            return true;
        } catch (error) {
            const attempts = (event.attempts ?? 0) + 1;

            if (attempts >= this.maxAttempts) {
                await this.broker.deadLetter(
                    event,
                    error.message
                );
                return false;
            }

            event.attempts = attempts;
            this.broker.messages.unshift(event);

            throw error;
        }
    }
}

async function runIntegrationTests() {
    const database = new DatabaseAdapter();
    const broker = new MessageBroker();

    const service = new OrderService(database);
    const publisher = new OutboxPublisher(database, broker);
    const worker = new OrderWorker(database, broker);

    let publicationEvents = 0;

    broker.on('published', () => {
        publicationEvents++;
    });

    // Test 1: Complete service-database-queue workflow.
    const order = await service.createOrder('Customer A', 1200);

    assert.equal(order.status, 'PENDING');
    assert.equal(await publisher.dispatch(), 1);
    assert.equal(publicationEvents, 1);

    assert.equal(await worker.processOne(), true);

    const confirmed = await database.findOrder(order.id);

    assert.equal(confirmed.status, 'CONFIRMED');

    // Test 2: Database transaction rollback.
    const secondOrder = await service.createOrder('Customer B', 900);
    const secondEvent = [...database.outbox.values()]
        .find(event => event.payload.orderId === secondOrder.id);

    const originalCount = database.orders.size;

    await assert.rejects(
        database.insertOrder(
            secondOrder,
            {
                id: secondEvent.id,
                type: 'ORDER_CREATED',
                payload: {}
            }
        ),
        DatabaseError
    );

    assert.equal(database.orders.size, originalCount);

    // Test 3: Queue outage does not lose committed outbox data.
    const thirdOrder = await service.createOrder('Customer C', 500);

    broker.available = false;

    await assert.rejects(
        publisher.dispatch(),
        QueueError
    );

    const pending = await database.pendingEvents();

    assert.ok(
        pending.some(event => event.payload.orderId === thirdOrder.id)
    );

    broker.available = true;

    assert.ok(await publisher.dispatch() > 0);

    // Test 4: Duplicate event processing.
    const duplicateEvent = [...database.outbox.values()]
        .find(event => event.payload.orderId === thirdOrder.id);

    const firstResult = await database.confirmOrder(duplicateEvent);
    const secondResult = await database.confirmOrder(duplicateEvent);

    assert.equal(firstResult, true);
    assert.equal(secondResult, false);

    // Test 5: Invalid input.
    await assert.rejects(
        service.createOrder('', 100),
        ValidationError
    );

    await assert.rejects(
        service.createOrder('Customer D', NaN),
        ValidationError
    );

    // Test 6: Database outage.
    database.available = false;

    await assert.rejects(
        database.findOrder(order.id),
        DatabaseError
    );

    database.available = true;

    // Test 7: Empty queue.
    assert.equal(await worker.processOne(), false);

    // Test 8: Unsupported events enter dead-letter storage.
    await broker.publish({
        id: randomUUID(),
        type: 'UNKNOWN_EVENT',
        payload: {}
    });

    assert.equal(await worker.processOne(), false);
    assert.equal(broker.deadLetters.length, 1);

    console.log('Integration test suite passed.');
    console.log({
        orders: database.orders.size,
        publishedEvents: publicationEvents,
        processedEvents: database.processed.size,
        deadLetterEvents: broker.deadLetters.length
    });
}

runIntegrationTests().catch(error => {
    console.error('Integration testing failed:', error);
    process.exitCode = 1;
});
