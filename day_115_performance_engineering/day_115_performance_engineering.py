#!/usr/bin/env python3
"""
Day 115 - Performance Engineering
Compares lookup strategies and measures elapsed time and traced memory.
Run: python day_115_performance_engineering.py
For a call profile: python -m cProfile -s cumulative day_115_performance_engineering.py
"""
from time import perf_counter
import tracemalloc


def linear_lookup(records: list[tuple[int, str]], target: int) -> str | None:
    for key, value in records:
        if key == target:
            return value
    return None


def indexed_lookup(index: dict[int, str], target: int) -> str | None:
    return index.get(target)


def benchmark(label, operation, iterations: int = 5000) -> float:
    started = perf_counter()
    for _ in range(iterations):
        operation()
    elapsed_ms = (perf_counter() - started) * 1000
    print(f"{label}: {elapsed_ms:.3f} ms for {iterations:,} iterations")
    return elapsed_ms


def main() -> None:
    records = [(number, f"customer-{number}") for number in range(20_000)]
    index = dict(records)
    target = 19_999

    assert linear_lookup(records, target) == indexed_lookup(index, target)
    tracemalloc.start()
    benchmark("Linear scan", lambda: linear_lookup(records, target))
    benchmark("Hash lookup", lambda: indexed_lookup(index, target))
    current_bytes, peak_bytes = tracemalloc.get_traced_memory()
    tracemalloc.stop()

    print(f"Current traced memory: {current_bytes:,} bytes")
    print(f"Peak traced memory: {peak_bytes:,} bytes")
    print("Complexity: linear scan O(n); average hash lookup O(1).")
    print("The dictionary uses additional memory to reduce lookup work.")
    print("Benchmark values vary by machine, interpreter, warm-up, and workload.")


if __name__ == "__main__":
    main()
