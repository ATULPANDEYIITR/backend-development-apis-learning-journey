#!/usr/bin/env python3
"""
Kubernetes Advanced Configuration Validator and Simulator

Demonstrates:
- Ingress configuration
- Horizontal Pod Autoscaling (HPA)
- Liveness, readiness, and startup probes
- Rolling updates
- CPU and memory resource limits
- Deployment configuration validation

Standard library only.
"""

from dataclasses import dataclass, field
from typing import Any
import json
import math
import sys


@dataclass
class Probe:
    path: str
    port: int
    initial_delay_seconds: int = 5
    period_seconds: int = 10
    timeout_seconds: int = 2
    failure_threshold: int = 3

    def validate(self, name: str) -> list[str]:
        errors = []

        if not self.path.startswith("/"):
            errors.append(f"{name}: path must start with '/'.")

        if not 1 <= self.port <= 65535:
            errors.append(f"{name}: invalid port.")

        if self.initial_delay_seconds < 0:
            errors.append(f"{name}: initial delay cannot be negative.")

        if self.period_seconds <= 0:
            errors.append(f"{name}: period must be positive.")

        if self.timeout_seconds <= 0:
            errors.append(f"{name}: timeout must be positive.")

        if self.failure_threshold <= 0:
            errors.append(f"{name}: failure threshold must be positive.")

        return errors


@dataclass
class ContainerResources:
    cpu_request_millicores: int
    cpu_limit_millicores: int
    memory_request_mib: int
    memory_limit_mib: int

    def validate(self) -> list[str]:
        errors = []

        if self.cpu_request_millicores <= 0:
            errors.append("CPU request must be positive.")

        if self.cpu_limit_millicores < self.cpu_request_millicores:
            errors.append("CPU limit cannot be below CPU request.")

        if self.memory_request_mib <= 0:
            errors.append("Memory request must be positive.")

        if self.memory_limit_mib < self.memory_request_mib:
            errors.append("Memory limit cannot be below memory request.")

        return errors


@dataclass
class Autoscaling:
    min_replicas: int
    max_replicas: int
    target_cpu_utilization: int
    target_memory_utilization: int

    def calculate_replicas(
        self,
        current_replicas: int,
        cpu_utilization: float,
        memory_utilization: float
    ) -> int:
        if not self.min_replicas <= current_replicas <= self.max_replicas:
            raise ValueError("Current replicas are outside configured bounds.")

        if cpu_utilization < 0 or memory_utilization < 0:
            raise ValueError("Utilization cannot be negative.")

        cpu_desired = math.ceil(
            current_replicas * cpu_utilization /
            self.target_cpu_utilization
        )

        memory_desired = math.ceil(
            current_replicas * memory_utilization /
            self.target_memory_utilization
        )

        desired = max(cpu_desired, memory_desired)

        return max(
            self.min_replicas,
            min(self.max_replicas, desired)
        )

    def validate(self) -> list[str]:
        errors = []

        if self.min_replicas < 1:
            errors.append("Minimum replicas must be at least 1.")

        if self.max_replicas < self.min_replicas:
            errors.append("Maximum replicas cannot be below minimum.")

        if not 1 <= self.target_cpu_utilization <= 100:
            errors.append("CPU target must be between 1 and 100.")

        if not 1 <= self.target_memory_utilization <= 100:
            errors.append("Memory target must be between 1 and 100.")

        return errors


@dataclass
class RollingUpdate:
    max_surge: int
    max_unavailable: int

    def calculate_capacity(self, replicas: int) -> dict[str, int]:
        if replicas < 1:
            raise ValueError("Replicas must be positive.")

        if self.max_surge < 0 or self.max_unavailable < 0:
            raise ValueError("Rolling update values cannot be negative.")

        if self.max_unavailable >= replicas and self.max_surge == 0:
            raise ValueError(
                "Configuration can temporarily remove all available replicas."
            )

        return {
            "desired_replicas": replicas,
            "maximum_during_update": replicas + self.max_surge,
            "minimum_available": replicas - self.max_unavailable
        }


@dataclass
class Ingress:
    host: str
    path: str
    service_name: str
    service_port: int
    tls_enabled: bool = True

    def validate(self) -> list[str]:
        errors = []

        if not self.host or len(self.host) > 253:
            errors.append("Invalid ingress hostname.")

        if self.host.startswith(".") or self.host.endswith("."):
            errors.append("Hostname must not start or end with a dot.")

        if not self.path.startswith("/"):
            errors.append("Ingress path must start with '/'.")

        if not self.service_name:
            errors.append("Service name is required.")

        if not 1 <= self.service_port <= 65535:
            errors.append("Invalid service port.")

        return errors


