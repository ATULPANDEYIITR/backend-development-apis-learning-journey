#!/usr/bin/env python3
"""
Day 111 - Reliability Engineering
Retry with backoff, circuit breaker, bulkhead isolation, and fallback behavior.
Run: python day_111_reliability_engineering.py

Time is simulated so the state transitions are repeatable without sleeping.
"""
from dataclasses import dataclass
from typing import Callable, Optional
import random


@dataclass
class RetryPolicy:
    max_attempts: int = 4
    base_delay_seconds: float = 0.5
    max_delay_seconds: float = 4.0

    def delays(self, seed: int = 7) -> list[float]:
        if self.max_attempts < 1 or self.base_delay_seconds < 0 or self.max_delay_seconds < 0:
            raise ValueError("Invalid retry policy.")
        rng = random.Random(seed)
        result = []
        for attempt in range(self.max_attempts - 1):
            cap = min(self.max_delay_seconds, self.base_delay_seconds * (2 ** attempt))
            result.append(round(rng.uniform(0, cap), 3))  # full jitter
        return result


class CircuitBreaker:
    def __init__(self, failure_threshold: int, reset_timeout: float) -> None:
        if failure_threshold < 1 or reset_timeout <= 0:
            raise ValueError("Threshold and reset timeout must be positive.")
        self.failure_threshold = failure_threshold
        self.reset_timeout = reset_timeout
        self.failures = 0
        self.state = "CLOSED"
        self.opened_at: Optional[float] = None

    def allow(self, now: float) -> bool:
        if self.state == "OPEN" and self.opened_at is not None:
            if now - self.opened_at >= self.reset_timeout:
                self.state = "HALF_OPEN"
                return True  # permit one trial request
            return False
        return self.state != "HALF_OPEN"

    def record_success(self) -> None:
        self.failures = 0
        self.state = "CLOSED"
        self.opened_at = None

    def record_failure(self, now: float) -> None:
        self.failures += 1
        if self.state == "HALF_OPEN" or self.failures >= self.failure_threshold:
            self.state = "OPEN"
            self.opened_at = now

    def status(self) -> str:
        return f"{self.state} (consecutive failures={self.failures})"


class Bulkhead:
    """A concurrency-slot model that isolates one dependency's resource budget."""
    def __init__(self, capacity: int) -> None:
        if capacity < 1:
            raise ValueError("Bulkhead capacity must be positive.")
        self.capacity = capacity
        self.in_flight = 0

    def acquire(self) -> bool:
        if self.in_flight >= self.capacity:
            return False
        self.in_flight += 1
        return True

    def release(self) -> None:
        if self.in_flight <= 0:
            raise RuntimeError("No bulkhead slot is currently held.")
        self.in_flight -= 1


def invoke_with_fallback(primary: Callable[[], str], fallback: str) -> str:
    try:
        return primary()
    except (TimeoutError, ConnectionError):
        return fallback


def main() -> None:
    policy = RetryPolicy()
    print("Retry delays with exponential backoff and full jitter:", policy.delays())

    breaker = CircuitBreaker(failure_threshold=2, reset_timeout=5.0)
    for now in (1.0, 2.0):
        if breaker.allow(now):
            breaker.record_failure(now)
        print("time", now, "breaker:", breaker.status())
    print("time 3.0 request allowed:", breaker.allow(3.0))
    print("time 7.1 request allowed:", breaker.allow(7.1), "state:", breaker.state)
    breaker.record_success()
    print("after successful trial:", breaker.status())

    bulkhead = Bulkhead(capacity=2)
    print("\nBulkhead acquisitions:", bulkhead.acquire(), bulkhead.acquire(), bulkhead.acquire())
    bulkhead.release()
    print("slot released; next acquisition:", bulkhead.acquire())

    result = invoke_with_fallback(lambda: (_ for _ in ()).throw(TimeoutError()),
                                  "cached response")
    print("\nGraceful degradation result:", result)


if __name__ == "__main__":
    main()
