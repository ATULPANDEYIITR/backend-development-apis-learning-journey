#!/usr/bin/env python3
"""
Day 118 - System Design
URL shortener model, base-62 identifiers, capacity estimation, and design trade-offs.
Run: python day_118_system_design.py
"""
from dataclasses import dataclass
from math import ceil
from typing import Dict


ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"


def encode_base62(number: int) -> str:
    if number < 0:
        raise ValueError("Identifier cannot be negative.")
    if number == 0:
        return ALPHABET[0]
    encoded = []
    while number:
        number, remainder = divmod(number, 62)
        encoded.append(ALPHABET[remainder])
    return "".join(reversed(encoded))


@dataclass(frozen=True)
class CapacityPlan:
    reads_per_second: int
    writes_per_second: int
    average_record_bytes: int
    retention_days: int
    peak_factor: float = 3.0

    def estimate(self) -> dict:
        if min(self.reads_per_second, self.writes_per_second,
               self.average_record_bytes, self.retention_days) <= 0:
            raise ValueError("Rates, record size, and retention must be positive.")
        daily_writes = self.writes_per_second * 86400
        storage_bytes = daily_writes * self.retention_days * self.average_record_bytes
        return {
            "daily_writes": daily_writes,
            "peak_read_rps": ceil(self.reads_per_second * self.peak_factor),
            "peak_write_rps": ceil(self.writes_per_second * self.peak_factor),
            "raw_storage_gb": round(storage_bytes / (1024 ** 3), 3),
        }


class ShortUrlService:
    def __init__(self, domain: str) -> None:
        if not domain.startswith("https://"):
            raise ValueError("Use an HTTPS public domain.")
        self.domain = domain.rstrip("/")
        self.next_id = 1000
        self.by_code: Dict[str, str] = {}
        self.by_url: Dict[str, str] = {}

    def create(self, long_url: str) -> str:
        if not long_url.startswith(("https://", "http://")):
            raise ValueError("Long URL must be an absolute HTTP(S) URL.")
        if long_url in self.by_url:
            return self.domain + "/" + self.by_url[long_url]
        code = encode_base62(self.next_id)
        self.next_id += 1
        self.by_code[code] = long_url
        self.by_url[long_url] = code
        return self.domain + "/" + code

    def redirect_target(self, code: str) -> str:
        try:
            return self.by_code[code]
        except KeyError as exc:
            raise LookupError("Short code does not exist.") from exc


def main() -> None:
    service = ShortUrlService("https://s.example")
    first = service.create("https://example.com/articles/backend-design")
    repeated = service.create("https://example.com/articles/backend-design")
    print("Created:", first)
    print("Idempotent repeat:", repeated)
    code = first.rsplit("/", 1)[1]
    print("Redirect target:", service.redirect_target(code))
    print("Capacity estimate:", CapacityPlan(
        reads_per_second=5000, writes_per_second=100, average_record_bytes=500,
        retention_days=365
    ).estimate())
    print("\nSystem-design reminder: state assumptions, estimate scale, define APIs,")
    print("choose storage, identify failure modes, and explain trade-offs.")


if __name__ == "__main__":
    main()
