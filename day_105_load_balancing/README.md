# Load Balancing and Horizontal Scaling

## 1. Project Overview

This project implements a load balancing system using five independent technologies:

1. Python 3
2. JavaScript (Node.js)
3. C++17
4. Java 17
5. PostgreSQL

The objective is to distribute incoming application requests across multiple backend servers while maintaining availability, performance, and scalability.

The system demonstrates three load-balancing algorithms, backend health monitoring, connection tracking, and dynamic infrastructure scaling.

## 2. Problem Statement

A web application running on a single server can experience:

- High CPU and memory utilization.
- Increased response times.
- Request congestion.
- Service interruptions.
- Limited capacity during traffic spikes.
- Single points of failure.

Load balancing addresses these problems by distributing incoming requests across multiple backend instances.

Horizontal scaling increases or decreases the number of backend instances according to infrastructure requirements.

### System Architecture

Client requests flow through the following architecture:

Client Applications
→ Load Balancer
→ Backend Server Pool
→ Application Processing
→ Response to Client

The load balancer maintains information about backend availability and distributes requests using a selected scheduling algorithm.

## 3. Core Features

### 3.1 Horizontal Scaling

Horizontal scaling changes the number of active backend servers.

**Scale out:**

- Register additional backend instances.
- Add new servers to the available pool.
- Distribute future requests across the expanded pool.

**Scale in:**

- Mark a server for removal.
- Stop assigning new requests to that server.
- Allow existing connections to finish.
- Remove the server after its active connections reach zero.

This process is known as graceful server draining.

### 3.2 Health Checks

Health checks determine whether a backend server should receive new requests.

Each server maintains a health status:

- HEALTHY: Eligible to receive requests.
- UNHEALTHY: Excluded from request allocation.
- DRAINING: Excluded from new requests while existing connections finish.

The implementations demonstrate health-state management.

In a production deployment, health checks should use actual HTTP, TCP, or application-level probes with configurable timeouts and failure thresholds.

### 3.3 Round-Robin Algorithm

Round-robin distributes requests sequentially across available servers.

Example:

| Request | Selected server |
|---|---|
| 1 | S1 |
| 2 | S2 |
| 3 | S3 |
| 4 | S1 |
| 5 | S2 |
| 6 | S3 |

Advantages:

- Simple implementation.
- Predictable distribution.
- Low scheduling overhead.
- Suitable for similarly capable servers.

Limitation:

It does not consider differences in server workload or processing capacity.

### 3.4 Least-Connections Algorithm

Least-connections selects the server with the lowest number of active connections.

Example:

| Server | Active connections |
|---|---:|
| S1 | 8 |
| S2 | 3 |
| S3 | 5 |

The next request goes to S2.

Advantages:

- Considers current server utilization.
- Useful when requests have different processing durations.
- Helps distribute concurrent workloads.

Limitation:

Connection count alone does not accurately represent CPU, memory, network utilization, or application processing cost.

### 3.5 Weighted Round-Robin Algorithm

Weighted round-robin distributes requests according to configured server weights.

Example:

| Server | Weight | Approximate request share |
|---|---:|---:|
| S1 | 3 | 50% |
| S2 | 2 | 33.33% |
| S3 | 1 | 16.67% |

A server with a higher weight receives a greater proportion of incoming requests.

Advantages:

- Supports heterogeneous infrastructure.
- Allows capacity-based distribution.
- Provides predictable allocation ratios.

Limitation:

Static weights do not automatically respond to changing resource utilization.

## 4. Implementation Details

### Python

The Python implementation uses:

- Dataclasses for backend server records.
- Enumerations for scheduling algorithms.
- Dictionaries for server registration.
- RLock for thread-safe state changes.
- Iterators for round-robin scheduling.
- Explicit connection completion.
- Graceful server draining.

Execution is implemented using Python's standard library.

### JavaScript

The JavaScript implementation uses:

- ES6 classes.
- Map for backend registration.
- Object.freeze for algorithm constants.
- Array methods for scheduling.
- Exception handling.
- Server-side Node.js execution.

The health-check interface supports an injectable probe function.

### C++17

The C++ implementation uses:

- Structures for backend server records.
- Classes for load-balancer management.
- std::map for server registration.
- STL algorithms for least-connections selection.
- Fixed-width integer counters.
- Exception handling.
- Overflow checks.

