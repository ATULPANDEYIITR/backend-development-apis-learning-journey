# Integration Testing: Service, Database and Queue Integration

## 1. Technical scope

Integration testing verifies whether independently developed software components work correctly when connected.

A component may pass its unit tests while failing when integrated with another component. Common causes include incompatible data formats, incorrect transaction boundaries, unavailable dependencies, communication failures, unexpected timing, and inconsistent error handling.

This implementation examines three integration boundaries:

| Integration category | Components | Main verification objective |
|---|---|---|
| Service integration | Order service and supporting services | Request handling, validation, service contracts and response behavior |
| Database integration | Application services and relational database | Persistence, transactions, constraints and data consistency |
| Queue integration | Publishers, message brokers and consumers | Delivery, retries, ordering, duplicate handling and processing |

The central scenario is an order-processing system.

A customer submits an order. The service validates the request, persists the order and an event, publishes the event, and allows a consumer to confirm the order.

## 2. Integration architecture

The system follows this processing sequence:

Customer Request
    |
    v
Order Service
    |
    v
Database Transaction
    |
    +----> Orders Table
    |
    +----> Transactional Outbox
                |
                v
          Event Publisher
                |
                v
           Message Queue
                |
                v
           Event Consumer
                |
                v
        Database Confirmation
                |
                v
          Confirmed Order

Each boundary has a separate testing responsibility.

The service must validate incoming data. The database must preserve consistency. The publisher must transfer committed events. The consumer must process events safely, including when delivery occurs more than once.

## 3. Service integration

Service integration testing examines communication and behavior between application services.

It verifies that one service can call another component using the expected request structure, response format, and error contract.

### 3.1 Service responsibilities

The order service performs the following operations:

- Validates the customer identifier or customer information.
- Rejects missing customer information.
- Rejects nonnumeric, zero, negative, and excessive amounts.
- Generates an order identifier.
- Creates an order in the pending state.
- Creates an associated order event.
- Persists both records through the repository.

The service does not independently publish a queue message before the database transaction commits.

This separation prevents a message from announcing an order that was never successfully persisted.

### 3.2 Service integration failure conditions

| Failure | Expected behavior |
|---|---|
| Missing customer | Reject request |
| Invalid amount | Reject request |
| Database unavailable | Return a controlled service failure |
| Duplicate order identifier | Reject conflicting persistence |
| Invalid event format | Reject or isolate the event |
| Downstream service unavailable | Apply an appropriate retry or failure policy |

### 3.3 Service contracts

A service contract defines the expected inputs, outputs, and failure behavior of an application boundary.

The implementations use explicit domain objects and validation rather than passing unstructured values between every component.

The Python implementation uses `OrderService` and `Database`.

The JavaScript implementation uses asynchronous service methods and event emission.

The C++ implementation uses explicit domain structures and exception-based failure reporting.

The Java implementation uses interfaces and immutable records to define application boundaries.

The PostgreSQL implementation represents service operations through database functions.

## 4. Database integration

Database integration testing verifies that application operations interact correctly with the actual persistence mechanism.

It is concerned with more than whether an SQL statement executes successfully.

Important properties include:

- Correct record insertion.
- Correct retrieval.
- Referential integrity.
- Transaction atomicity.
- Constraint enforcement.
- Duplicate prevention.
- Persistence across connections.
- Rollback after failure.

### 4.1 Transaction atomicity

The order creation operation requires two related database changes:

1. Insert the order.
2. Insert the corresponding outbox event.

Both operations must succeed or neither should remain committed.

The transaction follows:

BEGIN TRANSACTION
    |
    v
INSERT ORDER
    |
    v
INSERT OUTBOX EVENT
    |
    v
COMMIT

If either insertion fails:

ROLLBACK

This prevents inconsistent application state.

### 4.2 Transactional outbox pattern

The transactional outbox pattern solves a common problem in distributed applications.

A database transaction and an external message publication normally cannot participate in one ordinary atomic transaction.

Consider the following failure:

1. An order is successfully inserted.
2. The application attempts to publish an event.
3. The message broker becomes unavailable.
4. The application fails before notification.

The database contains an order, but downstream services have not received its event.

The outbox pattern addresses this problem by storing the event in the same transaction as the business record.

A separate publisher reads pending outbox records and transfers them to the message broker.

This separates business persistence from external message delivery.

### 4.3 Database constraints

The PostgreSQL implementation defines:

| Constraint | Purpose |
|---|---|
| Primary keys | Unique record identification |
| Foreign keys | Referential integrity |
| Unique email | Prevent duplicate customer registration |
| Positive amount | Reject invalid financial values |
| Status checks | Restrict records to valid states |
| Unique event identifiers | Prevent duplicate event records |
| Unique processed event identifiers | Enforce consumer idempotency |

