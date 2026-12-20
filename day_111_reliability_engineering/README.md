# Day 111: Reliability Engineering

## 1. Project overview

This lab demonstrates four reliability controls used by backend services: bounded retries with exponential backoff and jitter, a circuit breaker, bulkhead isolation, and graceful degradation through a fallback response.

The examples use simulated time and deterministic data. They do not make network requests or sleep. This makes the state transitions repeatable and safe to run locally.

## 2. Problem statement

A backend rarely fails in isolation. A slow database can exhaust request threads; retries can multiply traffic; one dependency can consume all available connections; and an outage can spread to healthy services. Reliability engineering limits the effect of these failures and defines how the application behaves when a dependency cannot respond.

## 3. Architecture

~~~text
Incoming request
      |
      v
Timeout boundary
      |
      v
Circuit breaker ---- OPEN ----> fallback / controlled error
      |
     CLOSED
      |
      v
Retry policy with exponential backoff and jitter
      |
      v
Bulkhead concurrency limit
      |
      v
Remote dependency
~~~

A checkout service depends on Inventory, Payments, and Recommendations. Inventory and Payments are critical; Recommendations can be served from a bounded-age cache when it is unavailable.

## 4. Concepts explained

### Timeouts

Every remote operation should have a finite deadline. A timeout bounds how long a caller waits, but it does not prove that the remote operation did not complete. Retrying a timed-out payment or order command therefore requires idempotency.

### Retries and backoff

Retry only failures that are likely to be temporary and operations that are safe to retry. Exponential backoff increases the wait between attempts. Jitter adds randomness so that many clients do not retry at exactly the same time. Set a maximum attempt count and a total time budget.

### Circuit breaker

A breaker has three common states. CLOSED permits calls and records failures. OPEN rejects calls quickly after a threshold is reached. HALF_OPEN permits a limited trial to determine whether the dependency has recovered. A successful trial closes the breaker; another failure opens it again.

A production breaker must define which failures count, how concurrent trial calls are limited, and how state is shared across application instances.

### Bulkhead isolation

A bulkhead gives a dependency or workload its own concurrency and resource budget. If an optional recommendation service is slow, it should not consume every worker needed for checkout. Separate connection pools, thread pools, queues, and rate limits can create isolation boundaries.

### Graceful degradation

A fallback can serve cached, less-fresh information or disable a non-critical feature. It must not silently replace a correctness-critical result. For example, a stale product description may be acceptable, while a stale inventory decision may cause overselling.

## 5. File guide

| File | Purpose |
|---|---|
| day_111_reliability_engineering.py | Retry schedule, breaker state machine, bulkhead slot model, and fallback. |
| day_111_reliability_engineering.js | Equivalent Node.js implementation with deterministic jitter. |
| day_111_reliability_engineering.cpp | C++17 state models and bounded retry delay generation. |
| day_111_reliability_engineering.java | Java 17 records, breaker transitions, and resource isolation. |
| day_111_reliability_engineering.sql | Retry policy configuration, breaker state, incident impact, and operational queries. |
| README.md | Reliability concepts, design trade-offs, run commands, and exercises. |

## 6. Run the programming examples

~~~bash
python day_111_reliability_engineering.py
node day_111_reliability_engineering.js
g++ -std=c++17 -Wall -Wextra -pedantic day_111_reliability_engineering.cpp -o day111
./day111
javac day_111_reliability_engineering.java
java Day111ReliabilityEngineering
~~~

The programs print a retry delay schedule, show a breaker opening and allowing a HALF_OPEN trial after its reset interval, demonstrate a full bulkhead, and display a fallback response.

## 7. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_111_reliability_engineering.sql
~~~

The SQL uses constrained configuration tables and incident observations. The exponential delay query reports the maximum delay before jitter; the incident query calculates how often a fallback was used.

## 8. Validation and edge cases

The code rejects negative retry settings, a zero breaker threshold, invalid timeouts, invalid bulkhead capacity, and release of a slot that was not acquired. Extend it for retryable versus permanent error categories, cancellation deadlines, half-open trial limits, and breaker metrics.

## 9. Practical exercises

1. Change the retry policy to five attempts and compare delay ceilings.
2. Add a limit on total elapsed retry time, not just attempt count.
3. Add a separate bulkhead for payment and recommendation dependencies.
4. Make the fallback return a cached result only when its age is below a defined limit.
5. Define which HTTP status codes should be retried and justify each choice.

## 10. Production considerations

Use per-operation deadlines and an overall request budget. Add idempotency for writes. Do not retry authentication, validation, or other permanent failures. Use jitter and request budgets to avoid retry storms. Export breaker state, retry count, rejected calls, queue depth, and fallback rate as metrics. Test recovery, not only failure detection.

## 11. Learning outcome

After this day, you should be able to explain how timeouts, retries, circuit breakers, bulkheads, and fallbacks prevent local dependency failures from becoming larger service outages.