@dataclass
class KubernetesConfiguration:
    name: str
    namespace: str
    replicas: int
    resources: ContainerResources
    autoscaling: Autoscaling
    rolling_update: RollingUpdate
    ingress: Ingress
    liveness: Probe
    readiness: Probe
    startup: Probe

    def validate(self) -> list[str]:
        errors = []

        if not self.name or len(self.name) > 63:
            errors.append("Invalid deployment name.")

        if not self.namespace or len(self.namespace) > 63:
            errors.append("Invalid namespace.")

        if self.replicas < 1:
            errors.append("Replicas must be positive.")

        errors.extend(self.resources.validate())
        errors.extend(self.autoscaling.validate())
        errors.extend(self.ingress.validate())

        errors.extend(self.liveness.validate("Liveness probe"))
        errors.extend(self.readiness.validate("Readiness probe"))
        errors.extend(self.startup.validate("Startup probe"))

        try:
            self.rolling_update.calculate_capacity(self.replicas)
        except ValueError as exc:
            errors.append(str(exc))

        if not (
            self.autoscaling.min_replicas
            <= self.replicas
            <= self.autoscaling.max_replicas
        ):
            errors.append("Initial replicas must be within autoscaling bounds.")

        return errors

    def generate_report(self) -> dict[str, Any]:
        errors = self.validate()

        return {
            "deployment": self.name,
            "namespace": self.namespace,
            "valid": not errors,
            "errors": errors,
            "ingress": {
                "host": self.ingress.host,
                "path": self.ingress.path,
                "service": self.ingress.service_name,
                "port": self.ingress.service_port,
                "tls": self.ingress.tls_enabled
            },
            "autoscaling": {
                "minimum": self.autoscaling.min_replicas,
                "maximum": self.autoscaling.max_replicas,
                "cpu_target": self.autoscaling.target_cpu_utilization,
                "memory_target": self.autoscaling.target_memory_utilization
            },
            "resources": {
                "cpu_request_millicores":
                    self.resources.cpu_request_millicores,
                "cpu_limit_millicores":
                    self.resources.cpu_limit_millicores,
                "memory_request_mib":
                    self.resources.memory_request_mib,
                "memory_limit_mib":
                    self.resources.memory_limit_mib
            },
            "rolling_update":
                self.rolling_update.calculate_capacity(self.replicas)
                if not errors else None
        }


def load_configuration(data: dict[str, Any]) -> KubernetesConfiguration:
    try:
        resources = ContainerResources(**data["resources"])
        autoscaling = Autoscaling(**data["autoscaling"])
        rolling = RollingUpdate(**data["rolling_update"])
        ingress = Ingress(**data["ingress"])

        probes = {
            name: Probe(**data["probes"][name])
            for name in ("liveness", "readiness", "startup")
        }

        return KubernetesConfiguration(
            name=data["name"],
            namespace=data["namespace"],
            replicas=data["replicas"],
            resources=resources,
            autoscaling=autoscaling,
            rolling_update=rolling,
            ingress=ingress,
            liveness=probes["liveness"],
            readiness=probes["readiness"],
            startup=probes["startup"]
        )
    except (KeyError, TypeError, ValueError) as exc:
        raise ValueError(f"Invalid configuration structure: {exc}") from exc


def main() -> int:
    sample = {
        "name": "advanced-web",
        "namespace": "production",
        "replicas": 3,
        "resources": {
            "cpu_request_millicores": 250,
            "cpu_limit_millicores": 1000,
            "memory_request_mib": 256,
            "memory_limit_mib": 512
        },
        "autoscaling": {
            "min_replicas": 2,
            "max_replicas": 10,
            "target_cpu_utilization": 70,
            "target_memory_utilization": 75
        },
        "rolling_update": {
            "max_surge": 1,
            "max_unavailable": 1
        },
        "ingress": {
            "host": "app.example.com",
            "path": "/",
            "service_name": "web-service",
            "service_port": 8080,
            "tls_enabled": True
        },
        "probes": {
            "liveness": {
                "path": "/health/live",
                "port": 8080
            },
            "readiness": {
                "path": "/health/ready",
                "port": 8080
            },
            "startup": {
                "path": "/health/startup",
                "port": 8080,
                "failure_threshold": 30,
                "period_seconds": 10
            }
        }
    }

    try:
        if len(sys.argv) > 2:
            raise ValueError("Usage: python kubernetes_advanced.py [config.json]")

        if len(sys.argv) == 2:
            with open(sys.argv[1], "r", encoding="utf-8") as file:
                configuration_data = json.load(file)
        else:
            configuration_data = sample

        config = load_configuration(configuration_data)
        report = config.generate_report()

        print(json.dumps(report, indent=4))

        if not report["valid"]:
            return 1

        desired = config.autoscaling.calculate_replicas(
            current_replicas=config.replicas,
            cpu_utilization=85,
            memory_utilization=60
        )

        print("\nAutoscaling simulation:")
        print(f"Current replicas: {config.replicas}")
        print(f"Desired replicas: {desired}")

        return 0

    except (ValueError, OSError, json.JSONDecodeError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
