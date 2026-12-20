# Day 119: Capstone - Production Backend Platform

## 1. Project overview

This capstone combines backend concepts from the 120-day journey into one order-platform domain. It covers role-based access, product data, inventory reservation, order creation, idempotency, caching, transactional outbox events, payment state, and dependency health.

The four programs are executable domain simulations. They use in-memory collections so the business rules are visible without requiring external services. The PostgreSQL file provides the relational schema and an example transaction pattern for safe stock reservation and outbox creation.

## 2. Problem statement

An order API must do more than insert a row. It must authenticate and authorize the caller, validate the request, prevent duplicate orders during retries, reserve stock safely under concurrency, persist an order, publish downstream events reliably, and expose meaningful health information.

A production platform also needs external API contracts, database migrations, background workers, observability, automated tests, containerization, and deployment controls.

## 3. Architecture

~~~text
Client
  |
  v
API Gateway / FastAPI
  |
  +--> Authentication and RBAC
  |
  +--> Order Service
         |
         +--> PostgreSQL
         |      +-- users / roles
         |      +-- products / inventory
         |      +-- orders / order_items
         |      +-- idempotency_records
         |      +-- outbox_events
         |
         +--> Redis cache
         |
         +--> Outbox publisher --> Kafka / message broker
                                    |
                                    +--> Notification worker
                                    +--> fulfilment worker
                                    +--> analytics consumer
  |
  +--> Health and readiness endpoints
  +--> Metrics, logs, and traces
~~~

## 4. Core workflow

1. Validate the caller role and request fields.
2. Look up the idempotency key. Return the prior result for a matching replay.
3. Validate the product and stock availability.
4. Reserve stock and create the order in one database transaction.
5. Store the idempotency result and an outbox event in that transaction.
6. A separate worker publishes pending outbox events and marks them after broker acknowledgment.
7. Consumers process events idempotently and update their own state.

The code examples show the domain flow in one process. The SQL illustrates the database transaction pattern. The application must bind its request hash and idempotency result to the transaction rather than treating the sample statement as a complete API implementation.

## 5. Important engineering concepts

### Authentication and authorization

Authentication establishes who is making the request. Authorization determines whether that identity can perform the operation. The example checks a customer or admin role. A real API should validate signed tokens, enforce resource ownership, and apply least privilege.

### Idempotency

A retry may occur after the server completed an operation but the client did not receive the response. An idempotency key lets the server return the existing result instead of creating another order. Bind the key to a canonical request hash and caller identity. Reject key reuse with a different request body.

### Inventory concurrency

A read-then-write sequence can oversell stock when two requests observe the same available quantity. Use a conditional database update, row lock, or another concurrency-safe reservation mechanism. Keep the stock change and order creation in the same transaction.

### Transactional outbox

Updating a database and publishing a message are two separate writes. If the process crashes between them, one side may succeed while the other does not. The outbox stores the event in the same database transaction as the business change. A worker publishes pending rows and records acknowledgments. Consumers must still handle duplicate delivery.

### Caching

The product-view method demonstrates a cache path and invalidation after stock changes. A production cache needs TTL, bounded size, stampede protection, and consistency rules. Do not cache sensitive user-specific results without correct authorization isolation.

### Payments

The schema has a payment state machine. A real payment integration must use provider idempotency, immutable financial records, verified webhooks, reconciliation, and compensation/refund flows. Do not interpret an HTTP timeout as proof that a charge failed.

### Health and readiness

Liveness asks whether the process should be restarted. Readiness asks whether it should receive traffic. Dependency checks should be bounded by timeouts and should not make every transient optional dependency failure take down the entire service.

## 6. File guide

| File | Purpose |
|---|---|
| day_119_capstone_production_backend_platform.py | Role validation, idempotent order creation, stock reservation, outbox publishing, cache, and health. |
| day_119_capstone_production_backend_platform.js | Equivalent Node.js domain simulation. |
| day_119_capstone_production_backend_platform.cpp | C++17 order workflow with explicit validation and error handling. |
| day_119_capstone_production_backend_platform.java | Java 17 order workflow, idempotency map, and outbox model. |
| day_119_capstone_production_backend_platform.sql | PostgreSQL tables, constraints, transactional stock reservation, outbox, and indexes. |
| README.md | Capstone architecture, business workflow, reliability controls, and extension plan. |

## 7. Run the programming examples

~~~bash
python day_119_capstone_production_backend_platform.py
node day_119_capstone_production_backend_platform.js
g++ -std=c++17 -Wall -Wextra -pedantic day_119_capstone_production_backend_platform.cpp -o day119
./day119
javac day_119_capstone_production_backend_platform.java
java Day119CapstoneProductionBackendPlatform
~~~

The examples create one order, replay the same idempotency key, verify that stock was reserved only once, publish the pending outbox event, and reject an unauthorized guest role.

## 8. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_119_capstone_production_backend_platform.sql
~~~

The script creates a backend_capstone schema, core commerce tables, constraints, and indexes. It uses a conditional inventory update before inserting the order and outbox event. The user table uses CITEXT; enable the PostgreSQL citext extension before execution:

~~~sql
CREATE EXTENSION IF NOT EXISTS citext;
~~~

## 9. Testing strategy

Add unit tests for validation and state transitions. Add integration tests for PostgreSQL transactions and rollback. Test concurrent reservations against the same SKU. Test duplicate idempotency keys, key reuse with a changed payload, outbox retries, duplicate message delivery, and consumer restarts.

Test the API contract independently from internal database models. Use dependency overrides or test containers for database, cache, and broker integration.

## 10. Deployment and operations

Containerize the API and workers separately. Run database migrations as a controlled deployment step. Use CI to lint, type-check, test, build images, and scan dependencies. Inject secrets through a secret manager. Use rolling deployment and readiness checks.

Monitor request latency, error rate, stock-reservation conflicts, idempotency replays, database pool usage, pending outbox age, broker delivery failures, cache hit ratio, and payment reconciliation lag. Propagate trace context through API calls and message headers.

## 11. Practical exercises

1. Add a FastAPI layer with POST /v1/orders and GET /v1/orders/{order_id}.
2. Replace in-memory state with SQLAlchemy and PostgreSQL transactions.
3. Implement Redis cache-aside with a bounded TTL.
4. Add a Kafka outbox publisher and an idempotent consumer.
5. Implement payment authorization and a compensation workflow.
6. Add WebSocket or Server-Sent Events for order status updates.
7. Add contract tests, integration tests, Docker Compose, and a GitHub Actions workflow.
8. Add OpenTelemetry instrumentation and Prometheus metrics.

## 12. Learning outcome

After completing this capstone, you should understand how API security, idempotency, transaction safety, caching, asynchronous event delivery, observability, testing, and deployment controls fit together in a production-oriented backend platform.
