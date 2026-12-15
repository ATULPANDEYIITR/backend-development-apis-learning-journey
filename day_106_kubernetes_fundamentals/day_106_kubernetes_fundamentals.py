#!/usr/bin/env python3
"""
Kubernetes Fundamentals Simulator

Demonstrates:
- Pods
- Deployments
- Services
- Namespaces
- ConfigMaps
- Secrets

This is a standalone Kubernetes resource management simulator.
It uses Python's standard library and does not require a cluster.
"""

from dataclasses import dataclass, field
from typing import Dict, List, Optional
import hashlib
import json
import re
import sys


DNS_LABEL = re.compile(r"^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$")


def validate_name(name: str) -> None:
    if not isinstance(name, str) or not DNS_LABEL.fullmatch(name):
        raise ValueError(f"Invalid Kubernetes resource name: {name!r}")
    if len(name) > 63:
        raise ValueError("Resource names cannot exceed 63 characters.")


@dataclass
class Namespace:
    name: str
    labels: Dict[str, str] = field(default_factory=dict)


@dataclass
class ConfigMap:
    name: str
    namespace: str
    data: Dict[str, str]


@dataclass
class Secret:
    name: str
    namespace: str
    data: Dict[str, str]

    def masked(self) -> Dict[str, str]:
        return {key: "********" for key in self.data}


@dataclass
class Pod:
    name: str
    namespace: str
    labels: Dict[str, str]
    image: str
    status: str = "Running"
    config_map: Optional[str] = None
    secret: Optional[str] = None


@dataclass
class Deployment:
    name: str
    namespace: str
    image: str
    replicas: int
    selector: Dict[str, str]
    pods: List[str] = field(default_factory=list)


@dataclass
class Service:
    name: str
    namespace: str
    selector: Dict[str, str]
    port: int
    target_port: int
    service_type: str = "ClusterIP"


