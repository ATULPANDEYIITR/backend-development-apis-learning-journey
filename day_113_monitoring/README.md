# Day 113: Monitoring

## 1. Project overview

This lab builds a small monitoring pipeline for a backend API. It calculates request throughput, p50 and p95 latency, server-error rate, and concurrency saturation. It then evaluates those measurements against alert thresholds.

The samples are deliberately small and deterministic. A real monitoring backend receives time-series samples continuously and calculates rates over rolling windows.

## 2. Problem statement

A service can be running while users experience slow requests or errors. CPU and memory graphs alone do not reveal whether users can complete important operations. Monitoring should connect system health to service behavior and provide actionable alerts.

## 3. Architecture

~~~text
Backend API
   |
   +--> request count
   +--> request duration
   +--> response status
   +--> active work / capacity
             |
             v
        Metrics exporter
             |
             v
       Time-series store
             |
       +-----+------+
       |            |
    Dashboard     Alert rules
                    |
                 On-call
~~~

## 4. Concepts explained

### Service level indicators

An SLI is a measured indicator of service behavior. Examples include request success ratio, latency, throughput, and freshness. An SLI must have a clear definition, scope, and measurement window.

### Service level objectives

An SLO is a target for an SLI over a period. For example, a service may target 99.9% successful requests over a 30-day window, or a p95 latency below a defined threshold for a short rolling window. An SLO is not the same thing as an alert threshold.

### Latency percentiles

The median (p50) describes the middle observation. The p95 indicates that 95% of observed requests were at or below that value using the selected percentile convention. Averages can hide slow tails, so backend teams commonly inspect p50, p95, and p99 together.

The small examples use a nearest-rank percentile calculation. Monitoring systems may use histogram buckets or streaming approximations, which can produce slightly different results.

### Throughput and error rate

Throughput is the number of operations completed per unit time. Error rate is the proportion of requests that meet a defined failure condition. Do not blindly count every 4xx response as a service failure; client validation errors and authentication failures may be expected product behavior.

### Saturation

Saturation measures how close a constrained resource is to its capacity. Examples include worker pools, database connections, CPU, memory, queue depth, and file descriptors. High saturation is often an early warning that latency may rise.

### Alert quality

Alerts should be tied to user impact or a meaningful risk. Use persistence windows, severity levels, runbooks, and ownership. Avoid paging on every brief spike or on a metric that nobody can act on.

## 5. File guide

| File | Purpose |
|---|---|
| day_113_monitoring.py | Monitoring sample model, percentile calculation, report, and alert rules. |
| day_113_monitoring.js | Equivalent Node.js monitoring implementation. |
| day_113_monitoring.cpp | C++17 calculations for throughput, latency, errors, and saturation. |
| day_113_monitoring.java | Java 17 monitoring report and threshold evaluation. |
| day_113_monitoring.sql | PostgreSQL metric samples, SLO definitions, percentile query, and alert records. |
| README.md | SLI/SLO definitions, dashboards, alerting, and run instructions. |

## 6. Run the programming examples

~~~bash
python day_113_monitoring.py
node day_113_monitoring.js
g++ -std=c++17 -Wall -Wextra -pedantic day_113_monitoring.cpp -o day113
./day113
javac day_113_monitoring.java
java Day113Monitoring
~~~

The report includes six requests in a ten-second window. The slow responses and server errors cause latency and error alerts; peak concurrency also crosses the configured saturation threshold.

## 7. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_113_monitoring.sql
~~~

The SQL script stores request observations, service objectives, and alert events. It uses percentile_cont to calculate latency percentiles and filtered aggregation to compute server-error rate.

## 8. Validation and edge cases

The examples reject negative latency, zero capacity, empty windows, and invalid percentile values. Consider missing samples, counter resets, delayed telemetry, clock skew, high-cardinality labels, and different routes with different traffic volume.

## 9. Practical exercises

1. Add p99 latency and compare it with p95.
2. Calculate availability using only requests that should count toward the SLO.
3. Add queue depth and database-pool saturation.
4. Define a five-minute alert persistence window.
5. Design a dashboard for checkout availability and another for internal dependency health.

## 10. Production considerations

Use Prometheus-compatible metrics or a managed time-series platform. Define histogram buckets deliberately. Keep labels bounded and avoid unique user or order IDs as metric dimensions. Use recording rules for expensive calculations. Tie paging alerts to an error budget or user-visible symptom, and document the response steps.

## 11. Learning outcome

After this lab, you should be able to calculate and interpret common backend SLIs, describe SLOs, build alert thresholds, and explain why latency tails, errors, throughput, and saturation belong on service dashboards.
