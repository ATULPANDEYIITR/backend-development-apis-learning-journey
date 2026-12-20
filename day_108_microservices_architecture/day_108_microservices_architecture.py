#!/usr/bin/env python3
"""
Day 108 - Microservices Architecture
Standard-library service registry and dependency-graph simulator.

The example models service ownership and discovery. It deliberately does not
pretend that an in-memory registry is a production service-discovery system.
Run: python day_108_microservices_architecture.py
"""
from dataclasses import dataclass
from collections import deque
from typing import Dict, List, Set


@dataclass(frozen=True)
class Service:
    name: str
    base_url: str
    owner: str
    dependencies: tuple[str, ...] = ()

    def validate(self) -> None:
        if not self.name or not self.name.replace("-", "").isalnum():
            raise ValueError("Service name must be a non-empty alphanumeric name.")
        if not self.base_url.startswith(("http://", "https://")):
            raise ValueError("Service URL must use HTTP or HTTPS.")
        if not self.owner.strip():
            raise ValueError("Every service must have an owning team.")


class ServiceRegistry:
    """A small local model of a registry keyed by logical service name."""
    def __init__(self) -> None:
        self._services: Dict[str, Service] = {}

    def register(self, service: Service) -> None:
        service.validate()
        if service.name in self._services:
            raise ValueError(f"Duplicate service registration: {service.name}")
        self._services[service.name] = service

    def resolve(self, name: str) -> str:
        try:
            return self._services[name].base_url
        except KeyError as exc:
            raise LookupError(f"Service is not registered: {name}") from exc

    def validate_dependencies(self) -> List[str]:
        errors: List[str] = []
        for service in self._services.values():
            for dependency in service.dependencies:
                if dependency not in self._services:
                    errors.append(f"{service.name} depends on unknown service {dependency}")
        return errors

    def call_plan(self, start: str) -> List[str]:
        """Return dependency-first order and reject cycles."""
        if start not in self._services:
            raise LookupError(start)
        visiting: Set[str] = set()
        visited: Set[str] = set()
        order: List[str] = []

        def visit(name: str) -> None:
            if name in visiting:
                raise ValueError(f"Dependency cycle detected at {name}")
            if name in visited:
                return
            if name not in self._services:
                raise LookupError(f"Unknown dependency: {name}")
            visiting.add(name)
            for dep in self._services[name].dependencies:
                visit(dep)
            visiting.remove(name)
            visited.add(name)
            order.append(name)

        visit(start)
        return order

    def summary(self) -> None:
        for service in sorted(self._services.values(), key=lambda item: item.name):
            print(f"{service.name:10} {service.base_url:30} owner={service.owner}")


def main() -> None:
    registry = ServiceRegistry()
    registry.register(Service("identity", "http://identity:8000", "Platform", ()))
    registry.register(Service("catalog", "http://catalog:8000", "Commerce", ("identity",)))
    registry.register(Service("inventory", "http://inventory:8000", "Operations", ()))
    registry.register(Service("orders", "http://orders:8000", "Commerce", ("identity", "catalog", "inventory")))

    print("SERVICE REGISTRY")
    registry.summary()
    print("\nDiscovery: orders ->", registry.resolve("orders"))
    errors = registry.validate_dependencies()
    print("Dependency validation:", "valid" if not errors else errors)
    print("Dependency-first startup/call plan:", " -> ".join(registry.call_plan("orders")))

    # A missing dependency is a configuration error, not a reason to guess a URL.
    try:
        registry.resolve("payments")
    except LookupError as error:
        print("Expected discovery failure:", error)

    print("\nArchitecture lesson: keep service contracts explicit, calls bounded by")
    print("timeouts, and cross-service workflows resilient to partial failure.")


if __name__ == "__main__":
    main()
