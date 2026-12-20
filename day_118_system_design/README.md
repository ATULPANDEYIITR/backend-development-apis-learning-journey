# Day 118: System Design

## 1. Project overview

This day practices system design from requirements through architecture and trade-offs. The executable example is a URL shortener because it has a clear write path (create a short code) and a high-volume read path (redirect).

The four language implementations generate a short code, provide idempotent creation for a repeated URL in the local process, look up the redirect target, and estimate baseline capacity. The SQL file models persistent URL records and click events.

## 2. Requirements

### Functional requirements

- Create a short link for a valid HTTP or HTTPS destination.
- Return the same short link when the same URL is submitted again by the same logical owner.
- Redirect a short code to its destination.
- Support expiration and deactivation.
- Record click events for analytics without slowing the redirect path.

### Non-functional requirements

- Low redirect latency and high read availability.
- Durable mappings and unique short codes.
- Protection against abuse, malicious destinations, and enumeration.
- Horizontal scaling of read traffic.
- Observable error rate, latency, and storage growth.

## 3. High-level architecture

~~~text
Clients
   |
   v
DNS / CDN / WAF
   |
   v
API Gateway
   |
   +---- POST /v1/urls ----> URL Creation Service ----> SQL database
   |                                  |
   |                                  +---- ID allocator / key generator
   |
   +---- GET /{code} ------> Redirect Service ----> cache ----> SQL database
                                      |
                                      +---- event queue ----> analytics workers
~~~

The local programs use memory maps so the algorithm is visible. A production system needs durable storage, unique-key enforcement, distributed ID generation, authentication, rate limits, monitoring, and cache invalidation.

## 4. Capacity estimation

The program uses explicit assumptions:

- Read rate: 5,000 requests per second.
- Write rate: 100 new links per second.
- Average stored record: 500 bytes.
- Retention: 365 days.
- Peak factor: 3 times average traffic.

A first-order estimate is:

~~~text
daily writes = writes per second × 86,400
raw storage = daily writes × retention days × average record bytes
peak traffic = average requests per second × peak factor
~~~

This is raw payload storage only. A real estimate adds indexes, database page overhead, replication, backups, analytics events, cache memory, growth margin, and operational headroom. Capacity calculations are assumptions to test, not guarantees.

## 5. Design decisions and trade-offs

### Identifier generation

Base-62 identifiers are compact and URL friendly. Sequential IDs are simple but expose approximate creation volume and can create coordination requirements across writers. Production options include distributed unique IDs, allocated ID ranges, or random tokens with collision checking. Do not rely on randomness without a uniqueness constraint.

### Database and indexing

A relational database is a good fit for durable mapping records, ownership, expiration, and uniqueness constraints. The redirect path needs an indexed lookup by short_code. Click analytics can be written asynchronously and aggregated separately so that a redirect does not wait for reporting.

### Caching

Redirect mappings are read-heavy and can benefit from a cache. Expiration and deactivation must invalidate or bound stale cache entries. Use cache-aside carefully and define behavior when the cache is unavailable.

### Reliability and scaling

Read traffic can scale horizontally behind a load balancer. Database replicas can serve some reads, but stale mappings may cause incorrect redirects after deletion or deactivation. A queue absorbs analytics events. Rate limiting protects create endpoints and hot keys.

### Security

Validate destination schemes, consider phishing and malware checks, prevent open-redirect abuse, rate-limit creation, protect administrative operations, and avoid leaking private identifiers. Store audit data for abuse investigations.

## 6. Other system design examples

### Notification system

Use an API to accept notification requests, a durable queue to buffer work, workers to apply channel-specific delivery, provider adapters for email/SMS/push, and a delivery-status store. Use idempotency, retries, dead-letter handling, preference checks, and per-provider rate limits.

### Payment API

Use idempotency keys, immutable ledger records, explicit payment states, provider callbacks, reconciliation jobs, and carefully scoped transactions. A timeout does not prove a payment failed. Avoid retrying a charge without checking the provider outcome.

### File storage API

Use an API for authorization and metadata, object storage for bytes, pre-signed upload/download links, checksums, malware scanning, lifecycle policies, and metadata indexing. Do not proxy every large file through the application server unless required.

## 7. File guide

| File | Purpose |
|---|---|
| day_118_system_design.py | Base-62 code generation, URL mapping, idempotent create, and capacity estimate. |
| day_118_system_design.js | Equivalent Node.js design simulation. |
| day_118_system_design.cpp | C++17 short-link service and first-order capacity calculations. |
| day_118_system_design.java | Java 17 URL shortener, mapping, and sizing model. |
| day_118_system_design.sql | PostgreSQL mapping table, unique short code, click events, and lookup indexes. |
| README.md | Requirements, architecture, sizing, trade-offs, and additional system examples. |

## 8. Run the programming examples

~~~bash
python day_118_system_design.py
node day_118_system_design.js
g++ -std=c++17 -Wall -Wextra -pedantic day_118_system_design.cpp -o day118
./day118
javac day_118_system_design.java
java Day118SystemDesign
~~~

The programs return a short URL, repeat the same creation request, resolve the code, and calculate a baseline estimate.

## 9. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_118_system_design.sql
~~~

The script creates a system_design_lab schema, inserts an example mapping, demonstrates indexed redirect lookup, records a click, and aggregates click counts.

## 10. Practical exercises

1. Replace sequential ID generation with collision-checked random codes.
2. Add per-owner URL uniqueness rather than global URL uniqueness.
3. Design cache invalidation for deactivated or expired links.
4. Estimate storage for one billion links and include index and replication overhead.
5. Draw sequence diagrams for URL creation, redirect, and click analytics.
6. Compare relational storage with a key-value store for the redirect path.

## 11. Learning outcome

After this day, you should be able to translate requirements into system components, estimate rough capacity, define APIs and data models, choose storage and caching strategies, identify failure and security risks, and explain design trade-offs.