The program follows the C++17 standard.

### Java 17

The Java implementation uses:

- Enums for scheduling algorithms.
- Static nested classes.
- HashMap for backend registration.
- Java Streams for server selection.
- Comparator-based sorting.
- Synchronized methods for shared-state protection.
- Exception handling.

The implementation requires Java 17.

### PostgreSQL

The database implementation uses:

- Relational tables for backend infrastructure.
- Identity columns for unique identifiers.
- CHECK constraints for validation.
- Foreign keys for referential integrity.
- PL/pgSQL functions for server registration.
- Transactional request allocation.
- Row-level locking for concurrency protection.
- Views for infrastructure monitoring.
- Request history for operational statistics.

The SQL implementation supports PostgreSQL 15 and later.

## 5. Project Structure

Suggested repository structure:

    LOAD_BALANCING/
    |
    |-- python/
    |   |-- load_balancer.py
    |
    |-- javascript/
    |   |-- load_balancer.js
    |
    |-- cpp/
    |   |-- load_balancer.cpp
    |
    |-- java/
    |   |-- LoadBalancer.java
    |
    |-- sql/
    |   |-- load_balancer.sql
    |
    |-- README.md

## 6. Execution Instructions

### 6.1 Python

Requirements:

- Python 3.9 or later.

Save the Python implementation as load_balancer.py.

Run:

    python load_balancer.py

No external packages are required.

### 6.2 JavaScript

Requirements:

- Node.js 18 or later.

Save the JavaScript implementation as load_balancer.js.

Run:

    node load_balancer.js

No external packages are required.

### 6.3 C++17

Requirements:

- GCC or Clang supporting C++17.

Save the implementation as load_balancer.cpp.

Compile:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic load_balancer.cpp -o load_balancer

Execute on Linux:

    ./load_balancer

Execute on Windows:

    .\load_balancer.exe

### 6.4 Java 17

Requirements:

- JDK 17 or later.

Save the implementation as LoadBalancer.java.

Compile:

    javac LoadBalancer.java

Execute:

    java LoadBalancer

### 6.5 PostgreSQL

Requirements:

- PostgreSQL 15 or later.
- A database account with permissions to create tables, functions, and views.

Create the database:

    createdb -U postgres load_balancing

Execute the SQL script:

    psql -U postgres -d load_balancing -f load_balancer.sql

Inspect server status:

    SELECT * FROM lb_server_status;

Inspect request statistics:

    SELECT * FROM lb_request_statistics;

Change scheduling algorithm:

    SELECT lb_set_algorithm('LEAST_CONNECTIONS');

Register a new backend:

    SELECT lb_scale_out(
        'S5',
        '10.0.0.5:8080',
        2
    );

## 7. Validation and Error Handling

All implementations validate server identifiers, addresses, weights, algorithm selections, and connection completion operations.

Important scenarios include:

| Scenario | Expected behavior |
|---|---|
| Empty server identifier | Reject registration |
| Empty server address | Reject registration |
| Zero or negative weight | Reject registration |
| Duplicate server | Reject registration |
| Unknown server | Return an error |
| Unhealthy backend | Exclude from scheduling |
| No healthy backends | Reject request allocation |
| Invalid algorithm | Reject algorithm selection |
| Duplicate connection completion | Reject operation |
| Server removal with active connections | Begin graceful draining |
| Server removal without active connections | Remove immediately |
| Connection counter overflow | Reject unsafe update |

The PostgreSQL implementation uses database constraints and transactional operations to maintain data integrity.

## 8. Complexity Analysis

Let:

- N = Number of registered backend servers.
- R = Number of incoming requests.
- A = Number of available healthy servers.

| Operation | Time complexity |
|---|---|
| Server registration | O(log N) for ordered maps; average O(1) for hash maps |
| Server lookup | O(log N) for ordered maps; average O(1) for hash maps |
| Server removal | O(log N) for ordered maps; average O(1) for hash maps |
| Round-robin selection | O(A) in the provided filtering implementations |
| Least-connections selection | O(A) |
| Weighted round-robin selection | O(A) |
| Health-state update | O(1) |
| Full health-status inspection | O(N) |
| Status reporting | O(N) |

For R requests, scheduling complexity is generally O(R × A) in these demonstration implementations.