Database constraints provide a final integrity boundary even when application validation is incomplete.

## 5. Queue integration

Queue integration testing verifies communication between message publishers and consumers.

A publisher places events into a queue. A consumer retrieves and processes those events.

The order-processing scenario uses an `ORDER_CREATED` event.

### 5.1 Message lifecycle

PENDING
    |
    v
PUBLISHED
    |
    v
READY
    |
    v
PROCESSING
    |
    +----> COMPLETED
    |
    +----> RETRY
    |
    +----> DEAD LETTER

The transactional outbox stores the original event. The queue stores the delivery representation. The consumer maintains processing records.

These are separate responsibilities and should not be represented by one status field.

### 5.2 Delivery guarantees

Message brokers commonly provide at-least-once delivery.

At-least-once delivery means that a message can be delivered more than once.

A consumer must therefore handle duplicate messages safely.

Exactly-once processing across independent database and broker systems cannot generally be assumed merely because a broker provides exactly-once features within its own scope.

The application must establish its own consistency guarantees.

### 5.3 Idempotency

An operation is idempotent when repeating the same operation does not produce additional unintended effects.

The implementations maintain a processed-event identifier.

Before applying a business operation, the consumer checks whether the event has already been processed.

The PostgreSQL implementation enforces this using a primary key on `processed_events.event_id`.

The Python implementation uses `INSERT ... ON CONFLICT DO NOTHING`.

The JavaScript implementation uses a `Set`.

The C++ implementation uses `std::set`.

The Java implementation uses a concurrent set.

### 5.4 Retry handling

A transient failure may disappear after a short period.

Examples include:

- Temporary database unavailability.
- Network interruptions.
- Broker interruptions.
- Temporary downstream service failures.

Retries should be bounded.

Repeated failures should eventually move the event to a dead-letter mechanism.

Exponential backoff reduces pressure on a failing dependency.

A typical delay calculation is:

\[
D_n = \min(D_{\max}, D_0 \times 2^n)
\]

Where:

- \(D_n\) is the retry delay.
- \(D_0\) is the initial delay.
- \(D_{\max}\) is the maximum delay.
- \(n\) is the retry number.

Retries should distinguish transient errors from permanent failures.

Invalid event formats and unsupported event types generally require investigation rather than unlimited retries.

## 6. Distinguishing the three integration boundaries

| Characteristic | Service integration | Database integration | Queue integration |
|---|---|---|---|
| Main interface | Service contract | SQL and repository contract | Message schema |
| Communication | Request and response | Database connection | Asynchronous delivery |
| State management | Application state | Persistent records | Message lifecycle |
| Main failure | Contract mismatch | Transaction or persistence failure | Delivery or processing failure |
| Consistency concern | Service behavior | Atomicity and integrity | Duplicate processing |
| Typical validation | Input and output | Constraints and queries | Schema and event identity |
| Recovery | Controlled service failure | Rollback and retry | Retry and dead-letter handling |

The three categories are related but cannot replace one another.

A successful service call does not prove that a database transaction is durable.

A successful database transaction does not prove that an event reaches its consumer.

A successful queue publication does not prove that the consumer applies the business operation correctly.

## 7. Python implementation

The Python program uses standard-library components.

| Component | Implementation |
|---|---|
| Test framework | `unittest` |
| Database | SQLite |
| Persistence adapter | `Database` |
| Business service | `OrderService` |
| Queue adapter | `MessageQueue` |
| Publisher | `OutboxDispatcher` |
| Consumer | `OrderConsumer` |

### Important implementation decisions

The database uses SQLite rather than a mocked database interface.

The test suite creates a temporary database file. This provides actual SQL execution, constraints, commits, rollbacks, and persistence.

The `transaction()` context manager manages connection lifecycle and transaction boundaries.

The `OutboxDispatcher` transfers pending events to the queue.

The `OrderConsumer` uses the processed-event table to prevent duplicate processing.

### Execution

Save the source as `integration_testing.py`.

Run:

`python integration_testing.py`

The script executes eight integration tests.

The test suite covers:

- Complete order processing.
- Database persistence.
- Queue failure.
- Queue recovery.
- Duplicate message processing.
- Invalid input.
- Database transaction rollback.
- Empty queue behavior.

## 8. JavaScript implementation

The JavaScript program provides an event-driven perspective.

It uses Node.js standard-library capabilities:

