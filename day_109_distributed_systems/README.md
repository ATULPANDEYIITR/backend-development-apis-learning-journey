# Day 109: Distributed Systems

## 1. Project overview

This lab models a small replicated data service and explains the behavior of distributed systems when machines and network links can fail independently. It focuses on replication, consistency, availability, partitions, quorum operations, and the CAP theorem.

The four language implementations simulate three replicas. The PostgreSQL script stores replica state and logical replication events for analysis. No physical database replication is configured by this exercise.

## 2. Problem statement

A single process can usually read and update one local data store. A distributed service may have several replicas in different machines or regions. Replication improves fault tolerance and read capacity, but replicas can temporarily disagree because of network delay, failure, or concurrent writes.

A backend therefore needs an explicit consistency contract. A caller must know whether a read returns the latest committed value, a value from a reachable replica, or a value that may be stale.

## 3. Architecture

A service stores a customer profile on three replicas. During a network partition, clients must understand the difference between a read that favors the latest agreed value and a read that favors local availability.

~~~text
                  Client
                    |
                API Service
                    |
          Replication / quorum layer
             /         |         \
        Replica A  Replica B  Replica C
           UP         UP       PARTITIONED
~~~

The simulator uses logical versions. A quorum read chooses the highest version among the reachable replicas after checking that enough replicas are reachable. This is intentionally simplified. It does not implement consensus, durable logs, leader epochs, conflict resolution, or a real network.

## 4. Concepts explained

### Replication and partial failure

Replication stores copies of data on multiple nodes. A node may be down while others continue operating. A network partition is different from a process crash: two healthy nodes may be unable to communicate. Distributed systems cannot safely assume that an unreachable node has stopped running.

### Consistency models

Strong consistency aims to make operations behave as if they occurred in one agreed order. Eventual consistency permits temporary differences but expects replicas to converge when updates stop and communication recovers. Read-your-writes, monotonic reads, and causal consistency provide intermediate guarantees useful to application design.

### Availability

Availability describes whether a system responds successfully to requests. A response can be technically available but stale. The service contract must state whether stale data is acceptable for the operation. A product description may tolerate eventual consistency; a stock reservation or account balance may require stronger coordination.

### CAP theorem

The CAP theorem concerns the behavior a distributed data store can provide when a network partition occurs. During a partition, a system must choose whether to reject or delay some operations to preserve a single consistent view, or continue serving operations that may return stale or conflicting results.

It is not accurate to say that a system permanently chooses only two of consistency, availability, and partition tolerance. Partition tolerance is a practical requirement for a system distributed across unreliable networks. The consistency-versus-availability trade-off becomes visible during a partition.

### Quorums

For N replicas, read quorum R and write quorum W are often selected so that R + W > N and W > N/2. These overlap conditions are useful assumptions for some quorum protocols, but they do not by themselves provide a complete correctness proof. Versioning, concurrent writes, membership changes, and failure handling still matter.

## 5. File guide

| File | Purpose |
|---|---|
| day_109_distributed_systems.py | Replica state, partition simulation, consistency-oriented writes, and local or quorum reads. |
| day_109_distributed_systems.js | Equivalent implementation using JavaScript objects, arrays, and validation. |
| day_109_distributed_systems.cpp | C++17 simulation with explicit errors and replica selection. |
| day_109_distributed_systems.java | Java 17 implementation with records and collection-based quorum selection. |
| day_109_distributed_systems.sql | PostgreSQL tables for replicas and logical replication events, with freshness and quorum queries. |
| README.md | Concepts, assumptions, run instructions, and exercises. |

## 6. Run the programming examples

Python 3:

~~~bash
python day_109_distributed_systems.py
~~~

Node.js:

~~~bash
node day_109_distributed_systems.js
~~~

C++17:

~~~bash
g++ -std=c++17 -Wall -Wextra -pedantic day_109_distributed_systems.cpp -o day109
./day109
~~~

Java 17:

~~~bash
javac day_109_distributed_systems.java
java Day109DistributedSystems
~~~

Expected behavior: the first write reaches a majority. A partitioned replica misses the next update. With two replicas reachable, the quorum read can return the newer logical version. With only one replica reachable, a majority write is rejected while a local read remains possible.

## 7. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_109_distributed_systems.sql
~~~

The script creates a distributed_lab schema, inserts replica observations and versioned events, compares freshness, counts reachable replicas, and inspects the latest recorded value. These records are an observability model; PostgreSQL streaming replication requires separate server configuration.

## 8. Validation and edge cases

The programs reject invalid replica counts, unknown node names, invalid quorum sizes, reads when no replica is reachable, and operations when the required quorum cannot be reached. Extend the exercise to cover stale replicas, concurrent writes with equal versions, duplicate event delivery, and recovery after a partition heals.

## 9. Practical exercises

1. Use five replicas and test several R and W combinations.
2. Set one replica to an older version and compare local and quorum reads.
3. Explain why an R + W overlap is useful and why it does not replace a consensus protocol.
4. Choose a consistency contract for a product catalogue, shopping cart, inventory reservation, and payment ledger.
5. Describe how replica lag should be exposed to an operator.

## 10. Production considerations

Define consistency guarantees per operation. Measure replication lag. Avoid treating a timeout as proof that a write did not happen. Use idempotency keys for retryable writes. Protect against split-brain behavior through a well-defined consensus or leader-election design. Document recovery behavior and test partitions rather than only testing normal operation.

## 11. Learning outcome

After this lab, you should be able to describe why replication creates consistency trade-offs, what a network partition means, how quorum conditions are used, and how CAP informs distributed data-system design.
