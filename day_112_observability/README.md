# Day 112: Observability

## 1. Project overview

This lab introduces observability through structured logs, metrics, request correlation, and safe handling of sensitive fields. It follows an order request as it moves from the Orders API to the Inventory dependency.

The four programs emit structured log records, preserve a correlation identifier, redact credential-like fields, and calculate basic request counters. The PostgreSQL file stores structured events and metric samples for analysis.

## 2. Problem statement

A service can return an error without explaining where the failure occurred. A message such as "request failed" is not enough to connect an API request to a database call or a downstream service. Observability makes internal application behavior understandable from emitted evidence.

## 3. Architecture

~~~text
Client request
     |
     v
Orders API ---- correlation ID ----> Inventory service
     |                                      |
     +---- structured logs                 +---- structured logs
     +---- metrics                         +---- metrics
     +---- trace context                   +---- trace context
                |
                v
         Observability backend
       logs / metrics / traces
~~~

A correlation ID is a request-level identifier that can be placed in logs across services. A trace ID and spans provide a more formal model for distributed tracing, covered in Day 114.

## 4. Concepts explained

### Structured logging

A structured log is a record with stable fields such as timestamp, severity, service name, event name, correlation ID, and attributes. JSON is a common transport format. Stable fields allow machines to filter and aggregate events without parsing arbitrary sentences.

### Correlation IDs

Create or validate a request identifier at the system boundary and propagate it to downstream calls and messages. Do not trust an arbitrary client-supplied identifier without validating its format and length. Avoid using personal data or secrets as identifiers.

### Metrics

Metrics are numeric measurements collected over time. Counters increase, gauges move up and down, and histograms record distributions such as request duration. Useful backend metrics include request rate, error rate, latency, queue depth, connection-pool usage, and saturation.

### Logs, metrics, and traces

Logs explain individual events. Metrics show trends and aggregation. Traces show the path and duration of work across services. These signals answer different questions and become more useful when they share service and request context.

### Secret redaction

Do not log passwords, access tokens, refresh tokens, API keys, session cookies, or authorization headers. Redact sensitive fields before serialization. Production logging also needs access control, retention limits, encryption, and protection against log injection.

## 5. File guide

| File | Purpose |
|---|---|
| day_112_observability.py | JSON log emission, correlation ID, recursive redaction, and counters. |
| day_112_observability.js | Node.js structured logging and a small metrics registry. |
| day_112_observability.cpp | C++17 structured record output, field redaction, and route counters. |
| day_112_observability.java | Java 17 log records, redaction, and metrics aggregation. |
| day_112_observability.sql | PostgreSQL log-event and metric-sample tables, JSONB attributes, indexes, and analysis queries. |
| README.md | Observability concepts, run instructions, security guidance, and exercises. |

## 6. Run the programming examples

~~~bash
python day_112_observability.py
node day_112_observability.js
g++ -std=c++17 -Wall -Wextra -pedantic day_112_observability.cpp -o day112
./day112
javac day_112_observability.java
java Day112Observability
~~~

The output contains two related request events and a rejected authentication event. The authorization field is redacted. The metrics summary shows request and server-error counts for the Orders route.

## 7. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_112_observability.sql
~~~

The script creates structured log and metric tables. It demonstrates JSONB attributes, filtering by correlation ID, grouping request outcomes, and indexes for correlation lookup and attribute search.

## 8. Validation and edge cases

Extend the examples to validate client-supplied request IDs, prevent high-cardinality metric labels, normalize route templates, handle missing attributes, and redact nested secrets. Avoid recording raw request bodies by default.

## 9. Practical exercises

1. Add a database query event with the same correlation ID.
2. Add a request-duration histogram and calculate an approximate percentile.
3. Add environment, deployment version, and region fields.
4. Test redaction for nested objects and arrays.
5. Explain why user IDs and order IDs should not be metric labels with unbounded cardinality.

## 10. Production considerations

Use a maintained JSON logging library and OpenTelemetry instrumentation rather than hand-built record output. Export logs, metrics, and traces to controlled backends. Set retention and sampling policies. Monitor dropped telemetry and exporter failures. Avoid secrets and unnecessary personal information in telemetry.

## 11. Learning outcome

After completing this lab, you should be able to emit structured logs, propagate request context, create basic metrics, redact sensitive values, and explain how logs, metrics, and traces complement each other.
