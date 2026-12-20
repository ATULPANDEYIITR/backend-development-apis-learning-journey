#!/usr/bin/env python3
"""
Day 117 - High Availability
Models primary/standby health, replication lag, promotion, RPO, and RTO.
Run: python day_117_high_availability.py
"""
from dataclasses import dataclass
from typing import Optional


@dataclass
class Node:
    name: str
    role: str
    available: bool = True
    replication_lag_seconds: float = 0.0
    last_heartbeat_seconds_ago: float = 0.0


class Cluster:
    def __init__(self, nodes: list[Node]) -> None:
        if sum(node.role == "PRIMARY" for node in nodes) != 1:
            raise ValueError("A cluster must start with exactly one primary.")
        if len({node.name for node in nodes}) != len(nodes):
            raise ValueError("Node names must be unique.")
        self.nodes = nodes
        self.primary = next(node for node in nodes if node.role == "PRIMARY")

    def failover(self, max_lag_seconds: float, detection_seconds: float) -> tuple[Node, float, float]:
        if self.primary.available:
            raise RuntimeError("Failover is not required while the primary is healthy.")
        candidates = [
            node for node in self.nodes
            if node.available and node.role == "STANDBY"
            and node.replication_lag_seconds <= max_lag_seconds
        ]
        if not candidates:
            raise RuntimeError("No healthy standby satisfies the replication-lag limit.")
        # Prefer the standby with the least replication lag.
        promoted = min(candidates, key=lambda node: node.replication_lag_seconds)
        promoted.role = "PRIMARY"
        self.primary = promoted
        rpo = promoted.replication_lag_seconds
        rto = detection_seconds
        return promoted, rpo, rto

    def show(self) -> None:
        for node in self.nodes:
            print(f"{node.name:12} {node.role:8} available={node.available} "
                  f"lag={node.replication_lag_seconds:.1f}s")


def main() -> None:
    cluster = Cluster([
        Node("db-primary", "PRIMARY", available=False),
        Node("db-standby-a", "STANDBY", replication_lag_seconds=2.0),
        Node("db-standby-b", "STANDBY", replication_lag_seconds=0.5),
    ])
    print("Before failover:")
    cluster.show()
    promoted, rpo, rto = cluster.failover(max_lag_seconds=5, detection_seconds=12)
    print("\nPromoted:", promoted.name)
    print(f"Estimated RPO: {rpo:.1f} seconds of possible replication lag")
    print(f"Estimated RTO: {rto:.1f} seconds for failure detection in this model")
    print("\nAfter failover:")
    cluster.show()
    print("\nA production system also needs fencing, quorum/consensus, durable")
    print("replication, backups, restore tests, and a controlled failback plan.")


if __name__ == "__main__":
    main()