A production load balancer can optimize round-robin using an indexed backend array and least-connections using a priority queue or suitable indexed data structure.

## 9. Concurrency and Security Considerations

### Concurrency

Concurrent request allocation must prevent inconsistent server counters and duplicate request completion.

The implementations use:

- Python RLock.
- Java synchronized methods.
- Single-threaded JavaScript execution for the demonstration.
- Sequential C++ execution for the demonstration.
- PostgreSQL transactions and row-level locks.

The in-memory implementations are demonstrations of scheduling logic, not distributed production coordination systems.

### Security

A production implementation should include:

1. Authentication between load balancers and backend servers.
2. TLS encryption for external and internal communication.
3. Strict validation of backend registration data.
4. Network access restrictions.
5. Rate limiting.
6. Request-size limits.
7. Protection against connection exhaustion.
8. Secure health-check endpoints.
9. Audit logging.
10. Restricted administrative access.

The PostgreSQL database should use a dedicated application role with minimum required privileges.

Database credentials must not be embedded in application source files.

### Fault Tolerance

Production systems should consider:

- Multiple load-balancer instances.
- Failover and redundancy.
- Backend timeout handling.
- Circuit breakers.
- Health-check thresholds.
- Retry limits.
- Connection draining.
- Distributed configuration management.

Retries must be designed carefully to avoid duplicate operations and retry storms.

## 10. Production Technologies

The demonstrated algorithms are foundational concepts used in real infrastructure systems.

Relevant technologies include:

| Technology | Primary purpose |
|---|---|
| NGINX | HTTP and TCP load balancing |
| HAProxy | High-performance load balancing |
| Envoy Proxy | Modern service networking |
| Kubernetes Service | Cluster-level service distribution |
| Kubernetes Ingress | External HTTP routing |
| AWS Elastic Load Balancing | Managed cloud load balancing |
| Google Cloud Load Balancing | Managed global and regional distribution |
| Azure Load Balancer | Cloud network load balancing |

Production systems also support advanced techniques such as consistent hashing, IP hashing, latency-aware routing, locality-aware routing, and adaptive load balancing.

## 11. Performance Considerations

The implementations prioritize correctness and clarity over maximum throughput.

Possible production optimizations include:

- Reusing persistent backend connections.
- Maintaining efficient server indexes.
- Avoiding unnecessary server-pool copying.
- Performing health checks asynchronously.
- Using bounded connection pools.
- Applying connection and request timeouts.
- Using adaptive backend weights.
- Separating control-plane and data-plane operations.
- Collecting CPU, memory, latency, and error-rate metrics.

A production deployment should benchmark scheduling latency, throughput, backend utilization, and failover behavior under realistic traffic.

## 12. Learning Outcomes

After completing this project, the learner should understand:

1. How load balancers distribute application traffic.
2. How horizontal scaling improves application capacity.
3. How round-robin scheduling works.
4. How least-connections scheduling responds to active workloads.
5. How weighted scheduling accommodates different server capacities.
6. How backend health checks improve service availability.
7. How graceful draining supports safe infrastructure scaling.
8. How concurrency affects request allocation.
9. How PostgreSQL transactions protect shared infrastructure state.
10. How software load-balancing algorithms relate to production infrastructure.

## 13. Limitations

This project is an educational load-balancing simulator.

It does not implement:

- A real HTTP reverse proxy.
- Actual network forwarding.
- Real-time CPU or memory monitoring.
- Distributed load-balancer coordination.
- Automatic cloud provisioning.
- Persistent connection pools in the application implementations.
- Production-grade TLS termination.
- Real backend health probes in the demonstration workflows.

The PostgreSQL weighted-round-robin implementation demonstrates persistent backend selection state, but its selection order is not a full proportional weighted scheduler. The Python, JavaScript, C++, and Java implementations provide the proportional weighted scheduling behavior.

The JavaScript and native C++ examples use sequential execution. Their request counters require additional synchronization before being used in multithreaded production services.

## 14. Conclusion

This project provides five independent implementations of a common load-balancing problem.

It demonstrates how backend server selection, health checks, connection management, and horizontal scaling work together to improve application availability and distribute traffic.

The project provides a foundation for further development into reverse proxies, cloud infrastructure automation, Kubernetes networking, distributed systems, and high-availability application architectures.
