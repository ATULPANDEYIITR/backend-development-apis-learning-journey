# Database Testing Laboratory

## 1. Database Testing Fundamentals

Database testing verifies that a database and its dependent application logic behave correctly under valid, invalid, concurrent, and failure conditions.

The implementations examine four connected areas:

1. Test databases
2. Transactions
3. Test fixtures
4. Database isolation

These areas address different testing requirements.

| Area | Primary responsibility |
|---|---|
| Test databases | Provide a controlled environment for execution |
| Transactions | Guarantee atomicity and controlled persistence |
| Fixtures | Establish repeatable starting data |
| Isolation | Prevent unwanted interference between operations |

Database testing covers more than checking whether SQL statements execute. It also evaluates data integrity, transaction boundaries, consistency, concurrency, and recovery.

## 2. Test Databases

A test database is an environment dedicated to executing tests without affecting production records.

### Database separation

The implementations demonstrate independent database instances.

For example:

| Database | Initial Alice balance |
|---|---:|
| Database A | 1,000 |
| Database B | 1,000 |

A transaction changes Alice's balance in Database A.

Database B must retain its original balance.

This verifies environment separation.

### Types of test databases

| Type | Characteristics | Typical use |
|---|---|---|
| In-memory | Exists primarily in memory | Fast unit tests |
| Temporary | Created for a test execution | Integration tests |
| Persistent test database | Stored on disk | Recovery and persistence tests |
| Containerized database | Runs in an isolated container | Database-specific integration tests |
| Dedicated test schema | Separates test objects inside a database | Controlled relational testing |

An in-memory database is useful for rapid testing, but it does not automatically reproduce the behavior of a production database.

SQLite and PostgreSQL differ in locking, data types, transaction behavior, and concurrency management.

Tests involving production-specific SQL should therefore execute against the same database engine used in production.

## 3. Database Fixtures

Fixtures establish the database state required before a test executes.

The standard fixture contains three accounts.

| Account | Owner | Initial balance |
|---|---|---:|
| 1 | Alice | 1,000 |
| 2 | Bob | 500 |
| 3 | Charlie | 250 |
| | Total | 1,750 |

### Fixture lifecycle

A typical fixture workflow is:

    Create test database
           |
           v
    Create database schema
           |
           v
    Insert fixture records
           |
           v
    Execute test
           |
           v
    Verify expected results
           |
           v
    Roll back or clean up
           |
           v
    Release test database

Fixtures must be deterministic.

A deterministic fixture produces the same starting conditions whenever the test is executed.

This makes failures easier to reproduce.

### Fixture design principles

- Use predictable identifiers where possible.
- Avoid unnecessary dependencies between tests.
- Establish required relationships through valid foreign keys.
- Keep fixture data small enough for efficient execution.
- Separate valid records from deliberately invalid test inputs.
- Restore the original database state after execution.
- Avoid shared mutable fixtures when tests execute concurrently.

The Python, JavaScript, C++, and Java implementations provide fixture factories or fixture services.

The PostgreSQL implementation provides a reusable `create_standard_fixtures()` function and a fixture registry.

## 4. Database Transactions

A transaction represents a group of database operations that must satisfy defined consistency requirements.

The primary transaction properties are ACID.

| Property | Meaning | Testing objective |
|---|---|---|
| Atomicity | All operations succeed or none persist | Verify rollback |
| Consistency | Constraints remain satisfied | Verify database integrity |
| Isolation | Concurrent transactions do not produce unacceptable interference | Verify concurrency behavior |
| Durability | Committed changes survive failures according to database guarantees | Verify persistence and recovery |

### Successful transaction

The laboratory implements a transfer from Alice to Bob.

Initial state:

| Account | Balance |
|---|---:|
| Alice | 1,000 |
| Bob | 500 |

Transfer amount: 100.

Expected committed state:

| Account | Balance |
|---|---:|
| Alice | 900 |
| Bob | 600 |

The total remains 1,500.

The corresponding transaction includes:

1. Validate the transfer amount.
2. Verify both accounts.
3. Check available funds.
4. Debit the source.
5. Credit the destination.
6. Record the ledger entry.
7. Commit the transaction.

All database modifications must belong to the same transaction.

### Transaction rollback

Consider a failure after Alice has been debited but before Bob has been credited.

