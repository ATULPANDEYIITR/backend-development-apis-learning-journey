#!/usr/bin/env python3
"""
Docker Compose Multi-Container Application Simulator

Models:
- Multi-container application services
- Service dependencies and startup ordering
- Health-check-based readiness
- Environment variables and interpolation
- Profiles and restart policies
- Dependency failure propagation
- Service lifecycle and shutdown
- Configuration validation
- Deployment reporting

Uses Python standard-library modules only.
"""

from __future__ import annotations

import json
import os
import re
import sys
from dataclasses import dataclass, field, asdict
from enum import Enum
from pathlib import Path
from collections import defaultdict, deque
from typing import Optional


class ComposeError(Exception):
    """Base exception for orchestration errors."""


class ConfigurationError(ComposeError):
    pass


class DependencyError(ComposeError):
    pass


class ServiceState(str, Enum):
    CREATED = "created"
    STARTING = "starting"
    RUNNING = "running"
    HEALTHY = "healthy"
    UNHEALTHY = "unhealthy"
    STOPPING = "stopping"
    STOPPED = "stopped"
    FAILED = "failed"


class DependencyCondition(str, Enum):
    STARTED = "service_started"
    HEALTHY = "service_healthy"
    COMPLETED = "service_completed_successfully"


class RestartPolicy(str, Enum):
    NO = "no"
    ALWAYS = "always"
    ON_FAILURE = "on-failure"
    UNLESS_STOPPED = "unless-stopped"


@dataclass(frozen=True)
class Dependency:
    service: str
    condition: DependencyCondition = DependencyCondition.STARTED


@dataclass
class HealthCheck:
    interval_seconds: int = 5
    retries: int = 3
    start_period_seconds: int = 0
    test_command: str = "check"

    def validate(self) -> None:
        if self.interval_seconds <= 0:
            raise ConfigurationError("Health-check interval must be positive")
        if self.retries <= 0:
            raise ConfigurationError("Health-check retries must be positive")
        if self.start_period_seconds < 0:
            raise ConfigurationError("Start period cannot be negative")


@dataclass
class Service:
    name: str
    image: str
    container_port: Optional[int] = None
    host_port: Optional[int] = None
    dependencies: list[Dependency] = field(default_factory=list)
    environment: dict[str, str] = field(default_factory=dict)
    profiles: set[str] = field(default_factory=set)
    healthcheck: Optional[HealthCheck] = None
    restart: RestartPolicy = RestartPolicy.NO
    command: Optional[str] = None
    state: ServiceState = ServiceState.CREATED
    failure_reason: Optional[str] = None
    health_failures: int = 0

    def validate(self) -> None:
        if not self.name or not re.fullmatch(r"[a-zA-Z0-9_-]+", self.name):
            raise ConfigurationError(f"Invalid service name: {self.name!r}")

        if not self.image.strip():
            raise ConfigurationError(f"Image missing for {self.name}")

        for port in (self.container_port, self.host_port):
            if port is not None and not 1 <= port <= 65535:
                raise ConfigurationError(f"Invalid port in {self.name}")

        if self.healthcheck:
            self.healthcheck.validate()

        if self.container_port is None and self.host_port is not None:
            raise ConfigurationError(
                f"{self.name}: host port requires a container port"
            )


