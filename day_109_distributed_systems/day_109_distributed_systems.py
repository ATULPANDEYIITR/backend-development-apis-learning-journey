#!/usr/bin/env python3
"""
Day 109 - Distributed Systems
A deterministic three-replica model for consistency, availability, and quorum.

This is a teaching simulation, not a consensus protocol. It omits leader
election, durable logs, epochs, and network timing.
Run: python day_109_distributed_systems.py
"""
from dataclasses import dataclass
from typing import List, Optional


@dataclass
class Replica:
    name: str
    available: bool = True
    value: str = "initial"
    version: int = 0


class ReplicatedStore:
    def __init__(self, names: List[str]) -> None:
        if len(names) < 3 or len(set(names)) != len(names):
            raise ValueError("Use at least three uniquely named replicas.")
        self.replicas = [Replica(name) for name in names]

    def set_available(self, name: str, available: bool) -> None:
        replica = self._find(name)
        replica.available = available

    def _find(self, name: str) -> Replica:
        for replica in self.replicas:
            if replica.name == name:
                return replica
        raise KeyError(f"Unknown replica: {name}")

    def write(self, value: str, write_quorum: int) -> int:
        reachable = [r for r in self.replicas if r.available]
        if not 1 <= write_quorum <= len(self.replicas):
            raise ValueError("Write quorum is outside the replica count.")
        if len(reachable) < write_quorum:
            raise ConnectionError("Write quorum is unavailable; write rejected.")
        version = max(r.version for r in self.replicas) + 1
        # This educational model applies the write to every reachable replica.
        for replica in reachable:
            replica.value = value
            replica.version = version
        return version

    def read(self, consistency: str, read_quorum: int = 1) -> Optional[tuple[str, int]]:
        reachable = [r for r in self.replicas if r.available]
        if not reachable:
            raise ConnectionError("No replica is reachable.")
        if consistency == "quorum":
            if len(reachable) < read_quorum:
                raise ConnectionError("Read quorum is unavailable.")
            # A real quorum protocol must reconcile versions and establish
            # the required intersection with write quorums.
            chosen = max(reachable, key=lambda r: r.version)
        elif consistency == "local":
            chosen = reachable[0]
        else:
            raise ValueError("Consistency must be 'local' or 'quorum'.")
        return chosen.value, chosen.version

    def show(self) -> None:
        for r in self.replicas:
            status = "UP" if r.available else "PARTITIONED"
            print(f"{r.name}: {status:11} value={r.value!r:12} version={r.version}")


def main() -> None:
    store = ReplicatedStore(["replica-a", "replica-b", "replica-c"])
    store.write("profile-v1", write_quorum=2)
    print("Initial replicated state:")
    store.show()

    store.set_available("replica-c", False)
    print("\nNetwork partition: replica-c is unreachable.")
    store.write("profile-v2", write_quorum=2)
    print("Quorum read:", store.read("quorum", read_quorum=2))
    print("Local read:", store.read("local"))
    store.show()

    # With only one replica available, a majority write cannot be confirmed.
    store.set_available("replica-a", False)
    try:
        store.write("profile-v3", write_quorum=2)
    except ConnectionError as error:
        print("\nConsistency-oriented write rejected:", error)
    print("Availability-oriented local read:", store.read("local"))

    print("\nCAP reminder: during a partition, a system must decide whether")
    print("to reject some operations to preserve consistency or accept local")
    print("operations that may expose stale or conflicting state.")


if __name__ == "__main__":
    main()