| Component | Implementation |
|---|---|
| Assertions | `node:assert/strict` |
| Event handling | `node:events` |
| Identifier generation | `node:crypto` |
| Database adapter | `DatabaseAdapter` |
| Message broker | `MessageBroker` |
| Business service | `OrderService` |
| Publisher | `OutboxPublisher` |
| Worker | `OrderWorker` |

### Event-driven behavior

The message broker extends `EventEmitter`.

It emits a `published` event whenever a message is successfully published.

The worker consumes messages asynchronously.

The database adapter uses copy-on-write state for its transaction demonstration.

This adapter is an executable test double, not a durable relational database.

The implementation focuses on asynchronous coordination, event handling, failure propagation, retry behavior, and consumer idempotency.

### Execution

Save the source as `integration-testing.js`.

Run:

`node integration-testing.js`

The script uses no npm dependencies.

## 9. C++17 implementation

The C++ program models integration testing through explicit domain types and component boundaries.

| Component | Responsibility |
|---|---|
| `Database` | Persistence and transaction simulation |
| `MessageQueue` | Message delivery |
| `OrderService` | Business validation and order creation |
| `OutboxPublisher` | Event publication |
| `OrderWorker` | Message consumption |

The program uses:

- `std::map` for record storage.
- `std::set` for idempotency.
- `std::queue` for message delivery.
- `std::optional` for potentially missing records.
- Templates for transaction execution.
- Exceptions for dependency failures.

The transaction implementation copies existing state and restores it when an operation fails.

This demonstrates rollback semantics, although it is not a substitute for a transactional database.

### Execution

Save the source as `integration_testing.cpp`.