@dataclass
class ComposeProject:
    name: str
    services: dict[str, Service]
    environment: dict[str, str] = field(default_factory=dict)
    events: list[dict] = field(default_factory=list)

    def log(self, event: str, service: str, details: str = "") -> None:
        self.events.append({
            "sequence": len(self.events) + 1,
            "event": event,
            "service": service,
            "details": details,
        })

    def validate(self) -> None:
        if not self.name:
            raise ConfigurationError("Project name cannot be empty")

        if not self.services:
            raise ConfigurationError("Project must contain services")

        host_ports: dict[int, str] = {}

        for name, service in self.services.items():
            if name != service.name:
                raise ConfigurationError(
                    f"Service key {name} does not match its name"
                )

            service.validate()

            if service.host_port is not None:
                if service.host_port in host_ports:
                    raise ConfigurationError(
                        f"Host port {service.host_port} is shared by "
                        f"{host_ports[service.host_port]} and {name}"
                    )
                host_ports[service.host_port] = name

            for dependency in service.dependencies:
                if dependency.service not in self.services:
                    raise DependencyError(
                        f"{name} depends on missing service "
                        f"{dependency.service}"
                    )

                if dependency.service == name:
                    raise DependencyError(
                        f"{name} cannot depend on itself"
                    )

        self.startup_order()

    def startup_order(self, enabled_profiles: Optional[set[str]] = None):
        """
        Kahn's topological sorting algorithm.
        Detects dependency cycles in O(V + E).
        """
        enabled_profiles = enabled_profiles or set()

        active = {
            name for name, service in self.services.items()
            if not service.profiles or service.profiles & enabled_profiles
        }

        graph = defaultdict(list)
        indegree = {name: 0 for name in active}

        for name in active:
            for dependency in self.services[name].dependencies:
                if dependency.service not in active:
                    raise DependencyError(
                        f"{name} requires inactive service "
                        f"{dependency.service}"
                    )

                graph[dependency.service].append(name)
                indegree[name] += 1

        queue = deque(
            sorted(name for name, degree in indegree.items() if degree == 0)
        )

        order = []

        while queue:
            current = queue.popleft()
            order.append(current)

            for dependent in graph[current]:
                indegree[dependent] -= 1
                if indegree[dependent] == 0:
                    queue.append(dependent)

        if len(order) != len(active):
            raise DependencyError("Circular service dependency detected")

        return order

    def resolve_environment(self, values: dict[str, str]) -> dict[str, str]:
        """
        Supports ${NAME}, ${NAME:-default}, and ${NAME:?message}.
        Values are resolved from the supplied environment and project values.
        """
        available = {**self.environment, **values}
        pattern = re.compile(r"\$\{([A-Za-z_][A-Za-z0-9_]*)(?::([-?])(.*?))?\}")

        def replace(match):
            key, operator, argument = match.groups()
            value = available.get(key)

            if value is not None and value != "":
                return value

            if operator == "-":
                return argument

            if operator == "?":
                raise ConfigurationError(
                    argument or f"Required variable {key} is missing"
                )

            if value is None:
                raise ConfigurationError(
                    f"Environment variable {key} is not defined"
                )

            return value

        return {
            key: pattern.sub(replace, str(value))
            for key, value in values.items()
        }

    def start(self, enabled_profiles: Optional[set[str]] = None) -> None:
        self.validate()
        order = self.startup_order(enabled_profiles)

        print(f"\nStarting project: {self.name}")

        for name in order:
            service = self.services[name]

            for dependency in service.dependencies:
                parent = self.services[dependency.service]

                if dependency.condition == DependencyCondition.STARTED:
                    acceptable = parent.state in (
                        ServiceState.STARTING,
                        ServiceState.RUNNING,
                        ServiceState.HEALTHY,
                    )
                elif dependency.condition == DependencyCondition.HEALTHY:
                    acceptable = parent.state == ServiceState.HEALTHY
                else:
                    acceptable = parent.state == ServiceState.STOPPED

                if not acceptable:
                    service.state = ServiceState.FAILED
                    service.failure_reason = (
                        f"Dependency {dependency.service} "
                        f"did not satisfy {dependency.condition.value}"
                    )
                    self.log("start_failed", name, service.failure_reason)
                    raise DependencyError(service.failure_reason)

            service.state = ServiceState.STARTING
            self.log("starting", name, service.image)

            print(f"  STARTING  {name} ({service.image})")

            # The simulator assumes a successful container start.
            service.state = ServiceState.RUNNING
            self.log("running", name)

            if service.healthcheck:
                service.state = ServiceState.HEALTHY
                self.log(
                    "healthy",
                    name,
                    service.healthcheck.test_command
                )

            print(f"  RUNNING   {name}")

        print("Project startup completed.")

    def report(self) -> dict:
        return {
            "project": self.name,
            "services": {
                name: {
                    "image": service.image,
                    "state": service.state.value,
                    "host_port": service.host_port,
                    "container_port": service.container_port,
                    "dependencies": [
                        {
                            "service": dependency.service,
                            "condition": dependency.condition.value,
                        }
                        for dependency in service.dependencies
                    ],
                    "failure_reason": service.failure_reason,
                }
                for name, service in self.services.items()
            },
            "events": self.events,
        }

    def stop(self) -> None:
        """
        Reverse startup order so dependants stop before dependencies.
        """
        order = self.startup_order()

        print(f"\nStopping project: {self.name}")

        for name in reversed(order):
            service = self.services[name]

            if service.state in (
                ServiceState.RUNNING,
                ServiceState.HEALTHY,
                ServiceState.UNHEALTHY,
                ServiceState.FAILED,
            ):
                service.state = ServiceState.STOPPING
                self.log("stopping", name)
                service.state = ServiceState.STOPPED
                self.log("stopped", name)
                print(f"  STOPPED   {name}")


def load_environment_file(path: Path) -> dict[str, str]:
    """Load a simple KEY=VALUE environment file."""
    if not path.exists():
        raise ConfigurationError(f"Environment file not found: {path}")

    result = {}

    for line_number, raw_line in enumerate(
        path.read_text(encoding="utf-8").splitlines(), start=1
    ):
        line = raw_line.strip()

        if not line or line.startswith("#"):
            continue

        if "=" not in line:
            raise ConfigurationError(
                f"Invalid environment entry at line {line_number}"
            )

        key, value = line.split("=", 1)
        key = key.strip()

        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
            raise ConfigurationError(
                f"Invalid environment variable at line {line_number}"
            )

        result[key] = value.strip().strip("'\"")

    return result


