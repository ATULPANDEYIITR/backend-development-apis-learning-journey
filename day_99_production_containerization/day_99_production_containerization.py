#!/usr/bin/env python3
"""Production Containerization: Multi-stage Builds, Image Optimization,
Non-root Execution, and Health Checks.

Runs with Python 3.10+ and uses only the standard library.
"""

from __future__ import annotations

import json
import logging
import re
import sys
from dataclasses import asdict, dataclass, field
from enum import Enum
from typing import Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("containerization")


class BuildError(Exception):
    pass


class SecurityError(Exception):
    pass


class HealthError(Exception):
    pass


class StageType(Enum):
    BUILD = "build"
    RUNTIME = "runtime"
    TEST = "test"


class HealthStatus(Enum):
    HEALTHY = "healthy"
    UNHEALTHY = "unhealthy"
    STARTING = "starting"


@dataclass(frozen=True)
class BuildStage:
    name: str
    base_image: str
    stage_type: StageType
    packages: tuple[str, ...] = ()
    copied_artifacts: tuple[str, ...] = ()


@dataclass
class ContainerImage:
    name: str
    version: str
    stages: list[BuildStage]
    runtime_user: str
    exposed_port: int
    image_size_mb: float
    healthcheck_command: str
    environment: dict[str, str] = field(default_factory=dict)
    labels: dict[str, str] = field(default_factory=dict)

    @property
    def has_non_root_user(self) -> bool:
        return self.runtime_user not in ("root", "0", "")

    @property
    def has_runtime_stage(self) -> bool:
        return any(
            stage.stage_type == StageType.RUNTIME
            for stage in self.stages
        )


@dataclass
class HealthResult:
    status: HealthStatus
    response_time_ms: float
    message: str


class ImageOptimizer:
    """Evaluates image size and unnecessary runtime dependencies."""

    @staticmethod
    def estimate_optimized_size(
        current_size: float,
        removable_packages: list[str],
        package_sizes: dict[str, float]
    ) -> float:
        if current_size <= 0:
            raise ValueError("Image size must be positive.")

        removed_size = sum(
            package_sizes.get(package, 0.0)
            for package in set(removable_packages)
        )

        if removed_size < 0:
            raise ValueError("Package sizes cannot be negative.")

        return max(0.1, current_size - removed_size)

    @staticmethod
    def validate_size(size_mb: float, maximum_mb: float) -> bool:
        return 0 < size_mb <= maximum_mb


class ContainerValidator:
    """Validates production image configuration."""

    ALLOWED_PORT_RANGE = range(1, 65536)

    @staticmethod
    def validate(image: ContainerImage) -> list[str]:
        errors = []

        if not re.fullmatch(r"[a-z0-9][a-z0-9._-]*", image.name):
            errors.append("Invalid image name.")

        if not image.version.strip():
            errors.append("Image version is required.")

        if not image.has_runtime_stage:
            errors.append("A runtime stage is required.")

        if not image.has_non_root_user:
            errors.append("Container must use a non-root user.")

        if image.exposed_port not in ContainerValidator.ALLOWED_PORT_RANGE:
            errors.append("Invalid exposed port.")

        if image.image_size_mb <= 0:
            errors.append("Image size must be positive.")

        if not image.healthcheck_command.strip():
            errors.append("Health check command is required.")

        if len(image.stages) < 2:
            errors.append("Multi-stage build requires at least two stages.")

        names = [stage.name for stage in image.stages]

        if len(names) != len(set(names)):
            errors.append("Stage names must be unique.")

        for stage in image.stages:
            if not stage.base_image.strip():
                errors.append(f"Stage {stage.name} has no base image.")

            if stage.stage_type == StageType.RUNTIME:
                forbidden = {"gcc", "g++", "make", "git", "curl-dev"}
                installed = forbidden.intersection(stage.packages)

                if installed:
                    errors.append(
                        f"Build dependencies in runtime stage: "
                        f"{sorted(installed)}"
                    )

        return errors


class HealthChecker:
    """Simulates an application health endpoint."""

    def __init__(self, failure_threshold: int = 3):
        if failure_threshold < 1:
            raise ValueError("Failure threshold must be positive.")

        self.failure_threshold = failure_threshold
        self.consecutive_failures = 0

    def check(
        self,
        application_available: bool,
        response_time_ms: float,
        timeout_ms: float = 1000
    ) -> HealthResult:

        if response_time_ms < 0 or timeout_ms <= 0:
            raise ValueError("Invalid health-check timing.")

        if application_available and response_time_ms <= timeout_ms:
            self.consecutive_failures = 0

            return HealthResult(
                HealthStatus.HEALTHY,
                response_time_ms,
                "Application is responding."
            )

        self.consecutive_failures += 1

        status = (
            HealthStatus.UNHEALTHY
            if self.consecutive_failures >= self.failure_threshold
            else HealthStatus.STARTING
        )

        return HealthResult(
            status,
            response_time_ms,
            "Health check failed."
        )