class KubernetesSimulator:
    def __init__(self):
        self.namespaces: Dict[str, Namespace] = {}
        self.config_maps: Dict[str, ConfigMap] = {}
        self.secrets: Dict[str, Secret] = {}
        self.pods: Dict[str, Pod] = {}
        self.deployments: Dict[str, Deployment] = {}
        self.services: Dict[str, Service] = {}

        self.create_namespace("default")
        self.create_namespace("production")

    @staticmethod
    def key(namespace: str, name: str) -> str:
        return f"{namespace}/{name}"

    def require_namespace(self, namespace: str) -> None:
        if namespace not in self.namespaces:
            raise ValueError(f"Namespace does not exist: {namespace}")

    def create_namespace(self, name: str) -> None:
        validate_name(name)
        if name in self.namespaces:
            raise ValueError(f"Namespace already exists: {name}")
        self.namespaces[name] = Namespace(name)

    def create_config_map(
        self, name: str, namespace: str, data: Dict[str, str]
    ) -> None:
        validate_name(name)
        self.require_namespace(namespace)

        if not data or any(not isinstance(k, str) or not isinstance(v, str)
                           for k, v in data.items()):
            raise ValueError("ConfigMap requires string keys and values.")

        key = self.key(namespace, name)
        if key in self.config_maps:
            raise ValueError("ConfigMap already exists.")

        self.config_maps[key] = ConfigMap(name, namespace, data.copy())

    def create_secret(
        self, name: str, namespace: str, data: Dict[str, str]
    ) -> None:
        validate_name(name)
        self.require_namespace(namespace)

        if not data or any(not isinstance(k, str) or not isinstance(v, str)
                           for k, v in data.items()):
            raise ValueError("Secret requires string keys and values.")

        key = self.key(namespace, name)
        if key in self.secrets:
            raise ValueError("Secret already exists.")

        self.secrets[key] = Secret(name, namespace, data.copy())

    def create_pod(
        self,
        name: str,
        namespace: str,
        image: str,
        labels: Dict[str, str],
        config_map: Optional[str] = None,
        secret: Optional[str] = None
    ) -> None:
        validate_name(name)
        self.require_namespace(namespace)

        if not image or not isinstance(image, str):
            raise ValueError("A valid container image is required.")

        key = self.key(namespace, name)

        if key in self.pods:
            raise ValueError("Pod already exists.")

        if config_map and self.key(namespace, config_map) not in self.config_maps:
            raise ValueError("Referenced ConfigMap does not exist.")

        if secret and self.key(namespace, secret) not in self.secrets:
            raise ValueError("Referenced Secret does not exist.")

        self.pods[key] = Pod(
            name, namespace, labels.copy(), image,
            config_map=config_map, secret=secret
        )

    def create_deployment(
        self,
        name: str,
        namespace: str,
        image: str,
        replicas: int,
        selector: Dict[str, str]
    ) -> None:
        validate_name(name)
        self.require_namespace(namespace)

        if not isinstance(replicas, int) or isinstance(replicas, bool):
            raise ValueError("Replica count must be an integer.")

        if replicas < 0 or replicas > 100:
            raise ValueError("Replica count must be between 0 and 100.")

        if not image or not selector:
            raise ValueError("Image and selector are required.")

        key = self.key(namespace, name)

        if key in self.deployments:
            raise ValueError("Deployment already exists.")

        deployment = Deployment(
            name, namespace, image, replicas, selector.copy()
        )

        self.deployments[key] = deployment
        self.scale_deployment(name, namespace, replicas)

    def scale_deployment(
        self, name: str, namespace: str, replicas: int
    ) -> None:
        key = self.key(namespace, name)

        if key not in self.deployments:
            raise ValueError("Deployment does not exist.")

        if not isinstance(replicas, int) or isinstance(replicas, bool):
            raise ValueError("Replica count must be an integer.")

        if not 0 <= replicas <= 100:
            raise ValueError("Replica count must be between 0 and 100.")

        deployment = self.deployments[key]

        while len(deployment.pods) > replicas:
            pod_name = deployment.pods.pop()
            self.pods.pop(self.key(namespace, pod_name), None)

        while len(deployment.pods) < replicas:
            pod_name = f"{name}-{len(deployment.pods)}"

            self.create_pod(
                pod_name,
                namespace,
                deployment.image,
                deployment.selector
            )

            deployment.pods.append(pod_name)

        deployment.replicas = replicas

    def create_service(
        self,
        name: str,
        namespace: str,
        selector: Dict[str, str],
        port: int,
        target_port: int,
        service_type: str = "ClusterIP"
    ) -> None:
        validate_name(name)
        self.require_namespace(namespace)

        if not selector:
            raise ValueError("Service selector cannot be empty.")

        if not (
            isinstance(port, int) and not isinstance(port, bool)
            and isinstance(target_port, int) and not isinstance(target_port, bool)
            and 1 <= port <= 65535
            and 1 <= target_port <= 65535
        ):
            raise ValueError("Ports must be between 1 and 65535.")

        if service_type not in {"ClusterIP", "NodePort", "LoadBalancer"}:
            raise ValueError("Unsupported service type.")

        key = self.key(namespace, name)

        if key in self.services:
            raise ValueError("Service already exists.")

        self.services[key] = Service(
            name, namespace, selector.copy(), port,
            target_port, service_type
        )

    def service_endpoints(self, name: str, namespace: str) -> List[str]:
        key = self.key(namespace, name)

        if key not in self.services:
            raise ValueError("Service does not exist.")

        service = self.services[key]

        return [
            pod.name
            for pod in self.pods.values()
            if pod.namespace == namespace
            and pod.status == "Running"
            and all(
                pod.labels.get(k) == v
                for k, v in service.selector.items()
            )
        ]

    def summary(self) -> Dict:
        return {
            "namespaces": list(self.namespaces),
            "pods": [
                {
                    "name": p.name,
                    "namespace": p.namespace,
                    "image": p.image,
                    "status": p.status
                }
                for p in self.pods.values()
            ],
            "deployments": [
                {
                    "name": d.name,
                    "namespace": d.namespace,
                    "replicas": d.replicas,
                    "available_pods": len(d.pods)
                }
                for d in self.deployments.values()
            ],
            "services": [
                {
                    "name": s.name,
                    "namespace": s.namespace,
                    "type": s.service_type,
                    "port": s.port,
                    "endpoints": self.service_endpoints(s.name, s.namespace)
                }
                for s in self.services.values()
            ],
            "config_maps": list(self.config_maps),
            "secrets": [
                {"name": s.name, "namespace": s.namespace,
                 "data": s.masked()}
                for s in self.secrets.values()
            ]
        }


def run_demo() -> None:
    cluster = KubernetesSimulator()

    cluster.create_config_map(
        "app-config",
        "production",
        {"APP_ENV": "production", "LOG_LEVEL": "info"}
    )

    cluster.create_secret(
        "app-secret",
        "production",
        {"API_KEY": "example-sensitive-value"}
    )

    cluster.create_pod(
        "standalone-pod",
        "default",
        "nginx:1.27",
        {"app": "standalone"}
    )

    cluster.create_deployment(
        "web",
        "production",
        "nginx:1.27",
        3,
        {"app": "web"}
    )

    cluster.create_service(
        "web-service",
        "production",
        {"app": "web"},
        80,
        80
    )

    cluster.scale_deployment("web", "production", 4)

    print(json.dumps(cluster.summary(), indent=2))


if __name__ == "__main__":
    try:
        run_demo()
    except (ValueError, KeyError) as error:
        print(f"Error: {error}", file=sys.stderr)
        sys.exit(1)