Without transaction protection, the database could contain an inconsistent financial state.

With rollback:

| Operation | Result |
|---|---|
| Debit Alice | Reverted |
| Credit Bob | Not persisted |
| Ledger insertion | Not persisted |
| Original balances | Restored |

The Python implementation uses SQLite transactions and exception handling.

The JavaScript, C++, and Java implementations use private transaction snapshots and controlled commit operations.

The PostgreSQL implementation uses actual database transactions and savepoints.

### Savepoints

A savepoint establishes an intermediate rollback boundary inside an existing transaction.

The PostgreSQL and Python implementations demonstrate this mechanism.

For example:

    BEGIN
       |
       v
    Update account A
       |
       v
    SAVEPOINT
       |
       v
    Update account B
       |
       v
    ROLLBACK TO SAVEPOINT
       |
       v
    Account A update remains
    Account B update is reverted
       |
       v
    COMMIT or ROLLBACK

Savepoints are useful when a test needs to verify multiple intermediate states without recreating the entire database.

## 5. Database Isolation

Database isolation controls how concurrent transactions interact.

A database may allow multiple transactions to execute simultaneously.

Isolation determines which changes one transaction can observe from another.

### Standard isolation levels

| Isolation level | Important behavior |
|---|---|
| Read Uncommitted | Allows dirty reads in database systems that implement them |
| Read Committed | Prevents dirty reads |
| Repeatable Read | Maintains a stable transaction-level view according to database-specific semantics |
| Serializable | Provides behavior equivalent to a serial execution of concurrent transactions |

PostgreSQL treats Read Uncommitted as Read Committed.

Its Repeatable Read implementation uses snapshot isolation and prevents more anomalies than the minimum SQL standard requirements.

### Common concurrency anomalies

**Dirty read**

A transaction reads changes that another transaction has not committed.

If the other transaction rolls back, the first transaction has observed data that never became committed.

**Non-repeatable read**

A transaction reads a row twice and obtains different committed values because another transaction modified the row.

**Phantom read**

A repeated query returns a different set of matching rows because another transaction inserted or deleted qualifying records.

**Lost update**

Two transactions update the same logical data using stale values, and one update overwrites the other.

**Serialization anomaly**

Concurrent operations produce a result that cannot be explained by any valid serial ordering.

### Optimistic concurrency control

The JavaScript, C++, and Java implementations use a version-based optimistic concurrency model.

A transaction captures the current database version.

At commit time:

- If the version is unchanged, the transaction may commit.
- If the version has changed, the transaction is rejected.
- A rejected transaction cannot overwrite newer database state.

Example:

| Transaction | Initial version | Operation |
|---|---:|---|
| T1 | 1 | Alice transfers 100 to Bob |
| T2 | 1 | Alice transfers 100 to Charlie |
| T1 commit | 1 | Successful |
| T2 commit | 1 | Rejected |

The second transaction must be retried using a fresh snapshot if the application permits retry.

This is a simplified optimistic concurrency implementation. It is not a complete replacement for database-engine isolation or locking.

## 6. Test Categories

Database testing includes several distinct forms of verification.

### Unit testing

Tests a small database-related component independently.

Examples:

- Account validation
- Balance calculations
- Transfer amount validation
- Transaction state validation

The Python `unittest` framework demonstrates automated unit testing.

### Integration testing

Verifies interactions between database operations and application services.

Examples:

- Account updates and ledger insertion
- Foreign-key enforcement
- Commit and rollback
- Database initialization
- Fixture restoration

### Constraint testing

Checks whether the database rejects invalid data.

Examples:

- Negative account balance
- Duplicate account owner
- Invalid foreign key
- Non-positive transfer amount
- Invalid transaction status

Database constraints are important because application-level validation alone cannot guarantee data integrity.

### Persistence testing

Checks whether committed records survive closing and reopening a database connection.

The Python persistent database example uses a temporary SQLite file.

### Concurrency testing

Evaluates how simultaneous transactions interact.

Examples:

- Concurrent account updates
- Stale transaction rejection
- Lock contention
- Deadlock handling
- Serialization failures

The in-memory implementations model optimistic conflicts. Real concurrency testing requires multiple database connections and concurrent transactions against an actual database server.

## 7. Python Implementation