class ContainerPipeline:
    """Coordinates build validation, optimization and deployment."""

    def __init__(self, image: ContainerImage):
        self.image = image
        self.history: list[dict] = []

    def validate(self) -> None:
        errors = ContainerValidator.validate(self.image)

        if errors:
            raise BuildError("; ".join(errors))

        logger.info("Container configuration validated.")

    def optimize(self, maximum_size_mb: float) -> None:
        if not ImageOptimizer.validate_size(
            self.image.image_size_mb,
            maximum_size_mb
        ):
            raise BuildError(
                f"Image size {self.image.image_size_mb} MB "
                f"exceeds {maximum_size_mb} MB."
            )

        logger.info(
            "Image size accepted: %.2f MB",
            self.image.image_size_mb
        )

    def build(self) -> dict:
        self.validate()

        result = {
            "image": f"{self.image.name}:{self.image.version}",
            "stages": [
                {
                    "name": stage.name,
                    "type": stage.stage_type.value,
                    "base_image": stage.base_image,
                    "packages": list(stage.packages),
                    "artifacts": list(stage.copied_artifacts)
                }
                for stage in self.image.stages
            ],
            "runtime_user": self.image.runtime_user,
            "port": self.image.exposed_port,
            "image_size_mb": self.image.image_size_mb,
            "status": "BUILD_CONFIGURATION_VALID"
        }

        self.history.append(result)

        return result

    def deployment_report(self) -> dict:
        return {
            "image": self.image.name,
            "version": self.image.version,
            "non_root_execution": self.image.has_non_root_user,
            "multi_stage": len(self.image.stages) >= 2,
            "healthcheck_configured": bool(
                self.image.healthcheck_command
            ),
            "history_entries": len(self.history)
        }


def create_example_image() -> ContainerImage:
    """Creates a realistic Python API container configuration."""

    return ContainerImage(
        name="inventory-api",
        version="1.0.0",
        stages=[
            BuildStage(
                name="builder",
                base_image="python:3.13-slim",
                stage_type=StageType.BUILD,
                packages=("gcc", "build-essential"),
                copied_artifacts=("application-wheel",)
            ),
            BuildStage(
                name="runtime",
                base_image="python:3.13-slim",
                stage_type=StageType.RUNTIME,
                packages=("python-runtime",),
                copied_artifacts=("application-wheel",)
            )
        ],
        runtime_user="appuser",
        exposed_port=8080,
        image_size_mb=145.0,
        healthcheck_command="python -c 'import urllib.request; urllib.request.urlopen(\"http://127.0.0.1:8080/health\")'",
        environment={
            "PYTHONDONTWRITEBYTECODE": "1",
            "PYTHONUNBUFFERED": "1"
        },
        labels={
            "application": "inventory-api",
            "environment": "production"
        }
    )


def run_tests() -> None:
    image = create_example_image()

    errors = ContainerValidator.validate(image)
    assert not errors

    assert image.has_non_root_user
    assert image.has_runtime_stage

    checker = HealthChecker(failure_threshold=2)

    healthy = checker.check(True, 100)
    assert healthy.status == HealthStatus.HEALTHY

    failed_once = checker.check(False, 1500)
    assert failed_once.status == HealthStatus.STARTING

    failed_twice = checker.check(False, 1500)
    assert failed_twice.status == HealthStatus.UNHEALTHY

    optimized = ImageOptimizer.estimate_optimized_size(
        200,
        ["gcc", "make"],
        {"gcc": 30, "make": 10}
    )

    assert optimized == 160

    print("All tests passed.")


def main() -> int:
    try:
        run_tests()

        image = create_example_image()
        pipeline = ContainerPipeline(image)

        pipeline.optimize(maximum_size_mb=200)
        build_result = pipeline.build()

        print("\nBUILD REPORT")
        print(json.dumps(build_result, indent=2))

        print("\nDEPLOYMENT REPORT")
        print(json.dumps(
            pipeline.deployment_report(),
            indent=2
        ))

        checker = HealthChecker()

        print("\nHEALTH CHECKS")

        for available, latency in [
            (True, 120),
            (True, 90),
            (False, 1500),
            (False, 1500),
            (False, 1500)
        ]:
            result = checker.check(available, latency)

            print(json.dumps({
                "status": result.status.value,
                "response_time_ms": result.response_time_ms,
                "message": result.message
            }))

        return 0

    except (BuildError, SecurityError, HealthError, ValueError) as exc:
        logger.error("Pipeline failed: %s", exc)
        return 1


if __name__ == "__main__":
    sys.exit(main())
