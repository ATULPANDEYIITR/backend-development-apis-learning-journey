# Day 114: Distributed Tracing

## 1. Project overview

This lab follows one order request through an API gateway and three downstream operations. It introduces trace IDs, span IDs, parent-child relationships, span duration, and context propagation.

The language examples create a trace and a set of spans using simulated timestamps. The SQL file stores traces and spans in PostgreSQL and reconstructs a simple waterfall view.

## 2. Problem statement

When one HTTP request calls several services, a slow response may come from the gateway, authentication, inventory, a database, or a queue consumer. Separate log files do not reliably show the end-to-end path. Distributed tracing connects operations across service boundaries.

## 3. Architecture

~~~text
Trace: POST /orders
  |
  +-- Span: API gateway
        |
        +-- Span: Identity / validate-token
        |
        +-- Span: Inventory / reserve-stock
        |
        +-- Span: Orders / insert-order
~~~

Each span belongs to one trace. A child span carries the same trace ID and points to its parent span ID. A real trace may include nested spans, asynchronous messaging, retries, and work that occurs on different machines.

## 4. Concepts explained

### Trace ID and span ID

A trace ID identifies the end-to-end operation. A span ID identifies one timed operation within the trace. Each span records its service, operation name, start time, end time, status, parent, and optional attributes.

### Parent-child relationships

The root span represents the incoming request. A service call creates a child span. A database query or external API call can create a nested span beneath that service operation. These relationships allow an engineer to understand which part of the request consumed time.

### Context propagation

The caller sends trace context with downstream HTTP requests or message headers. The W3C Trace Context standard defines the traceparent header format. The lab prints a simplified traceparent value with version, trace ID, parent span ID, and flags.

Production instrumentation should use an OpenTelemetry SDK and propagators rather than hand-building headers. Context must be extracted and injected at every relevant boundary.

### Sampling

Tracing every request can be expensive at high traffic volumes. Head-based sampling makes an early decision; tail-based sampling can retain traces based on their completed outcome or latency. Sampling policy should preserve useful error and slow-request evidence.

### Span attributes and privacy

Attributes add dimensions such as HTTP method, database operation, or a safe product code. Do not attach passwords, tokens, payment data, or unnecessary personal information. Use bounded attribute values and avoid huge event payloads.

## 5. File guide

| File | Purpose |
|---|---|
| day_114_distributed_tracing.py | Trace and span classes, duration validation, and propagation headers. |
| day_114_distributed_tracing.js | Node.js trace model using cryptographic random identifiers. |
| day_114_distributed_tracing.cpp | C++17 parent-child span storage and trace context output. |
| day_114_distributed_tracing.java | Java 17 trace and span classes with context propagation. |
| day_114_distributed_tracing.sql | PostgreSQL trace and span tables, foreign keys, JSONB attributes, and waterfall queries. |
| README.md | Trace concepts, architecture, run instructions, and production guidance. |

## 6. Run the programming examples

~~~bash
python day_114_distributed_tracing.py
node day_114_distributed_tracing.js
g++ -std=c++17 -Wall -Wextra -pedantic day_114_distributed_tracing.cpp -o day114
./day114
javac day_114_distributed_tracing.java
java Day114DistributedTracing
~~~

The output shows one root span and three child spans. It prints the trace context that would be propagated to a downstream service and calculates each operation's duration.

## 7. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_114_distributed_tracing.sql
~~~

The SQL inserts one trace and four spans, then returns a time-ordered span list and the longest operations. It uses a self-referencing foreign key for parent spans and a GIN index for JSONB attributes.

## 8. Validation and edge cases

The examples reject a span whose end precedes its start and repeated completion. Extend the model for unfinished spans, clock skew between machines, retries, span links for asynchronous work, duplicate trace context, and parent spans that arrive after child spans.

In real distributed tracing, timestamps from different hosts may not be perfectly synchronized. A trace waterfall should not be treated as a perfect global clock.

## 9. Practical exercises

1. Add a retry span under the Inventory service.
2. Add a database span under the Orders service.
3. Propagate context through a message queue header.
4. Add an error status and exception event to a failed span.
5. Identify the critical path when spans overlap in time.

## 10. Production considerations

Use OpenTelemetry APIs and auto-instrumentation where appropriate. Ensure HTTP and messaging context propagation. Choose a sampling strategy, set attribute limits, protect telemetry data, and configure trace retention. Keep trace IDs in structured logs so that operators can move from a log line to the full trace.

## 11. Learning outcome

After this lab, you should be able to explain trace and span identity, parent-child structure, trace context propagation, trace waterfall analysis, sampling, and the role of distributed tracing in diagnosing backend latency.