The Python implementation uses the standard library.

### Main components

| Component | Responsibility |
|---|---|
| `DatabaseFactory` | Creates independent SQLite databases |
| `SchemaManager` | Creates relational structures |
| `AccountFixtures` | Initializes and resets test records |
| `TransactionManager` | Manages transaction boundaries |
| `BankingService` | Executes validated transfers |
| `IsolationDemonstrator` | Checks database separation |
| `TransactionTests` | Executes automated test cases |
| `PersistentDatabaseTests` | Verifies disk persistence |
| `ReportingRunner` | Reports test execution results |

### Important mechanisms

**SQLite connection isolation**

Every in-memory connection receives a separate database.

The factory enables foreign-key enforcement explicitly.

**Transaction management**

The transaction manager uses `BEGIN IMMEDIATE` to acquire the SQLite write transaction before modifying records.

This avoids silently beginning a deferred write transaction after application-level checks.

**Parameterized SQL**

The implementation passes values through SQL parameters rather than constructing SQL statements through string concatenation.

This reduces SQL injection risk.

**Exception handling**

An exception during a transfer causes rollback.

The original account balances and ledger records are restored.

**Savepoints**

The savepoint test verifies intermediate rollback behavior.

### Execution

Run:

`python database_testing.py`

The test runner reports the number of executed tests, failures, errors, and total execution time.

## 8. JavaScript Implementation

The JavaScript implementation emphasizes event-driven execution and optimistic concurrency.

### Main components

| Component | Responsibility |
|---|---|
| `TestDatabase` | Stores database state |
| `DatabaseTransaction` | Maintains transaction snapshots |
| `FixtureFactory` | Creates deterministic fixtures |
| `TestRunner` | Executes asynchronous test cases |
| `EventEmitter` | Publishes test and transaction events |
| `SerializationConflict` | Represents a stale transaction |

### Event-driven testing

The test runner emits:

- `testPassed`
- `testFailed`

The database emits:

- `seeded`
- `committed`
- `rolledBack`

This separation makes it possible to attach logging, monitoring, and reporting without embedding those responsibilities into transaction operations.

### Optimistic concurrency

The database maintains a version counter.

Transactions capture the current version when created.

The commit operation compares the captured version against the current database version.

A mismatch produces a serialization conflict.

### Limitations

The JavaScript implementation is an in-memory transactional model rather than a real SQL database adapter.

It demonstrates application-level concurrency control and testing patterns.

Its commit operation is synchronous, so it does not reproduce real asynchronous database lock contention.

## 9. C++17 Implementation

The C++ implementation emphasizes explicit ownership, domain modeling, and transaction lifecycle management.

### Main components

| Component | Responsibility |
|---|---|
| `Database` | Owns account and ledger records |
| `Transaction` | Maintains a private transaction snapshot |
| `FixtureFactory` | Creates standard account fixtures |
| `TestRunner` | Executes test functions |
| `ConstraintViolation` | Represents invalid database operations |
| `SerializationConflict` | Represents stale transaction commits |

### Data structures

The implementation uses:

- `std::map` for account records.
- `std::vector` for ledger entries.
- `std::set` for duplicate-owner detection.
- `std::uint64_t` for database version tracking.

Account lookup through `std::map` takes logarithmic time.

Fixture validation uses a set to detect duplicate owners efficiently.

### Transaction lifecycle

A transaction moves through three states:

    ACTIVE
      |
      +------> COMMITTED
      |
      +------> ROLLED_BACK

A committed or rolled-back transaction cannot accept additional modifications.

The implementation disables copying of transaction objects to prevent accidental duplication of transaction ownership.

### Limitations

The implementation uses an in-memory model.

It does not implement SQL parsing, disk persistence, database locking, or actual multithreaded isolation.

The version-based conflict mechanism is intended to demonstrate optimistic concurrency rather than replace a database transaction manager.

## 10. Java 17 Implementation

The Java implementation emphasizes enterprise service design and immutable domain objects.

### Main components

| Component | Responsibility |
|---|---|
| `Account` | Immutable account record |
| `LedgerEntry` | Immutable transaction record |
| `TestDatabase` | Database state and version management |
| `DatabaseTransaction` | Transaction lifecycle |
| `FixtureService` | Fixture creation |
| `TestRunner` | Automated execution and reporting |

