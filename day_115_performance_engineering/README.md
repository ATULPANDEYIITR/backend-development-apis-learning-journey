# Day 115: Performance Engineering

## 1. Project overview

This lab introduces a measurement-first approach to backend performance. The programs compare linear search with indexed lookup, measure elapsed time, and inspect memory use. The PostgreSQL script loads a repeatable dataset and compares query plans with and without useful indexes.

## 2. Problem statement

A backend that is correct but slow can still fail its service objectives. Performance work should identify the actual bottleneck before changing code. Common bottlenecks include CPU-heavy application logic, excessive allocation, memory pressure, inefficient database queries, lock contention, network latency, and unbounded concurrency.

## 3. Architecture

~~~text
Request workload
     |
     v
Measure baseline
     |
     +--> CPU / call profile
     +--> memory allocation profile
     +--> database query plan
     +--> latency and throughput
     |
     v
Identify bottleneck
     |
     v
Change one factor
     |
     v
Re-measure correctness and performance
~~~

The example uses 20,000 customer records. A linear scan checks records in order. A hash index uses extra memory to provide average constant-time lookup under normal hash-table assumptions.

## 4. Concepts explained

### Profiling before optimization

Profiling attributes time or resource use to functions, methods, allocation sites, or database operations. A profiler helps find where work is performed; a benchmark compares a known operation under defined conditions. They answer related but different questions.

### CPU bottlenecks

CPU-bound work includes repeated parsing, inefficient algorithms, expensive serialization, compression, cryptographic work, and avoidable loops. Use a call profile or sampling profiler to identify hot paths. Improve algorithmic complexity before applying low-level tricks.

### Memory usage

Data structures trade memory for speed. Hash maps use extra memory for buckets and metadata. Large object graphs and unnecessary copies can increase garbage collection or allocator pressure. Measure retained memory and allocation rates under realistic workloads.

### Benchmark design

A benchmark should define its input size, data distribution, warm-up behavior, iteration count, and measurement environment. Keep results equivalent and verify correctness. Microbenchmarks can be misleading because CPU caches, JIT compilation, dead-code elimination, and background work influence results.

### Database bottlenecks

Use EXPLAIN and EXPLAIN ANALYZE to inspect scans, joins, row estimates, sorts, and actual execution time. BUFFERS helps show cache and I/O behavior. An index is not automatically faster: it costs storage and write work, and a sequential scan may be optimal for a large fraction of a table.

## 5. File guide

| File | Purpose |
|---|---|
| day_115_performance_engineering.py | Lookup comparison, perf_counter timing, and tracemalloc memory observation. |
| day_115_performance_engineering.js | Node.js performance timer and process heap measurement. |
| day_115_performance_engineering.cpp | C++17 chrono benchmark and container-size observations. |
| day_115_performance_engineering.java | Java 17 lookup comparison and heap estimate. |
| day_115_performance_engineering.sql | Generated customer data, EXPLAIN ANALYZE, BUFFERS, and relation sizing. |
| README.md | Profiling concepts, benchmark pitfalls, and exercises. |

## 6. Run the programming examples

~~~bash
python day_115_performance_engineering.py
python -m cProfile -s cumulative day_115_performance_engineering.py
node day_115_performance_engineering.js
g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_115_performance_engineering.cpp -o day115
./day115
javac day_115_performance_engineering.java
java Day115PerformanceEngineering
~~~

The exact timing results depend on CPU, memory, operating system, compiler, runtime, and system load. Compare repeated measurements rather than treating one run as a universal result.

## 7. Run the PostgreSQL example

~~~bash
createdb -U postgres backend_lab
psql -v ON_ERROR_STOP=1 -U postgres -d backend_lab -f day_115_performance_engineering.sql
~~~

The script creates 20,000 sample rows, analyzes the table, displays plans for primary-key and regional queries, creates a composite index, and reports table and index sizes.

## 8. Validation and edge cases

The programs verify that both lookup strategies return the same result. Extend tests for a missing key, first key, duplicate key, empty input, skewed access distributions, and larger datasets. Avoid benchmarking a data structure that does not match the actual read/write ratio.

## 9. Practical exercises

1. Benchmark the first, middle, last, and missing customer keys.
2. Compare a list scan with a hash map at 1,000, 20,000, and 1,000,000 records.
3. Add memory measurement before and after index construction.
4. Run EXPLAIN ANALYZE before and after a suitable index.
5. Profile a JSON serialization workload and identify its hot function.

## 10. Production considerations

Use py-spy or cProfile for Python, Node.js inspector or CPU profiles for Node, async-profiler or JFR for Java, and perf or compiler tooling for C++. Capture production-like inputs. Track latency percentiles and resource saturation. Roll out optimizations safely and verify that they do not reduce correctness or increase database write amplification.

## 11. Learning outcome

After this lab, you should be able to establish a performance baseline, compare algorithmic approaches, inspect memory use, understand query plans, and justify optimization with measurements rather than assumptions.
