# Day 108: Microservices Architecture

## 1. Project overview

This day studies how a backend is decomposed into independently owned services. The example is an online commerce platform with Identity, Catalog, Inventory, and Orders services.

The six deliverables provide four independent executable simulations, a PostgreSQL registry and dependency model, and this implementation guide. All programs use standard language features; no running Docker cluster or FastAPI server is required for the local exercises.

## 2. Problem statement

A growing backend can become difficult to change when unrelated business capabilities share one deployment unit and one tightly coupled data model. Microservices separate capabilities into services that can be developed, deployed, scaled, and operated independently.

That separation creates costs. A function call can become a network call; a transaction can span multiple databases; services can fail independently; and debugging requires request context across process boundaries. Microservices are useful when the organization can operate those trade-offs, not simply because multiple services sound more advanced.

## 3. Architecture used in this lab

An online commerce platform is decomposed into Identity, Catalog, Inventory, and Order services. Each service owns its data and is registered under a stable logical name.

The service registry maps a logical name to an endpoint. The dependency graph records which service calls another service. Each service has an owner and a bounded business context. The code validates registrations, resolves names, detects missing dependencies, and produces a dependency-first call plan.

~~~text
Client
  |
  v
API Gateway
  |
  +----> Identity Service
  |
  +----> Catalog Service
  |
  +----> Inventory Service
  |
  +----> Order Service ----> Order-owned database
             |   |   |
             |   |   +----> Inventory-owned database
             |   +--------> Catalog-owned database
             +------------> Identity Service
~~~

The diagram is a learning model. The programs do not make real HTTP calls and do not implement a production gateway or registry.

## 4. Concepts explained

### Service boundaries and decomposition

A service should represent a business capability with a clear responsibility. Identity owns authentication-related data, Catalog owns product descriptions, Inventory owns stock, and Orders owns order state. Boundaries should follow business invariants and team ownership rather than simply splitting code by technical layer.

### Independent data ownership

A service should be the authoritative writer for its data. Other services use documented APIs or events instead of directly changing its tables. This reduces hidden coupling, but it means cross-service workflows need eventual-consistency patterns.

### Communication choices

Synchronous HTTP or RPC calls are easy to understand when an immediate answer is required. They create runtime dependencies and should have explicit timeouts, bounded retries, authentication, and error handling. Asynchronous events reduce temporal coupling and help absorb bursts, but consumers must handle duplicate delivery, ordering, and delayed processing.

### Discovery and dependency graphs

Callers use logical service names rather than hard-coded machine addresses. The local registry demonstrates lookup and dependency validation. A real deployment may use Kubernetes DNS, a service mesh, a cloud registry, or platform-native discovery with health checks.

### Distributed monolith warning

Splitting a monolith into many services while keeping shared databases, release coordination, and long synchronous call chains often creates a distributed monolith. Service count is not a success measure. Clear contracts, data ownership, observability, and independent change are more useful measures.

## 5. File guide

| File | Purpose |
|---|---|
| day_108_microservices_architecture.py | Dataclasses, registration validation, service lookup, dependency checks, and cycle detection. |
| day_108_microservices_architecture.js | Equivalent registry and graph simulation using Map and Set. |
| day_108_microservices_architecture.cpp | C++17 implementation using maps, sets, and recursive dependency traversal. |
| day_108_microservices_architecture.java | Java 17 implementation using records, collections, and graph traversal. |
| day_108_microservices_architecture.sql | PostgreSQL schema for services and dependencies, integrity constraints, and recursive dependency inspection. |
| README.md | Architecture, concepts, run steps, limitations, and exercises. |

## 6. Run the programming examples

Python 3:

~~~bash
python day_108_microservices_architecture.py
~~~

Node.js:

~~~bash
node day_108_microservices_architecture.js
~~~

C++17:

~~~bash
g++ -std=c++17 -Wall -Wextra -pedantic day_108_microservices_architecture.cpp -o day108
./day108
~~~

Java 17:

~~~bash
javac day_108_microservices_architecture.java
java Day108MicroservicesArchitecture
~~~

Each program prints a registered endpoint, validates dependencies, and demonstrates how an unknown service is handled. The C++ and Java programs are standalone console simulations.

## 7. Run the PostgreSQL example

Create a learning database if one does not already exist:

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_108_microservices_architecture.sql
~~~

The script creates the microservices_lab schema, inserts four sample services, records dependencies, and runs queries for discovery, consumers, inactive dependencies, and recursive dependency expansion. It uses PostgreSQL features such as identity columns, foreign keys, CHECK constraints, arrays, and recursive CTEs.

## 8. Validation and failure cases

The examples deliberately cover duplicate service registration, unsupported URL schemes, missing service names, unknown dependencies, and dependency cycles. In a production implementation, also validate endpoint ownership, authentication, TLS certificates, contract versions, service health, connection timeouts, and retry budgets.

A registry returning an endpoint does not prove the endpoint is healthy. Discovery and health checking are related but separate responsibilities.

## 9. Practical exercises

1. Add a Payments service and make Orders depend on it.
2. Introduce a dependency cycle and confirm that graph traversal rejects it.
3. Mark Inventory inactive in PostgreSQL and list the services that depend on it.
4. Compare a synchronous stock check with an asynchronous stock-reservation event.
5. Explain which service owns the order total and which service owns stock quantity.

## 10. Production considerations

Use independent deployment pipelines and explicit API contracts. Keep credentials outside source code. Apply least-privilege service identities and encrypt service-to-service traffic. Set connection and request timeouts. Do not retry non-idempotent operations blindly. Use tracing and correlation IDs to connect logs from a single business request.

Use an outbox or another reliable event-publishing design when a database update and event publication must remain consistent. Plan for duplicate messages and temporary service unavailability.

## 11. Learning outcome

After completing this lab, you should be able to explain service decomposition, bounded contexts, data ownership, synchronous and asynchronous communication, service discovery, and the operational costs introduced by distributed services.