def build_demo_project() -> ComposeProject:
    """
    Application architecture:

    Browser
       |
       v
    Nginx
       |
       v
    API
       |
       +------ PostgreSQL
       |
       +------ Redis

    Database readiness is required before API startup.
    Redis must be started before API startup.
    """

    services = {
        "database": Service(
            name="database",
            image="postgres:18",
            container_port=5432,
            host_port=5432,
            environment={
                "POSTGRES_DB": "application",
                "POSTGRES_USER": "appuser",
                "POSTGRES_PASSWORD": "${DB_PASSWORD:?DB_PASSWORD is required}",
            },
            healthcheck=HealthCheck(
                interval_seconds=5,
                retries=5,
                test_command="pg_isready"
            ),
            restart=RestartPolicy.UNLESS_STOPPED,
        ),

        "cache": Service(
            name="cache",
            image="redis:8",
            container_port=6379,
            healthcheck=HealthCheck(
                test_command="redis-cli ping"
            ),
            restart=RestartPolicy.ALWAYS,
        ),

        "api": Service(
            name="api",
            image="application-api:1.0",
            container_port=8000,
            host_port=8000,
            dependencies=[
                Dependency(
                    "database",
                    DependencyCondition.HEALTHY
                ),
                Dependency(
                    "cache",
                    DependencyCondition.STARTED
                ),
            ],
            environment={
                "DATABASE_URL": (
                    "postgresql://${DB_USER}:${DB_PASSWORD}"
                    "@database:5432/application"
                ),
                "REDIS_HOST": "cache",
                "REDIS_PORT": "6379",
                "APP_ENV": "${APP_ENV:-development}",
            },
            healthcheck=HealthCheck(
                interval_seconds=10,
                retries=3,
                test_command="HTTP GET /health"
            ),
            restart=RestartPolicy.ON_FAILURE,
        ),

        "web": Service(
            name="web",
            image="nginx:alpine",
            container_port=80,
            host_port=8080,
            dependencies=[
                Dependency("api", DependencyCondition.HEALTHY)
            ],
            restart=RestartPolicy.UNLESS_STOPPED,
        ),

        "worker": Service(
            name="worker",
            image="application-worker:1.0",
            dependencies=[
                Dependency(
                    "database",
                    DependencyCondition.HEALTHY
                ),
                Dependency(
                    "cache",
                    DependencyCondition.HEALTHY
                ),
            ],
            profiles={"background"},
            restart=RestartPolicy.ON_FAILURE,
        ),
    }

    return ComposeProject(
        name="application-stack",
        services=services,
        environment={
            "DB_USER": "appuser",
            "APP_ENV": "production",
        },
    )


def run_tests() -> None:
    """Basic executable assertions."""
    project = build_demo_project()

    order = project.startup_order()

    assert order.index("database") < order.index("api")
    assert order.index("api") < order.index("web")

    resolved = project.resolve_environment({
        "PASSWORD": "${MISSING:-safe-default}"
    })

    assert resolved["PASSWORD"] == "safe-default"

    # A cycle must be rejected.
    cyclic = ComposeProject(
        name="cycle-test",
        services={
            "a": Service(
                "a", "image-a",
                dependencies=[Dependency("b")]
            ),
            "b": Service(
                "b", "image-b",
                dependencies=[Dependency("a")]
            ),
        },
    )

    try:
        cyclic.validate()
        raise AssertionError("Cycle detection failed")
    except DependencyError:
        pass

    # Invalid ports must be rejected.
    invalid = Service("invalid", "image", container_port=70000)

    try:
        invalid.validate()
        raise AssertionError("Port validation failed")
    except ConfigurationError:
        pass

    print("\nAll assertions passed.")


def main() -> int:
    try:
        run_tests()

        project = build_demo_project()

        # For this executable simulation, use a local demonstration secret.
        # Real deployments must use an external secret manager.
        resolved = project.resolve_environment({
            "DB_PASSWORD": os.environ.get(
                "DB_PASSWORD", "local-demo-password"
            ),
            "DB_USER": "appuser",
            "APP_ENV": "production",
        })

        print("\nResolved API environment:")
        for key, value in resolved.items():
            if "PASSWORD" in key or "DATABASE_URL" in key:
                value = "[REDACTED]"
            print(f"  {key}={value}")

        project.start()

        print("\nDeployment report:")
        print(json.dumps(project.report(), indent=2))

        # Demonstrate an additional profiled worker deployment separately.
        worker_project = build_demo_project()
        worker_project.start(enabled_profiles={"background"})

        project.stop()
        worker_project.stop()

        return 0

    except (ComposeError, OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
