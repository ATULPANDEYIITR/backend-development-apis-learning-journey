# Day 110: Distributed Transactions

## 1. Project overview

This day compares two approaches to a business operation that spans multiple services or databases: two-phase commit (2PC) and the saga pattern. The example is an order workflow that reserves stock, authorizes payment, and creates a shipment.

The four console programs simulate success and failure paths. The PostgreSQL script stores workflow state, saga steps, compensation commands, and 2PC participant votes. The database schema is a journal model, not a distributed transaction coordinator.

## 2. Problem statement

A local database transaction can atomically update several rows in one database. A distributed business transaction may need to update independent services, each with its own database. There is no automatic single ACID transaction across ordinary HTTP calls or message brokers.

If stock is reserved and payment is authorized but shipment creation fails, the system must decide how to recover. Simply returning an error does not undo the earlier operations.

## 3. Architecture

The lab covers two patterns.

~~~text
Saga:
Order Service
   |
   +--> Reserve inventory ----> completed
   |
   +--> Authorize payment ----> completed
   |
   +--> Create shipment ------> failed
   |
   +--> Compensate payment authorization
   |
   +--> Release inventory

Two-phase commit:
Coordinator
   |
   +--> PREPARE --> Orders database
   +--> PREPARE --> Inventory database
   +--> PREPARE --> Ledger database
   |
   +--> COMMIT only if every participant votes PREPARED
       Otherwise ABORT
~~~

## 4. Concepts explained

### Two-phase commit

2PC has a prepare phase and a decision phase. During prepare, participants make their changes durable enough to promise that they can commit and then vote prepared or abort. The coordinator commits only when every required participant has prepared. Otherwise, it instructs participants to abort.

2PC can provide atomic commit under its protocol assumptions, but it introduces coordination and availability costs. A participant may hold resources while waiting for the coordinator. If the coordinator fails after participants prepare, the protocol can block until the decision is recovered. Production coordinators need durable logs, recovery, timeouts, and operational procedures.

### Saga pattern

A saga breaks a long-running business transaction into local transactions. Each successful step has a compensating action. If a later step fails, completed steps are compensated in reverse order.

A compensation is a new business action, not a time machine. A refund cannot erase the fact that a payment was captured; it creates a new ledger event. Some actions may be irreversible and need manual remediation or an alternate workflow.

### Idempotency and duplicate delivery

A command can be delivered more than once after a timeout or retry. Each step should have a stable idempotency key so that processing a duplicate does not reserve stock twice or charge a customer twice. Persist step status and command outcomes before acknowledging work.

### Orchestration and choreography

An orchestrated saga has a coordinator that records and advances workflow state. A choreographed saga uses events and local consumers to progress. Orchestration makes the workflow explicit; choreography can reduce central coordination but makes end-to-end control and debugging harder.

## 5. File guide

| File | Purpose |
|---|---|
| day_110_distributed_transactions.py | Saga executor, reverse compensation, participant votes, and 2PC coordinator. |
| day_110_distributed_transactions.js | Equivalent Node.js implementation with function-based actions. |
| day_110_distributed_transactions.cpp | C++17 implementation using callbacks and participant state. |
| day_110_distributed_transactions.java | Java 17 implementation using records, Runnable actions, and participant objects. |
| day_110_distributed_transactions.sql | PostgreSQL workflow journal, step history, compensation metadata, and participant votes. |
| README.md | Transaction patterns, failure analysis, run instructions, and exercises. |

## 6. Run the programming examples

~~~bash
python day_110_distributed_transactions.py
node day_110_distributed_transactions.js
g++ -std=c++17 -Wall -Wextra -pedantic day_110_distributed_transactions.cpp -o day110
./day110
javac day_110_distributed_transactions.java
java Day110DistributedTransactions
~~~

The saga example intentionally fails shipment creation. It then compensates the successful payment and inventory steps in reverse order. The 2PC example first shows unanimous prepare votes, followed by a negative vote that causes an abort decision.

## 7. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_110_distributed_transactions.sql
~~~

The SQL script uses UUID identifiers, JSONB command descriptions, uniqueness constraints for idempotency keys, participant votes, and a partial index for pending saga work.

## 8. Validation and failure cases

The examples cover a late saga failure, reverse-order compensation, an all-prepared 2PC round, and a participant voting abort. Extend them to cover duplicate messages, a participant timeout, a worker crash after performing an action but before recording completion, and a coordinator crash after all participants prepare.

A timeout is an unknown outcome, not proof of failure. The caller should query durable workflow state or retry with the same idempotency key.

## 9. Practical exercises

1. Add a refund compensation for a captured payment.
2. Make a saga step fail after the external action succeeds but before its status is saved.
3. Add a recovery worker that finds incomplete workflows.
4. Add an outbox event for every state transition.
5. Explain the operational difference between a blocking 2PC participant and a saga that is waiting for compensation.

## 10. Production considerations

Persist coordinator decisions and step outcomes. Use idempotency keys. Keep compensation logic explicit and tested. Define timeouts and retry budgets. Provide a manual resolution path for irreversible or ambiguous operations. Secure the journal and avoid storing sensitive payment credentials in workflow payloads.

## 11. Learning outcome

After this lab, you should be able to describe 2PC prepare and decision phases, explain saga orchestration and compensation, and identify the recovery mechanisms needed when transactions cross service boundaries.