### Java 17 features

**Records**

`Account`, `LedgerEntry`, and `TestResult` use Java records to represent structured data.

**Immutable account objects**

Account balances are changed by creating new account records.

This avoids modifying objects shared by different transaction snapshots.

**Collections**

`HashMap` stores account state, while `ArrayList` stores ledger entries.

**Streams**

Streams provide aggregate operations and fixture validation.

**Custom exceptions**

Distinct exception types represent constraint violations, transaction state errors, and serialization conflicts.

**AtomicLong**

The database uses an atomic version counter.

Database state transitions are also protected through synchronized methods.

### Enterprise considerations

The database commit operation validates the expected version before applying transaction state.

A stale transaction is rejected instead of overwriting committed data.

The implementation is a standalone domain simulation and does not use JDBC or a real database driver.

## 11. PostgreSQL Implementation

The PostgreSQL script provides the relational database perspective.

Unlike the other implementations, it uses actual PostgreSQL tables, constraints, transactions, and SQL execution.

### Database structure

The schema contains:

| Table | Purpose |
|---|---|
| `accounts` | Account information and balances |
| `ledger_entries` | Completed financial operations |
| `test_suites` | Test suite definitions |
| `test_runs` | Individual test executions |
| `test_cases` | Results for individual test cases |
| `fixture_definitions` | Reusable fixture descriptions |

### Referential integrity

The ledger table references the account table through foreign keys.

This prevents ledger records from referencing nonexistent accounts.

### Check constraints

The database enforces:

- Non-negative account balances
- Positive transaction amounts
- Valid account statuses
- Valid transaction statuses
- Different source and destination accounts
- Valid test execution states

### Indexes

Indexes support frequently used queries.

Examples include:

- Account lookup by source account
- Ledger lookup by destination account
- Recent transaction retrieval
- Test execution filtering
- Test result filtering

Index selection should be validated against actual query plans and workload characteristics.

### Stored function

`transfer_funds()` performs an atomic account transfer.

It:

1. Validates input.
2. Locks both account rows.
3. Checks account availability.
4. Checks sufficient funds.
5. Updates both balances.
6. Inserts a ledger record.
7. Returns the transaction identifier.

PostgreSQL automatically rolls back the function's changes when an uncaught error aborts the surrounding transaction.

### Reporting

The script includes:

- Account retrieval
- Ledger retrieval
- Balance aggregation
- Transaction aggregation
- Test execution reporting
- Failed test reporting
- Query execution plan inspection

### Savepoint testing

The SQL script demonstrates a savepoint-based rollback test.

The intermediate transfer is visible inside the current transaction but is removed when the transaction rolls back to the savepoint.

### Test result persistence

The test schema retains test suite and execution records after the business fixtures are removed.

This separates test evidence from temporary business data.

## 12. Cross-Language Comparison

| Capability | Python | JavaScript | C++17 | Java 17 | PostgreSQL |
|---|---|---|---|---|---|
| Independent databases | Yes | Yes | Yes | Yes | Schema-based |
| Fixtures | Yes | Yes | Yes | Yes | Yes |
| Transaction commit | Yes | Simulated | Simulated | Simulated | Native |
| Rollback | Yes | Simulated | Simulated | Simulated | Native |
| Savepoints | Yes | No | No | No | Yes |
| Concurrency model | SQLite locking | Optimistic versioning | Optimistic versioning | Optimistic versioning | MVCC and locks |
| Constraints | Native SQL | Application validation | Application validation | Application validation | Native SQL |
| Persistence | SQLite file | In-memory | In-memory | In-memory | Native |
| Automated tests | unittest | Custom runner | Custom runner | Custom runner | SQL assertions |

The implementations deliberately use different engineering approaches.

Python demonstrates real database interaction with a lightweight relational engine.

JavaScript demonstrates asynchronous test orchestration and event-driven reporting.

C++ emphasizes explicit transaction state and efficient data structures.

Java emphasizes enterprise-oriented domain modeling.

PostgreSQL demonstrates actual relational constraints, transactional execution, and database-side validation.

## 13. Failure Conditions and Edge Cases

Database tests should include both successful and unsuccessful execution paths.

