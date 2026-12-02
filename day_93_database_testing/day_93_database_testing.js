"use strict";

/*
 * Database Testing: JavaScript Transaction and Isolation Laboratory.
 *
 * Demonstrates:
 * - Independent database instances
 * - Asynchronous transactions
 * - Reusable fixtures
 * - Snapshot isolation
 * - Optimistic concurrency control
 * - Transaction rollback
 * - Constraint validation
 * - Failure injection
 * - Event-driven test reporting
 *
 * Runtime: Node.js 18+
 * Dependencies: None
 */

const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const { performance } = require("node:perf_hooks");
const crypto = require("node:crypto");

// ============================================================
// 1. DOMAIN ERRORS
// ============================================================

class DatabaseError extends Error {}

class ConstraintViolation extends DatabaseError {}

class SerializationConflict extends DatabaseError {}

class TransactionStateError extends DatabaseError {}

class TransactionState {
    static ACTIVE = "ACTIVE";
    static COMMITTED = "COMMITTED";
    static ROLLED_BACK = "ROLLED_BACK";
}

// ============================================================
// 2. DATABASE ENGINE
// ============================================================

class TestDatabase extends EventEmitter {

    constructor(name) {
        super();

        if (!name || typeof name !== "string") {
            throw new TypeError("Database name is required");
        }

        this.name = name;
        this.accounts = new Map();
        this.ledger = [];
        this.version = 0;
        this.locked = false;
    }

    seed(accounts) {

        if (this.accounts.size !== 0) {
            throw new DatabaseError("Database is already initialized");
        }

        for (const account of accounts) {
            this.validateAccount(account);

            if (this.accounts.has(account.id)) {
                throw new ConstraintViolation("Duplicate account ID");
            }

            this.accounts.set(account.id, Object.freeze({
                ...account
            }));
        }

        this.version++;
        this.emit("seeded", this.accounts.size);
    }

    validateAccount(account) {

        if (!Number.isSafeInteger(account.id) || account.id <= 0) {
            throw new ConstraintViolation("Invalid account ID");
        }

        if (typeof account.owner !== "string" ||
            account.owner.trim().length === 0) {
            throw new ConstraintViolation("Invalid owner");
        }

        if (!Number.isFinite(account.balance) ||
            account.balance < 0) {
            throw new ConstraintViolation("Invalid balance");
        }
    }

    snapshot() {
        return {
            version: this.version,
            accounts: new Map(this.accounts),
            ledger: [...this.ledger]
        };
    }

    beginTransaction() {
        return new DatabaseTransaction(this);
    }

    reset(accounts) {
        this.accounts.clear();
        this.ledger.length = 0;
        this.seed(accounts);
    }
}

// ============================================================
// 3. TRANSACTION
// ============================================================

class DatabaseTransaction {

    constructor(database) {
        this.database = database;
        this.snapshot = database.snapshot();

        this.state = TransactionState.ACTIVE;

        this.accounts = new Map(this.snapshot.accounts);
        this.ledger = [...this.snapshot.ledger];

        this.changes = [];
    }

    ensureActive() {

        if (this.state !== TransactionState.ACTIVE) {
            throw new TransactionStateError(
                `Transaction is ${this.state}`
            );
        }
    }

    getAccount(id) {
        this.ensureActive();

        const account = this.accounts.get(id);

        if (!account) {
            throw new ConstraintViolation("Account not found");
        }

        return account;
    }

    transfer(sourceId, destinationId, amount) {

        this.ensureActive();

        if (sourceId === destinationId) {
            throw new ConstraintViolation(
                "Accounts must be different"
            );
        }

        if (!Number.isFinite(amount) || amount <= 0) {
            throw new ConstraintViolation(
                "Amount must be positive"
            );
        }

        const source = this.getAccount(sourceId);
        const destination = this.getAccount(destinationId);

        if (source.balance < amount) {
            throw new ConstraintViolation("Insufficient funds");
        }

        this.accounts.set(sourceId, Object.freeze({
            ...source,
            balance: source.balance - amount
        }));

        this.changes.push({
            type: "DEBIT",
            accountId: sourceId,
            amount
        });

        this.accounts.set(destinationId, Object.freeze({
            ...destination,
            balance: destination.balance + amount
        }));

        this.changes.push({
            type: "CREDIT",
            accountId: destinationId,
            amount
        });

        this.ledger.push({
            transactionId: crypto.randomUUID(),
            sourceId,
            destinationId,
            amount,
            status: "COMPLETED"
        });
    }

    commit() {

        this.ensureActive();

        const database = this.database;

        // Compare-and-swap prevents lost updates from stale snapshots.
        if (database.version !== this.snapshot.version) {
            this.state = TransactionState.ROLLED_BACK;

            throw new SerializationConflict(
                "Database changed after transaction snapshot"
            );
        }

        database.accounts = new Map(this.accounts);
        database.ledger = [...this.ledger];
        database.version++;

        this.state = TransactionState.COMMITTED;

        database.emit("committed", {
            version: database.version,
            changes: this.changes.length
        });
    }

