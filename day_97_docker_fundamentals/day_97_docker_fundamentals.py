#!/usr/bin/env python3
"""
Docker Fundamentals: Images, Containers, Dockerfiles, Volumes, and Networks.

A self-contained Docker environment simulator using Python's standard library.
Demonstrates image building, container lifecycle, persistent storage,
network connectivity, resource validation, and deployment workflows.
"""

from __future__ import annotations

import hashlib
import json
import re
import time
from dataclasses import asdict, dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any


class DockerError(Exception):
    """Base exception for Docker simulation errors."""


class ValidationError(DockerError):
    pass


class NotFoundError(DockerError):
    pass


class StateError(DockerError):
    pass


class ContainerState(str, Enum):
    CREATED = "created"
    RUNNING = "running"
    STOPPED = "stopped"
    REMOVED = "removed"


class RestartPolicy(str, Enum):
    NO = "no"
    ALWAYS = "always"
    ON_FAILURE = "on-failure"


@dataclass(frozen=True)
class Dockerfile:
    instructions: tuple[str, ...]

    def validate(self) -> None:
        if not self.instructions:
            raise ValidationError("Dockerfile cannot be empty")

        supported = {
            "FROM", "WORKDIR", "COPY", "RUN", "ENV",
            "EXPOSE", "CMD", "ENTRYPOINT", "USER"
        }

        has_from = False

        for line in self.instructions:
            line = line.strip()

            if not line or line.startswith("#"):
                continue

            parts = line.split(maxsplit=1)
            instruction = parts[0].upper()

            if instruction not in supported:
                raise ValidationError(
                    f"Unsupported Dockerfile instruction: {instruction}"
                )

            if instruction == "FROM":
                has_from = True

            if instruction != "FROM" and len(parts) < 2:
                raise ValidationError(
                    f"Missing argument for {instruction}"
                )

        if not has_from:
            raise ValidationError("Dockerfile requires FROM")

    def build_context_hash(self) -> str:
        self.validate()
        content = "\n".join(self.instructions)
        return hashlib.sha256(content.encode()).hexdigest()

    def build_plan(self) -> list[str]:
        self.validate()
        return [
            f"Layer {index}: {line.strip()}"
            for index, line in enumerate(self.instructions, 1)
            if line.strip() and not line.strip().startswith("#")
        ]


@dataclass
class Image:
    image_id: str
    name: str
    tag: str
    base_image: str
    layers: tuple[str, ...]
    created_at: float = field(default_factory=time.time)

    @property
    def reference(self) -> str:
        return f"{self.name}:{self.tag}"


@dataclass
class Volume:
    name: str
    data: dict[str, str] = field(default_factory=dict)
    attached_containers: set[str] = field(default_factory=set)


@dataclass
class Network:
    name: str
    driver: str = "bridge"
    connected_containers: set[str] = field(default_factory=set)


@dataclass
class Container:
    container_id: str
    name: str
    image_id: str
    state: ContainerState
    environment: dict[str, str]
    volumes: list[str]
    networks: set[str]
    restart_policy: RestartPolicy
    exit_code: int | None = None


