#!/usr/bin/env python3
"""
Cloud Deployment Configuration Validator and Deployment Planner.

Validates API deployment settings, managed PostgreSQL configuration,
environment variables, security requirements, and deployment readiness.

Python 3.9+
Standard library only.
"""

import json
import os
import re
import sys
from dataclasses import dataclass, asdict
from typing import List
from urllib.parse import urlparse


@dataclass
class DeploymentConfig:
    app_name: str
    api_image: str
    api_port: int
    environment: str
    database_url: str
    secret_key: str
    replicas: int
    allowed_origins: List[str]


class DeploymentError(Exception):
    """Raised when deployment configuration is invalid."""


def required_env(name: str) -> str:
    value = os.getenv(name, "").strip()
    if not value:
        raise DeploymentError(f"Required environment variable is missing: {name}")
    return value


def load_config() -> DeploymentConfig:
    try:
        port = int(required_env("API_PORT"))
        replicas = int(required_env("API_REPLICAS"))

        origins = [
            origin.strip()
            for origin in required_env("ALLOWED_ORIGINS").split(",")
            if origin.strip()
        ]

        return DeploymentConfig(
            app_name=required_env("APP_NAME"),
            api_image=required_env("API_IMAGE"),
            api_port=port,
            environment=required_env("APP_ENV").lower(),
            database_url=required_env("DATABASE_URL"),
            secret_key=required_env("SECRET_KEY"),
            replicas=replicas,
            allowed_origins=origins,
        )

    except ValueError as exc:
        raise DeploymentError("API_PORT and API_REPLICAS must be integers.") from exc


def validate_config(config: DeploymentConfig) -> None:
    errors = []

    if not re.fullmatch(r"[a-z][a-z0-9-]{1,48}", config.app_name):
        errors.append("APP_NAME must contain 2-49 lowercase letters, digits or hyphens.")

    if not re.fullmatch(r"[a-zA-Z0-9._/:@-]+", config.api_image):
        errors.append("API_IMAGE contains invalid characters.")

    if not 1 <= config.api_port <= 65535:
        errors.append("API_PORT must be between 1 and 65535.")

    if config.environment not in {"development", "staging", "production"}:
        errors.append("APP_ENV must be development, staging or production.")

    if not 1 <= config.replicas <= 100:
        errors.append("API_REPLICAS must be between 1 and 100.")

    if len(config.secret_key) < 32:
        errors.append("SECRET_KEY must contain at least 32 characters.")

    if config.environment == "production":
        if config.secret_key.lower() in {
            "change-me", "password", "secret", "development-secret"
        }:
            errors.append("Production requires a non-default SECRET_KEY.")

        if "*" in config.allowed_origins:
            errors.append("Wildcard CORS origins are forbidden in production.")

        if config.api_image.endswith(":latest"):
            errors.append("Production deployments must use a pinned image tag.")

    if not config.allowed_origins:
        errors.append("At least one ALLOWED_ORIGINS entry is required.")

    for origin in config.allowed_origins:
        parsed = urlparse(origin)

        if parsed.scheme not in {"http", "https"} or not parsed.netloc:
            errors.append(f"Invalid CORS origin: {origin}")

        if parsed.path not in {"", "/"} or parsed.query or parsed.fragment:
            errors.append(f"CORS origin must not contain paths or query strings: {origin}")

        if config.environment == "production" and parsed.scheme != "https":
            errors.append("Production CORS origins must use HTTPS.")

    try:
        database = urlparse(config.database_url)

        if database.scheme not in {"postgresql", "postgres"}:
            errors.append("DATABASE_URL must use PostgreSQL.")

        if not database.hostname or not database.path.strip("/"):
            errors.append("DATABASE_URL must include a database host and database name.")

        if database.username is None or database.password is None:
            errors.append("DATABASE_URL must contain database credentials.")

        if config.environment == "production":
            if database.scheme == "postgres":
                errors.append("Use the postgresql:// scheme in production.")

            if database.query.get("sslmode", "").lower() not in {
                "require", "verify-ca", "verify-full"
            }:
                errors.append("Production DATABASE_URL must enforce SSL.")

    except ValueError:
        errors.append("DATABASE_URL is malformed.")

    if errors:
        raise DeploymentError("\n".join(f"- {error}" for error in errors))


def create_deployment_plan(config: DeploymentConfig) -> dict:
    return {
        "application": config.app_name,
        "environment": config.environment,
        "deployment_status": "READY_FOR_DEPLOYMENT",
        "api": {
            "image": config.api_image,
            "port": config.api_port,
            "replicas": config.replicas,
            "protocol": "HTTPS",
            "health_check": "/health",
        },
        "managed_database": {
            "engine": "PostgreSQL",
            "connection_configured": True,
            "ssl_required": config.environment == "production",
            "credentials_exposed": False,
        },
        "environment_configuration": {
            "APP_NAME": config.app_name,
            "APP_ENV": config.environment,
            "API_PORT": config.api_port,
            "API_REPLICAS": config.replicas,
            "DATABASE_URL": "[REDACTED]",
            "SECRET_KEY": "[REDACTED]",
            "ALLOWED_ORIGINS": config.allowed_origins,
        },
        "deployment_steps": [
            "Authenticate with the cloud provider.",
            "Build and scan the API container image.",
            "Push the image to a container registry.",
            "Provision a managed PostgreSQL database.",
            "Configure database credentials using a secret manager.",
            "Apply database migrations.",
            "Configure API environment variables.",
            "Deploy the API container.",
            "Configure HTTPS and load balancing.",
            "Run health checks and connectivity tests.",
            "Enable monitoring, logging and automated backups.",
        ],
    }


def main() -> int:
    try:
        config = load_config()
        validate_config(config)
        plan = create_deployment_plan(config)

        print(json.dumps(plan, indent=4))
        return 0

    except DeploymentError as exc:
        print(f"DEPLOYMENT VALIDATION FAILED:\n{exc}", file=sys.stderr)
        return 1

    except Exception:
        print("Unexpected deployment planning error.", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