    rollback() {

        this.ensureActive();

        this.state = TransactionState.ROLLED_BACK;
        this.changes.length = 0;

        this.database.emit("rolledBack", this.database.name);
    }
}

// ============================================================
// 4. FIXTURE FACTORY
// ============================================================

class FixtureFactory {

    static accounts() {
        return [
            { id: 1, owner: "Alice", balance: 1000 },
            { id: 2, owner: "Bob", balance: 500 },
            { id: 3, owner: "Charlie", balance: 250 }
        ];
    }

    static createDatabase(name = "test_database") {

        const database = new TestDatabase(name);

        database.seed(this.accounts());

        return database;
    }
}

// ============================================================
// 5. TEST EXECUTION
// ============================================================

class TestRunner extends EventEmitter {

    constructor() {
        super();
        this.results = [];
    }

    async test(name, callback) {

        const start = performance.now();

        try {
            await callback();

            const result = {
                name,
                status: "PASS",
                duration: performance.now() - start
            };

            this.results.push(result);
            this.emit("testPassed", result);

        } catch (error) {

            const result = {
                name,
                status: "FAIL",
                duration: performance.now() - start,
                error: error.message
            };

            this.results.push(result);
            this.emit("testFailed", result);
        }
    }

    report() {

        const passed = this.results.filter(
            result => result.status === "PASS"
        ).length;

        const failed = this.results.length - passed;

        console.table(this.results);

        console.log({
            total: this.results.length,
            passed,
            failed
        });

        return failed === 0;
    }
}

// ============================================================
// 6. TEST CASES
// ============================================================

async function main() {

    const runner = new TestRunner();

    runner.on("testFailed", result => {
        console.error("Test failure:", result.name, result.error);
    });

    runner.on("testPassed", result => {
        console.log("Passed:", result.name);
    });

    await runner.test("Independent database isolation", async () => {

        const first = FixtureFactory.createDatabase("first");
        const second = FixtureFactory.createDatabase("second");

        const transaction = first.beginTransaction();

        transaction.transfer(1, 2, 100);
        transaction.commit();

        assert.equal(first.accounts.get(1).balance, 900);
        assert.equal(second.accounts.get(1).balance, 1000);
    });

    await runner.test("Atomic transfer", async () => {

        const database = FixtureFactory.createDatabase();

        const transaction = database.beginTransaction();

        transaction.transfer(1, 2, 200);
        transaction.commit();

        assert.equal(database.accounts.get(1).balance, 800);
        assert.equal(database.accounts.get(2).balance, 700);

        assert.equal(database.ledger.length, 1);
    });

    await runner.test("Rollback after failure", async () => {

        const database = FixtureFactory.createDatabase();

        const originalVersion = database.version;

        const transaction = database.beginTransaction();

        transaction.transfer(1, 2, 100);

        transaction.rollback();

        assert.equal(database.accounts.get(1).balance, 1000);
        assert.equal(database.accounts.get(2).balance, 500);
        assert.equal(database.ledger.length, 0);
        assert.equal(database.version, originalVersion);
    });

    await runner.test("Constraint enforcement", async () => {

        const database = FixtureFactory.createDatabase();
        const transaction = database.beginTransaction();

        assert.throws(
            () => transaction.transfer(1, 2, -10),
            ConstraintViolation
        );

        assert.throws(
            () => transaction.transfer(1, 99, 10),
            ConstraintViolation
        );

        assert.throws(
            () => transaction.transfer(1, 1, 10),
            ConstraintViolation
        );

        transaction.rollback();
    });

    await runner.test("Insufficient funds", async () => {

        const database = FixtureFactory.createDatabase();
        const transaction = database.beginTransaction();

        assert.throws(
            () => transaction.transfer(2, 1, 10000),
            /Insufficient funds/
        );

        transaction.rollback();
    });

    await runner.test("Optimistic concurrency conflict", async () => {

        const database = FixtureFactory.createDatabase();

        const first = database.beginTransaction();
        const second = database.beginTransaction();

        first.transfer(1, 2, 100);
        second.transfer(1, 3, 100);

        first.commit();

        assert.throws(
            () => second.commit(),
            SerializationConflict
        );

        assert.equal(database.accounts.get(1).balance, 900);
        assert.equal(database.accounts.get(3).balance, 250);
    });

    await runner.test("Transaction state enforcement", async () => {

        const database = FixtureFactory.createDatabase();
        const transaction = database.beginTransaction();

        transaction.commit();

        assert.throws(
            () => transaction.transfer(1, 2, 10),
            TransactionStateError
        );
    });

    await runner.test("Fixture reset", async () => {

        const database = FixtureFactory.createDatabase();

        const transaction = database.beginTransaction();

        transaction.transfer(1, 2, 100);
        transaction.commit();

        database.reset(FixtureFactory.accounts());

        assert.equal(database.accounts.get(1).balance, 1000);
        assert.equal(database.ledger.length, 0);
    });

    const success = runner.report();

    if (!success) {
        process.exitCode = 1;
    }
}

main().catch(error => {
    console.error("Test execution failed:", error);
    process.exitCode = 1;
});