class DockerEngine:
    def __init__(self):
        self.images: dict[str, Image] = {}
        self.containers: dict[str, Container] = {}
        self.volumes: dict[str, Volume] = {}
        self.networks: dict[str, Network] = {}
        self.events: list[dict[str, Any]] = []

    def _record(self, event: str, resource: str) -> None:
        self.events.append({
            "event": event,
            "resource": resource,
            "timestamp": time.time()
        })

    @staticmethod
    def _validate_name(name: str) -> None:
        if not isinstance(name, str) or not re.fullmatch(
            r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,62}", name
        ):
            raise ValidationError(f"Invalid resource name: {name!r}")

    def build_image(
        self,
        name: str,
        tag: str,
        dockerfile: Dockerfile
    ) -> Image:
        self._validate_name(name)
        self._validate_name(tag)
        dockerfile.validate()

        layers = tuple(dockerfile.build_plan())
        image_id = hashlib.sha256(
            (dockerfile.build_context_hash() + name + tag).encode()
        ).hexdigest()[:16]

        base = next(
            line.split(maxsplit=1)[1]
            for line in dockerfile.instructions
            if line.strip().upper().startswith("FROM ")
        )

        image = Image(
            image_id=image_id,
            name=name,
            tag=tag,
            base_image=base,
            layers=layers
        )

        self.images[image_id] = image
        self._record("image_built", image.reference)
        return image

    def create_volume(self, name: str) -> Volume:
        self._validate_name(name)

        if name in self.volumes:
            raise ValidationError(f"Volume already exists: {name}")

        volume = Volume(name)
        self.volumes[name] = volume
        self._record("volume_created", name)
        return volume

    def create_network(self, name: str, driver: str = "bridge") -> Network:
        self._validate_name(name)

        if name in self.networks:
            raise ValidationError(f"Network already exists: {name}")

        if driver not in {"bridge", "host", "none"}:
            raise ValidationError(f"Unsupported network driver: {driver}")

        network = Network(name, driver)
        self.networks[name] = network
        self._record("network_created", name)
        return network

    def run_container(
        self,
        name: str,
        image_id: str,
        environment: dict[str, str] | None = None,
        volumes: list[str] | None = None,
        networks: list[str] | None = None,
        restart_policy: RestartPolicy = RestartPolicy.NO
    ) -> Container:
        self._validate_name(name)

        if name in (c.name for c in self.containers.values()):
            raise ValidationError(f"Container name already exists: {name}")

        if image_id not in self.images:
            raise NotFoundError(f"Image not found: {image_id}")

        volumes = volumes or []
        networks = networks or []
        environment = environment or {}

        if len(set(volumes)) != len(volumes):
            raise ValidationError("Duplicate volume attachment")

        if len(set(networks)) != len(networks):
            raise ValidationError("Duplicate network attachment")

        for volume in volumes:
            if volume not in self.volumes:
                raise NotFoundError(f"Volume not found: {volume}")

        for network in networks:
            if network not in self.networks:
                raise NotFoundError(f"Network not found: {network}")

        for key, value in environment.items():
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
                raise ValidationError(f"Invalid environment key: {key}")
            if not isinstance(value, str):
                raise ValidationError("Environment values must be strings")

        container_id = hashlib.sha256(
            f"{name}:{time.time_ns()}".encode()
        ).hexdigest()[:12]

        container = Container(
            container_id=container_id,
            name=name,
            image_id=image_id,
            state=ContainerState.RUNNING,
            environment=environment.copy(),
            volumes=volumes.copy(),
            networks=set(networks),
            restart_policy=restart_policy
        )

        # Validate everything before modifying resource attachments.
        self.containers[container_id] = container

        for volume in volumes:
            self.volumes[volume].attached_containers.add(container_id)

        for network in networks:
            self.networks[network].connected_containers.add(container_id)

        self._record("container_started", name)
        return container

    def _get_container(self, container_id: str) -> Container:
        try:
            return self.containers[container_id]
        except KeyError:
            raise NotFoundError(f"Container not found: {container_id}")

    def stop_container(self, container_id: str) -> None:
        container = self._get_container(container_id)

        if container.state != ContainerState.RUNNING:
            raise StateError("Only running containers can be stopped")

        container.state = ContainerState.STOPPED
        container.exit_code = 0
        self._record("container_stopped", container.name)

    def start_container(self, container_id: str) -> None:
        container = self._get_container(container_id)

        if container.state != ContainerState.STOPPED:
            raise StateError("Only stopped containers can be started")

        container.state = ContainerState.RUNNING
        container.exit_code = None
        self._record("container_started", container.name)

    def restart_container(self, container_id: str) -> None:
        container = self._get_container(container_id)

        if container.state == ContainerState.REMOVED:
            raise StateError("Removed container cannot be restarted")

        if container.state == ContainerState.RUNNING:
            self.stop_container(container_id)

        self.start_container(container_id)

    def remove_container(self, container_id: str) -> None:
        container = self._get_container(container_id)

        if container.state == ContainerState.RUNNING:
            raise StateError("Stop container before removal")

        for volume in container.volumes:
            self.volumes[volume].attached_containers.discard(container_id)

        for network in container.networks:
            self.networks[network].connected_containers.discard(container_id)

        container.state = ContainerState.REMOVED
        self._record("container_removed", container.name)

    def write_volume(
        self,
        volume_name: str,
        filename: str,
        content: str
    ) -> None:
        if volume_name not in self.volumes:
            raise NotFoundError(f"Volume not found: {volume_name}")

        if not filename or filename.startswith("/"):
            raise ValidationError("Use a non-empty relative filename")

        if ".." in Path(filename).parts:
            raise ValidationError("Path traversal is not allowed")

        self.volumes[volume_name].data[filename] = content
        self._record("volume_written", volume_name)

    def read_volume(self, volume_name: str, filename: str) -> str:
        if volume_name not in self.volumes:
            raise NotFoundError(f"Volume not found: {volume_name}")

        try:
            return self.volumes[volume_name].data[filename]
        except KeyError:
            raise NotFoundError(f"File not found: {filename}")

    def can_communicate(self, first_id: str, second_id: str) -> bool:
        first = self._get_container(first_id)
        second = self._get_container(second_id)

        if (
            first.state != ContainerState.RUNNING
            or second.state != ContainerState.RUNNING
        ):
            return False

        return bool(first.networks & second.networks)

    def merge_status(self) -> dict[str, Any]:
        return {
            "images": len(self.images),
            "running_containers": sum(
                c.state == ContainerState.RUNNING
                for c in self.containers.values()
            ),
            "stopped_containers": sum(
                c.state == ContainerState.STOPPED
                for c in self.containers.values()
            ),
            "volumes": len(self.volumes),
            "networks": len(self.networks),
            "events": len(self.events)
        }

    def export_inventory(self, filename: str) -> None:
        inventory = {
            "images": [asdict(image) for image in self.images.values()],
            "containers": [
                {
                    **asdict(container),
                    "state": container.state.value,
                    "restart_policy": container.restart_policy.value
                }
                for container in self.containers.values()
            ],
            "volumes": [
                {
                    "name": volume.name,
                    "data": volume.data,
                    "attachments": sorted(volume.attached_containers)
                }
                for volume in self.volumes.values()
            ],
            "networks": [
                {
                    "name": network.name,
                    "driver": network.driver,
                    "attachments": sorted(network.connected_containers)
                }
                for network in self.networks.values()
            ],
            "statistics": self.merge_status()
        }

        # Atomic replacement avoids partially written inventory files.
        target = Path(filename)
        temporary = target.with_suffix(target.suffix + ".tmp")

        try:
            temporary.write_text(
                json.dumps(inventory, indent=2),
                encoding="utf-8"
            )
            temporary.replace(target)
        except OSError:
            temporary.unlink(missing_ok=True)
            raise


