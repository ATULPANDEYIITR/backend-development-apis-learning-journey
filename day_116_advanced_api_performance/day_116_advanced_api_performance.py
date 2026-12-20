#!/usr/bin/env python3
"""
Day 116 - Advanced API Performance
TTL/LRU cache, bounded connection pool, batching, and async concurrency.
Run: python day_116_advanced_api_performance.py
Standard library only.
"""
from collections import OrderedDict
from dataclasses import dataclass
import asyncio
from typing import Optional


class TTLCache:
    def __init__(self, capacity: int, ttl_seconds: float) -> None:
        if capacity < 1 or ttl_seconds <= 0:
            raise ValueError("Cache capacity and TTL must be positive.")
        self.capacity = capacity
        self.ttl_seconds = ttl_seconds
        self.items: OrderedDict[str, tuple[str, float]] = OrderedDict()

    def get(self, key: str, now: float) -> Optional[str]:
        item = self.items.get(key)
        if item is None:
            return None
        value, expires_at = item
        if now >= expires_at:
            del self.items[key]
            return None
        self.items.move_to_end(key)
        return value

    def put(self, key: str, value: str, now: float) -> None:
        self.items[key] = (value, now + self.ttl_seconds)
        self.items.move_to_end(key)
        while len(self.items) > self.capacity:
            self.items.popitem(last=False)

    def __len__(self) -> int:
        return len(self.items)


@dataclass
class Connection:
    connection_id: int
    in_use: bool = False


class ConnectionPool:
    def __init__(self, size: int) -> None:
        if size < 1:
            raise ValueError("Pool size must be positive.")
        self.connections = [Connection(i + 1) for i in range(size)]

    def acquire(self) -> Optional[Connection]:
        for connection in self.connections:
            if not connection.in_use:
                connection.in_use = True
                return connection
        return None

    def release(self, connection: Connection) -> None:
        if connection not in self.connections or not connection.in_use:
            raise RuntimeError("Connection is unknown or not leased.")
        connection.in_use = False


async def fetch_item(item_id: int, semaphore: asyncio.Semaphore) -> str:
    async with semaphore:
        # Represents waiting for an asynchronous HTTP/database operation.
        await asyncio.sleep(0.01)
        return f"item-{item_id}"


async def fetch_batch(item_ids: list[int], concurrency: int) -> list[str]:
    if concurrency < 1:
        raise ValueError("Concurrency must be positive.")
    semaphore = asyncio.Semaphore(concurrency)
    return await asyncio.gather(*(fetch_item(item_id, semaphore) for item_id in item_ids))


async def main_async() -> None:
    cache = TTLCache(capacity=2, ttl_seconds=10)
    cache.put("product:1", "Keyboard", now=100)
    print("Cache hit:", cache.get("product:1", now=105))
    print("Expired entry:", cache.get("product:1", now=111))
    cache.put("product:2", "Mouse", now=112)
    cache.put("product:3", "Monitor", now=112)
    cache.put("product:4", "Dock", now=112)
    print("LRU capacity after eviction:", len(cache), "keys:", list(cache.items))

    pool = ConnectionPool(size=2)
    first, second = pool.acquire(), pool.acquire()
    print("Pool leases:", first.connection_id, second.connection_id)
    print("Third acquisition while full:", pool.acquire())
    pool.release(first)
    print("Acquired after release:", pool.acquire().connection_id)

    results = await fetch_batch([1, 2, 3, 4, 5], concurrency=2)
    print("Batched async results:", results)


if __name__ == "__main__":
    asyncio.run(main_async())
