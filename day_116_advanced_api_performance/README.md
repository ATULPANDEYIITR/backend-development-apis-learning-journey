# Day 116: Advanced API Performance

## 1. Project overview

This lab combines four API performance techniques: a bounded TTL/LRU cache, connection pooling, request batching, and bounded concurrent I/O. It demonstrates how to reduce repeated database reads, avoid expensive connection creation, and improve throughput without allowing unbounded work.

The examples are local simulations. They do not connect to a real HTTP endpoint or database connection pool.

## 2. Problem statement

A high-traffic API can waste time by repeatedly retrieving the same data, opening too many database connections, issuing one query per item, or waiting for independent network calls sequentially. These costs become visible as increased latency, higher CPU use, database pressure, and reduced throughput.

## 3. Architecture

~~~text
API request
   |
   +--> TTL/LRU cache ---- hit ----> response
   |          |
   |          miss
   |          v
   +--> bounded connection pool --> database
   |
   +--> batch query for multiple IDs
   |
   +--> bounded asynchronous dependency calls
~~~

## 4. Concepts explained

### TTL and LRU caching

A time-to-live (TTL) limits how long an entry is considered fresh. Least-recently-used (LRU) eviction removes the entry that has not been accessed for the longest time when capacity is full. TTL and LRU solve different problems: TTL limits staleness; LRU controls memory usage.

Cache correctness requires a key that captures all inputs affecting the response. Cache invalidation should follow the data's update rules. Do not cache authorization decisions across users unless the cache key and isolation rules are correct.

### Connection pooling

A pool reuses established database connections. It reduces connection setup cost and protects the database from uncontrolled connection growth. A pool needs a maximum size, acquisition timeout, health checking, idle cleanup, and safe release behavior.

### Batching

Batching groups several item requests into one database or API operation. A set-oriented query often reduces round trips and parsing overhead. Very large batches can increase memory, lock duration, and response size, so batch size should be bounded.

### Asynchronous I/O

Asynchronous I/O overlaps network waiting. It does not make CPU-heavy work faster by itself. A semaphore or worker limit bounds the number of concurrent operations and protects downstream dependencies.

### Query optimization

Caching and batching do not replace a suitable query plan. Filter early, select only required columns, use indexes that match query patterns, avoid N+1 queries, and inspect actual plans and buffer use.

## 5. File guide

| File | Purpose |
|---|---|
| day_116_advanced_api_performance.py | TTL/LRU cache, fixed-size connection pool, and asyncio semaphore. |
| day_116_advanced_api_performance.js | JavaScript cache, connection pool, and bounded worker loop. |
| day_116_advanced_api_performance.cpp | C++17 LRU cache, connection pool, and request chunking. |
| day_116_advanced_api_performance.java | Java 17 TTL/LRU cache, synchronized connection pool, executor, and batching. |
| day_116_advanced_api_performance.sql | Cache entries, pool lease state, batch-request records, and set-oriented reads. |
| README.md | Performance concepts, trade-offs, execution steps, and exercises. |

## 6. Run the programming examples

~~~bash
python day_116_advanced_api_performance.py
node day_116_advanced_api_performance.js
g++ -std=c++17 -Wall -Wextra -pedantic day_116_advanced_api_performance.cpp -o day116
./day116
javac day_116_advanced_api_performance.java
java Day116AdvancedApiPerformance
~~~

The examples show cache hits and expiration, LRU eviction, pool exhaustion and release, and work processed with a concurrency limit of two.

## 7. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_116_advanced_api_performance.sql
~~~

The batch query references the customer table created in Day 115. Run the Day 115 SQL file first, or create the equivalent performance_lab.customers table before running this script. Other Day 116 tables are created independently.

## 8. Validation and edge cases

The programs reject zero cache capacity, non-positive TTL, zero pool capacity, invalid connection release, and zero batch size. Extend tests for stale data, concurrent cache misses, connection leaks, acquisition timeout, cache stampedes, partial batch failures, and cancellation of asynchronous requests.

## 9. Practical exercises

1. Add a cache hit/miss counter and calculate the hit ratio.
2. Add a maximum wait time to connection acquisition.
3. Compare five individual database calls with one batch query.
4. Add per-key request coalescing to prevent a cache stampede.
5. Add a concurrency limit per downstream service rather than one global limit.

## 10. Production considerations

Set cache freshness from business requirements. Use bounded memory and explicit invalidation. Keep pool size compatible with database connection limits across every application replica. Apply query and request deadlines. Bound batch sizes and concurrent requests. Export cache hit ratio, pool wait time, active leases, batch size, and dependency latency as metrics.

## 11. Learning outcome

After this lab, you should be able to explain how TTL/LRU caching, connection reuse, batching, async I/O, and query optimization improve API performance while preserving safe resource limits.