def demonstrate() -> None:
    engine = DockerEngine()

    dockerfile = Dockerfile((
        "FROM python:3.13-slim",
        "WORKDIR /app",
        "COPY requirements.txt .",
        "RUN python -m pip install --no-cache-dir flask",
        "COPY . .",
        "ENV APP_ENV=production",
        "EXPOSE 8000",
        'CMD ["python", "app.py"]'
    ))

    image = engine.build_image("inventory-api", "1.0", dockerfile)

    engine.create_volume("database-data")
    engine.create_network("application-network")

    database = engine.run_container(
        name="database",
        image_id=image.image_id,
        volumes=["database-data"],
        networks=["application-network"],
        environment={"DB_NAME": "inventory"}
    )

    application = engine.run_container(
        name="inventory-api",
        image_id=image.image_id,
        networks=["application-network"],
        environment={"APP_ENV": "production"}
    )

    engine.write_volume(
        "database-data",
        "inventory.json",
        '{"products": 125, "status": "active"}'
    )

    assert engine.can_communicate(database.container_id, application.container_id)
    assert engine.read_volume(
        "database-data", "inventory.json"
    ).startswith("{")

    engine.stop_container(application.container_id)
    assert not engine.can_communicate(
        database.container_id, application.container_id
    )

    engine.start_container(application.container_id)
    assert engine.can_communicate(
        database.container_id, application.container_id
    )

    engine.export_inventory("docker_inventory.json")

    print("Docker fundamentals simulation")
    print("=" * 45)
    print("Image:", image.reference)
    print("Image ID:", image.image_id)
    print("Base image:", image.base_image)
    print("Dockerfile layers:", len(image.layers))
    print("Database container:", database.container_id)
    print("Application container:", application.container_id)
    print("Shared network connectivity: verified")
    print("Persistent volume data:", engine.read_volume(
        "database-data", "inventory.json"
    ))
    print("Inventory:", engine.merge_status())
    print("Exported: docker_inventory.json")

    # A stopped container can be removed without deleting its named volume.
    engine.stop_container(application.container_id)
    engine.remove_container(application.container_id)

    assert engine.read_volume(
        "database-data", "inventory.json"
    ).startswith("{")

    print("Persistent volume survived container removal: verified")


if __name__ == "__main__":
    try:
        demonstrate()
    except (DockerError, OSError) as error:
        print(f"Execution failed: {error}")
        raise SystemExit(1)
