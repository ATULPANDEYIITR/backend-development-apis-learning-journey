#!/usr/bin/env python3
"""
Load Balancing Simulator
Features:
- Horizontal scaling (add/remove servers)
- Health checks
- Round-robin load balancing
- Least-connections load balancing
- Weighted round-robin load balancing
- Connection tracking
- Server draining and recovery
- Input validation and error handling

Compatible with Python 3.9+
"""

from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
from threading import RLock
from typing import Dict, List, Optional
import itertools
import random


class Algorithm(Enum):
    ROUND_ROBIN = "round_robin"
    LEAST_CONNECTIONS = "least_connections"
    WEIGHTED_ROUND_ROBIN = "weighted_round_robin"


@dataclass
class Server:
    server_id: str
    address: str
    weight: int = 1
    healthy: bool = True
    active_connections: int = 0
    total_requests: int = 0
    draining: bool = False

    def __post_init__(self):
        if not self.server_id.strip():
            raise ValueError("Server ID cannot be empty.")

        if not self.address.strip():
            raise ValueError("Server address cannot be empty.")

        if self.weight <= 0:
            raise ValueError("Server weight must be positive.")


class LoadBalancer:
    def __init__(self, algorithm: Algorithm = Algorithm.ROUND_ROBIN):
        self.algorithm = algorithm
        self.servers: Dict[str, Server] = {}
        self._lock = RLock()
        self._round_robin_counter = itertools.count()
        self._weighted_counter = 0
        self._random = random.Random(42)

    def add_server(self, server: Server) -> None:
        with self._lock:
            if server.server_id in self.servers:
                raise ValueError("Server already exists.")

            self.servers[server.server_id] = server
            print(f"Added server: {server.server_id}")

    def remove_server(self, server_id: str) -> None:
        with self._lock:
            server = self._get_server(server_id)

            if server.active_connections > 0:
                server.draining = True
                print(f"Server {server_id} marked for draining.")
                return

            del self.servers[server_id]
            print(f"Removed server: {server_id}")

    def _get_server(self, server_id: str) -> Server:
        server = self.servers.get(server_id)

        if server is None:
            raise ValueError(f"Unknown server: {server_id}")

        return server

    def health_check(self, server_id: str, healthy: bool) -> None:
        with self._lock:
            server = self._get_server(server_id)
            server.healthy = bool(healthy)

            print(
                f"Health check: {server_id} -> "
                f"{'HEALTHY' if healthy else 'UNHEALTHY'}"
            )

    def health_check_all(self) -> None:
        with self._lock:
            for server in self.servers.values():
                if not server.healthy:
                    continue

                if server.draining:
                    continue

                print(f"Health check passed: {server.server_id}")

    def _available_servers(self) -> List[Server]:
        return sorted(
            (
                server
                for server in self.servers.values()
                if server.healthy and not server.draining
            ),
            key=lambda server: server.server_id
        )

    def _select_round_robin(self, servers: List[Server]) -> Server:
        index = next(self._round_robin_counter) % len(servers)
        return servers[index]

    def _select_least_connections(self, servers: List[Server]) -> Server:
        return min(
            servers,
            key=lambda server: (
                server.active_connections,
                server.total_requests,
                server.server_id
            )
        )

    def _select_weighted_round_robin(
        self,
        servers: List[Server]
    ) -> Server:
        total_weight = sum(server.weight for server in servers)

        position = self._weighted_counter % total_weight
        self._weighted_counter += 1

        for server in servers:
            if position < server.weight:
                return server

            position -= server.weight

        raise RuntimeError("Weighted selection failed.")

    def select_server(self) -> Server:
        with self._lock:
            available = self._available_servers()

            if not available:
                raise RuntimeError("No healthy servers available.")

            if self.algorithm == Algorithm.ROUND_ROBIN:
                return self._select_round_robin(available)

            if self.algorithm == Algorithm.LEAST_CONNECTIONS:
                return self._select_least_connections(available)

            if self.algorithm == Algorithm.WEIGHTED_ROUND_ROBIN:
                return self._select_weighted_round_robin(available)

            raise ValueError("Unsupported load-balancing algorithm.")

    def dispatch_request(self) -> Server:
        with self._lock:
            server = self.select_server()

            server.active_connections += 1
            server.total_requests += 1

            print(
                f"Request routed to {server.server_id} "
                f"({server.address})"
            )

            return server

    def complete_request(self, server_id: str) -> None:
        with self._lock:
            server = self._get_server(server_id)

            if server.active_connections <= 0:
                raise ValueError("No active connection to complete.")

            server.active_connections -= 1

            if server.draining and server.active_connections == 0:
                del self.servers[server_id]
                print(f"Drained server removed: {server_id}")

    def scale_out(self, server: Server) -> None:
        self.add_server(server)

    def scale_in(self, server_id: str) -> None:
        self.remove_server(server_id)

    def status(self) -> None:
        with self._lock:
            print("\nLOAD BALANCER STATUS")
            print("-" * 75)

            for server in sorted(
                self.servers.values(),
                key=lambda item: item.server_id
            ):
                print(
                    f"ID={server.server_id} | "
                    f"Address={server.address} | "
                    f"Healthy={server.healthy} | "
                    f"Connections={server.active_connections} | "
                    f"Requests={server.total_requests} | "
                    f"Weight={server.weight} | "
                    f"Draining={server.draining}"
                )

            print("-" * 75)


def demonstrate() -> None:
    balancer = LoadBalancer(Algorithm.ROUND_ROBIN)

    balancer.add_server(Server("S1", "10.0.0.1:8080", weight=3))
    balancer.add_server(Server("S2", "10.0.0.2:8080", weight=2))
    balancer.add_server(Server("S3", "10.0.0.3:8080", weight=1))

    print("\nROUND ROBIN")
    connections = []

    for _ in range(6):
        connections.append(balancer.dispatch_request())

    balancer.status()

    print("\nCOMPLETING REQUESTS")
    for server in connections:
        balancer.complete_request(server.server_id)

    print("\nHEALTH CHECK")
    balancer.health_check("S2", False)

    balancer.algorithm = Algorithm.LEAST_CONNECTIONS

    print("\nLEAST CONNECTIONS")
    connections = []

    for _ in range(5):
        connections.append(balancer.dispatch_request())

    balancer.status()

    print("\nHORIZONTAL SCALING OUT")
    balancer.scale_out(Server("S4", "10.0.0.4:8080", weight=2))

    balancer.health_check("S2", True)

    print("\nWEIGHTED ROUND ROBIN")
    balancer.algorithm = Algorithm.WEIGHTED_ROUND_ROBIN

    for _ in range(6):
        server = balancer.dispatch_request()
        balancer.complete_request(server.server_id)

    print("\nHORIZONTAL SCALING IN")
    balancer.scale_in("S4")

    for server in connections:
        balancer.complete_request(server.server_id)

    balancer.status()


if __name__ == "__main__":
    try:
        demonstrate()
    except (ValueError, RuntimeError) as error:
        print(f"Load balancer error: {error}")