| Scenario | Expected behavior |
|---|---|
| Negative transfer amount | Reject |
| Zero transfer amount | Reject |
| Insufficient funds | Reject |
| Missing source account | Reject |
| Missing destination account | Reject |
| Same source and destination | Reject |
| Duplicate account identifier | Reject |
| Duplicate owner | Reject |
| Negative balance | Reject |
| Foreign-key violation | Reject |
| Failure during transfer | Roll back |
| Stale transaction snapshot | Reject or retry |
| Repeated commit | Reject |
| Modification after rollback | Reject |
| Database fixture contamination | Detect and reset |

A successful test suite must verify both the expected result and the absence of unintended side effects.

For example, testing a failed transfer requires verifying that:

- The source balance remains unchanged.
- The destination balance remains unchanged.
- No completed ledger record exists.
- The database remains consistent.

## 14. Performance Considerations

Database testing can become expensive when fixtures, schema initialization, and database cleanup are repeated unnecessarily.

Important performance factors include:

**Fixture volume**

Large fixtures increase setup and teardown time.

Use the smallest dataset that reproduces the required behavior.

**Index overhead**

Indexes accelerate selected retrieval operations but increase write and maintenance costs.

Create indexes based on actual query patterns.

**Transaction duration**

Long-running transactions can retain locks or old snapshots and interfere with other database operations.

Keep transaction boundaries as short as practical.

**Test parallelism**

Parallel execution improves throughput, but shared databases can introduce data collisions.

Use separate databases, schemas, or uniquely identified test records.

**Connection management**

Connection creation and destruction can be expensive.

Connection pooling can improve throughput in integration environments, provided connections are cleaned up correctly.

**Query plans**

Use PostgreSQL `EXPLAIN` and, when appropriate, `EXPLAIN ANALYZE` to investigate query execution.

`EXPLAIN ANALYZE` actually executes the query, so it must be used carefully with data-modifying statements.

## 15. Security Considerations

Database test environments must follow security controls.

- Never use production credentials in test scripts.
- Avoid copying personally identifiable information into test fixtures.
- Use parameterized SQL.
- Restrict test database privileges.
- Avoid exposing database connection strings in test logs.
- Prevent test scripts from targeting production databases.
- Remove temporary credentials after test execution.
- Protect persistent test reports from unauthorized access.
- Use controlled test datasets instead of unrestricted production exports.

A dedicated test database should have independent credentials and permissions.

## 16. Practical Database Testing Workflow

A reliable database testing process can be represented as follows:

    Test configuration
           |
           v
    Create isolated database
           |
           v
    Initialize schema
           |
           v
    Load fixtures
           |
           v
    Execute test cases
           |
           v
    Validate database state
           |
           v
    Verify constraints
           |
           v
    Test rollback and isolation
           |
           v
    Record execution results
           |
           v
    Clean business test data
           |
           v
    Preserve test report

This process supports repeatability and helps prevent one test from changing the conditions required by another.

## 17. Limitations and Interpretation

The five implementations do not represent five equivalent database engines.

Their behavior must be interpreted according to their actual execution models.

| Implementation | Important limitation |
|---|---|
| Python | SQLite does not reproduce all PostgreSQL behavior |
| JavaScript | Uses an in-memory transaction model, not a SQL engine |
| C++17 | Uses an in-memory transaction model |
| Java 17 | Uses an in-memory enterprise domain model |
| PostgreSQL | Executes actual relational database operations |

The JavaScript, C++, and Java implementations demonstrate transaction semantics and optimistic concurrency. They do not provide full database-engine isolation.

The PostgreSQL script demonstrates actual row locking and database transactions, but its integration test suite does not replace a separate multi-session concurrency test.

A complete production database testing strategy should combine unit tests, integration tests, constraint tests, persistence tests, and concurrent execution tests against the target database engine.

## 18. Technical Learning Outcomes

The implementations establish practical distinctions between:

- A test database and a production database.
- A fixture and a permanent database record.
- A transaction and an individual SQL statement.
- Commit and rollback.
- A savepoint and a transaction boundary.
- Application validation and database constraints.
- Snapshot-based concurrency simulation and actual database isolation.
- Unit testing and integration testing.
- Database state and test execution evidence.
- Test cleanup and test result retention.

These distinctions are essential when designing reliable database-backed applications and repeatable automated testing systems.