Compile:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic integration_testing.cpp -o integration_testing`

Run:

`./integration_testing`

The program validates complete processing, rollback, queue outage, idempotency, input validation, database unavailability, and empty queue handling.

## 10. Java 17 implementation

The Java program uses an enterprise-oriented architecture.

Its principal design elements are:

- Interfaces for repository and broker contracts.
- Records for immutable domain objects.
- Enums for lifecycle states.
- Service classes for business operations.
- Concurrent collections for repository state.
- Custom exceptions for integration failures.
- An atomic sequence for generating order identifiers.
- Explicit consumer retry limits.

The `OrderRepository` interface separates application behavior from persistence implementation.

The `MessageBroker` interface separates publishing and consumption from broker-specific implementation.

The in-memory adapters provide executable integration scenarios without requiring third-party libraries.

The repository implementation synchronizes related state changes to model transaction boundaries.

For a production deployment, the repository contract can be implemented using JDBC and a relational database, while the broker contract can be implemented using a durable message broker.

### Execution

Save the source as `Main.java`.

Compile:

`javac Main.java`

Run:

`java -ea Main`

The assertion flag enables Java assertions.

## 11. PostgreSQL implementation

The SQL script uses a dedicated `integration_lab` schema.

Its relational model includes:

| Table | Purpose |
|---|---|
| `customers` | Customer records |
| `orders` | Business transactions |
| `outbox_events` | Events awaiting publication |
| `queue_messages` | Message delivery records |
| `processed_events` | Idempotency records |
| `dead_letter_messages` | Failed message records |
| `integration_runs` | Test execution history |

### Database functions

`create_order()` creates an order and its associated event.

`publish_outbox_events()` transfers pending outbox events into queue storage.

`consume_next_message()` processes a queue message, updates order state, and records successful processing.

### Concurrency considerations

The publisher and consumer use `FOR UPDATE SKIP LOCKED`.

This allows multiple workers to process separate eligible records without waiting for rows already locked by another worker.

The indexes on pending outbox records and ready queue messages support frequently executed retrieval operations.

### Transaction behavior

The SQL script wraps its schema creation, sample data, and test execution in a transaction.

A failed assertion or unexpected SQL exception aborts the transaction.

The transaction can therefore be rolled back instead of leaving a partially initialized test environment.

### Execution

Save the source as `integration_testing.sql`.

Execute:

`psql -d your_database -v ON_ERROR_STOP=1 -f integration_testing.sql`

The PostgreSQL server must support the required SQL features and the `pgcrypto` extension for UUID generation through `gen_random_uuid()`.

If the function is unavailable, enable the extension using an appropriately authorized database account.

## 12. Integration test strategy

A useful integration test suite should examine successful behavior and failure behavior.

| Test scenario | Expected result |
|---|---|
| Valid order creation | Order persisted |
| Invalid customer | Request rejected |
| Negative amount | Request rejected |
| Database outage | Controlled database failure |
| Database constraint violation | Transaction rolled back |
| Successful publication | Event delivered |
| Broker outage | Outbox record remains pending |
| Consumer success | Order confirmed |
| Duplicate event | No repeated business effect |
| Unsupported event | Event rejected or isolated |
| Repeated processing failure | Dead-letter handling |
| Empty queue | No processing operation |

The integration test suite should also verify the relationship between database state and message state.

For example, an order must not be confirmed before the consumer successfully processes its event.

## 13. Test doubles and real infrastructure

The implementations use different levels of infrastructure realism.

| Implementation | Database | Queue | Testing characteristics |
|---|---|---|---|
| Python | Actual SQLite | In-memory | Real SQL persistence and simulated delivery |
| JavaScript | In-memory adapter | In-memory event broker | Asynchronous application integration |
| C++17 | In-memory transaction model | In-memory queue | State transitions and failure handling |
| Java 17 | Repository adapter | Broker adapter | Enterprise component contracts |
| PostgreSQL | Actual PostgreSQL schema | Relational queue simulation | Database constraints, transactions and SQL processing |

An in-memory queue does not establish that a production broker behaves correctly.

Similarly, an in-memory repository does not verify connection pooling, SQL dialect compatibility, isolation levels, or database-specific locking.

A production integration test environment should replace adapters with the actual infrastructure components whenever those components are the subject of the test.

## 14. Security and reliability considerations

### Database security

- Use parameterized SQL statements.
- Apply least-privilege database permissions.
- Validate externally supplied data.
- Avoid exposing database credentials in logs.
- Apply appropriate transaction isolation.
- Enforce referential integrity.
- Protect sensitive customer information.

### Queue security

- Authenticate publishers and consumers.
- Authorize access to individual topics or queues.
- Validate event schemas.
- Protect messages in transit.
- Restrict dead-letter queue access.
- Avoid placing unnecessary sensitive information in event payloads.

### Service security

- Validate incoming requests.
- Apply authentication and authorization.
- Enforce request size limits.
- Apply timeouts to external calls.
- Avoid exposing internal exceptions to external clients.
- Use correlation identifiers for tracing.

### Operational reliability

Production deployments should include:

- Structured logs.
- Distributed tracing.
- Dependency health checks.
- Queue depth monitoring.
- Retry metrics.
- Dead-letter monitoring.
- Database connection monitoring.
- Processing latency measurements.
- Alerting for repeated integration failures.

## 15. Performance considerations

Integration testing can expose bottlenecks that isolated unit tests cannot detect.

Important measurements include:

| Metric | Interpretation |
|---|---|
| Service latency | Time required for a service operation |
| Database query latency | Time spent executing database operations |
| Transaction duration | Time between transaction start and completion |
| Queue publication latency | Time required to publish an event |
| Queue consumption latency | Time required to retrieve an event |
| Processing latency | Time required to complete event handling |
| Retry rate | Frequency of unsuccessful processing attempts |
| Dead-letter rate | Frequency of permanently failed messages |

Batch processing can improve throughput, but large batches increase transaction duration and may increase lock contention.

Indexes should support actual access patterns rather than being added indiscriminately.

Connection pooling reduces repeated connection establishment costs.

Queue consumers should use bounded concurrency to avoid overwhelming the database.

## 16. Limitations

The five implementations have deliberately different levels of infrastructure realism.

The Python program provides real SQLite persistence but uses a simulated queue.

The JavaScript, C++17, and Java 17 programs use in-memory adapters to demonstrate component coordination without external dependencies.

The PostgreSQL implementation provides relational persistence and a database-backed queue simulation. It does not connect to an external message broker.

None of the in-memory adapters establishes production-level distributed transaction guarantees.

A production system must also consider:

- Broker acknowledgement semantics.
- Consumer crash recovery.
- Message visibility timeouts.
- Concurrent consumer behavior.
- Schema evolution.
- Database isolation.
- Network partitions.
- Connection exhaustion.
- Event ordering.
- Outbox cleanup and retention.

These limitations are important when interpreting integration test results. Passing a simulated integration test establishes the correctness of the modeled behavior, not the operational correctness of an entire distributed deployment.

## 17. Expected engineering outcomes

The implementations establish distinct verification responsibilities:

| Verification area | Required evidence |
|---|---|
| Service integration | Correct request handling and component contracts |
| Database integration | Correct persistence, constraints and rollback |
| Queue integration | Correct publication and consumption |
| Event consistency | Reliable relationship between business records and events |
| Idempotency | Duplicate delivery does not repeat business effects |
| Failure recovery | Temporary failures do not silently lose committed work |
| End-to-end behavior | An accepted order reaches the confirmed state through the integrated workflow |

A reliable integration test must verify both the result of an operation and the state of every relevant component after that operation.
