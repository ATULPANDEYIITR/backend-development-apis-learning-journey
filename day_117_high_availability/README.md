# Day 117: High Availability

## 1. Project overview

This lab models a highly available database service with one primary and multiple standby nodes. It examines health checks, replication lag, standby selection, promotion, recovery point objective (RPO), and recovery time objective (RTO).

The programs simulate failover using deterministic state. They do not configure PostgreSQL streaming replication, Kubernetes, a consensus system, or automated failover agents.

## 2. Problem statement

A backend that depends on one server has a single point of failure. Redundancy improves resilience, but standby nodes are only useful when their state is sufficiently current and promotion is coordinated. An unsafe failover can create two active primaries, lose acknowledged writes, or leave clients connected to an old endpoint.

## 3. Architecture

~~~text
               Application
                    |
             Database endpoint
                    |
          Primary / leader node
              /          \
       WAL replication   WAL replication
            /                \
      Standby A            Standby B
      region 1b             region 1c
~~~

The example primary is unavailable. Two healthy standbys have different replication lag. The simulator promotes the eligible standby with the smallest lag.

## 4. Concepts explained

### Redundancy and failover

Redundancy provides alternative instances or paths. Failover detects a failure, selects a safe replacement, promotes it, and redirects clients. It should be an explicit state transition with audit evidence and a recovery procedure.

### Replication

A standby receives changes from the primary. Synchronous replication can wait for acknowledgment from one or more standbys, reducing the risk of losing acknowledged writes but adding latency and potentially reducing write availability. Asynchronous replication can improve write latency but may lose recent acknowledged changes during a failure.

### Replication lag

Lag measures how far a standby is behind the source. A promotion policy should define an acceptable lag and how to handle a candidate that is too far behind. The lab uses seconds as a simplified measure; production systems should also inspect replay position, WAL state, and timeline.

### RPO and RTO

RPO is the maximum acceptable data loss measured in time. RTO is the target time to restore service after disruption. A smaller RPO often requires stronger replication guarantees; a smaller RTO requires reliable failure detection, automated or rehearsed promotion, endpoint updates, and tested recovery.

### Split brain and fencing

Two primaries accepting writes independently can create divergent histories. Fencing prevents the old primary from continuing to accept writes after a new primary is promoted. Consensus, quorum, leases, and platform-specific fencing mechanisms must be designed carefully.

### Disaster recovery

High availability is not a substitute for backups. Replication can copy accidental deletes or corruption. Maintain independent backups, point-in-time recovery capability, off-region copies, and restore drills.

## 5. File guide

| File | Purpose |
|---|---|
| day_117_high_availability.py | Primary/standby model, healthy candidate selection, RPO and RTO output. |
| day_117_high_availability.js | Equivalent Node.js failover simulation. |
| day_117_high_availability.cpp | C++17 cluster state and promotion logic. |
| day_117_high_availability.java | Java 17 node model and failover result. |
| day_117_high_availability.sql | PostgreSQL node health, replication lag, failover history, and backup records. |
| README.md | High-availability concepts, run steps, validation, and exercises. |

## 6. Run the programming examples

~~~bash
python day_117_high_availability.py
node day_117_high_availability.js
g++ -std=c++17 -Wall -Wextra -pedantic day_117_high_availability.cpp -o day117
./day117
javac day_117_high_availability.java
java Day117HighAvailability
~~~

The example promotes the standby with the smallest lag that remains below the configured threshold. It reports the model's RPO as the candidate's lag and RTO as the supplied failure-detection interval.

## 7. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_117_high_availability.sql
~~~

The script creates tables for cluster nodes, failover events, and backup runs. It ranks eligible standbys and provides queries for recent recovery events and restore-test age.

## 8. Validation and edge cases

The examples reject multiple initial primaries, missing eligible standbys, a healthy current primary, negative lag, and invalid role values. Extend them for heartbeat expiry, tie-breaking, region loss, stale replication, delayed DNS updates, and a recovered old primary.

The sample does not demonstrate fencing. Treat the promoted-node logic as a planning model only; it is unsafe to implement real promotion without split-brain protection.

## 9. Practical exercises

1. Make both standby nodes unavailable and observe the failover rejection.
2. Set one standby's lag above the promotion threshold.
3. Add a region-failure scenario.
4. Add a backup record and calculate whether it meets a restore-point objective.
5. Design a failback plan after the former primary has been rebuilt and synchronized.

## 10. Production considerations

Use supported replication and failover tooling. Define quorum and fencing. Monitor replication lag, heartbeat age, WAL retention, backup completion, and restore-test status. Test DNS or proxy endpoint changes. Measure actual RPO and RTO during controlled disaster-recovery exercises.

## 11. Learning outcome

After this lab, you should be able to explain primary/standby redundancy, replication lag, failover safety, split-brain prevention, RPO, RTO, and why backups and restore drills remain essential.
