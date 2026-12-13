"use strict";

/**
 * Cloud Deployment Configuration Validator and Deployment Planner.
 *
 * Requirements: Node.js 18+
 * Dependencies: None
 *
 * Validates API deployment, managed PostgreSQL connectivity settings,
 * environment variables, and production security requirements.
 */

const { URL } = require("node:url");

class DeploymentError extends Error {
    constructor(message) {
        super(message);
        this.name = "DeploymentError";
    }
}

function requiredEnv(name) {
    const value = process.env[name]?.trim();

    if (!value) {
        throw new DeploymentError(
            `Required environment variable is missing: ${name}`
        );
    }

    return value;
}

function integerEnv(name) {
    const raw = requiredEnv(name);

    if (!/^\d+$/.test(raw)) {
        throw new DeploymentError(`${name} must be an integer.`);
    }

    const value = Number(raw);

    if (!Number.isSafeInteger(value)) {
        throw new DeploymentError(`${name} exceeds the supported integer range.`);
    }

    return value;
}

function loadConfig() {
    return {
        appName: requiredEnv("APP_NAME"),
        apiImage: requiredEnv("API_IMAGE"),
        apiPort: integerEnv("API_PORT"),
        environment: requiredEnv("APP_ENV").toLowerCase(),
        databaseUrl: requiredEnv("DATABASE_URL"),
        secretKey: requiredEnv("SECRET_KEY"),
        replicas: integerEnv("API_REPLICAS"),
        allowedOrigins: requiredEnv("ALLOWED_ORIGINS")
            .split(",")
            .map(value => value.trim())
            .filter(Boolean)
    };
}

function validateConfig(config) {
    const errors = [];

    if (!/^[a-z][a-z0-9-]{1,48}$/.test(config.appName)) {
        errors.push("APP_NAME must contain 2-49 lowercase letters, digits or hyphens.");
    }

    if (!/^[a-zA-Z0-9._/:@-]+$/.test(config.apiImage)) {
        errors.push("API_IMAGE contains invalid characters.");
    }

    if (config.apiPort < 1 || config.apiPort > 65535) {
        errors.push("API_PORT must be between 1 and 65535.");
    }

    if (!["development", "staging", "production"].includes(config.environment)) {
        errors.push("APP_ENV must be development, staging or production.");
    }

    if (config.replicas < 1 || config.replicas > 100) {
        errors.push("API_REPLICAS must be between 1 and 100.");
    }

    if (config.secretKey.length < 32) {
        errors.push("SECRET_KEY must contain at least 32 characters.");
    }

    if (config.environment === "production") {
        if (["change-me", "password", "secret", "development-secret"]
            .includes(config.secretKey.toLowerCase())) {
            errors.push("Production requires a non-default SECRET_KEY.");
        }

        if (config.apiImage.endsWith(":latest")) {
            errors.push("Production requires a pinned container image tag.");
        }

        if (config.allowedOrigins.includes("*")) {
            errors.push("Wildcard CORS origins are forbidden in production.");
        }
    }

    if (config.allowedOrigins.length === 0) {
        errors.push("At least one ALLOWED_ORIGINS entry is required.");
    }

    for (const origin of config.allowedOrigins) {
        try {
            const parsed = new URL(origin);

            if (!["http:", "https:"].includes(parsed.protocol)) {
                errors.push(`Invalid CORS protocol: ${origin}`);
            }

            if (parsed.username || parsed.password ||
                parsed.pathname !== "/" || parsed.search || parsed.hash) {
                errors.push(`CORS origin must contain only scheme and host: ${origin}`);
            }

            if (config.environment === "production" &&
                parsed.protocol !== "https:") {
                errors.push(`Production requires HTTPS: ${origin}`);
            }
        } catch {
            errors.push(`Invalid CORS origin: ${origin}`);
        }
    }

    try {
        const database = new URL(config.databaseUrl);

        if (!["postgresql:", "postgres:"].includes(database.protocol)) {
            errors.push("DATABASE_URL must use PostgreSQL.");
        }

        if (!database.hostname || database.pathname.length < 2) {
            errors.push("DATABASE_URL must include a host and database name.");
        }

        if (!database.username || !database.password) {
            errors.push("DATABASE_URL must include database credentials.");
        }

        if (config.environment === "production") {
            if (database.protocol !== "postgresql:") {
                errors.push("Production must use the postgresql:// scheme.");
            }

            if (!["require", "verify-ca", "verify-full"].includes(
                database.searchParams.get("sslmode")?.toLowerCase()
            )) {
                errors.push("Production DATABASE_URL must enforce SSL.");
            }
        }
    } catch {
        errors.push("DATABASE_URL is malformed.");
    }

    if (errors.length > 0) {
        throw new DeploymentError(errors.map(error => `- ${error}`).join("\n"));
    }
}

function createDeploymentPlan(config) {
    return {
        application: config.appName,
        environment: config.environment,
        deployment_status: "READY_FOR_DEPLOYMENT",

        api: {
            image: config.apiImage,
            port: config.apiPort,
            replicas: config.replicas,
            protocol: "HTTPS",
            health_check: "/health"
        },

        managed_database: {
            engine: "PostgreSQL",
            connection_configured: true,
            ssl_required: config.environment === "production",
            credentials_exposed: false
        },

        environment_configuration: {
            APP_NAME: config.appName,
            APP_ENV: config.environment,
            API_PORT: config.apiPort,
            API_REPLICAS: config.replicas,
            DATABASE_URL: "[REDACTED]",
            SECRET_KEY: "[REDACTED]",
            ALLOWED_ORIGINS: config.allowedOrigins
        },

        deployment_steps: [
            "Authenticate with the cloud provider.",
            "Build and scan the API container image.",
            "Push the image to a container registry.",
            "Provision managed PostgreSQL.",
            "Configure database secrets.",
            "Apply database migrations.",
            "Configure API environment variables.",
            "Deploy the API container.",
            "Configure HTTPS and load balancing.",
            "Verify health and database connectivity.",
            "Enable monitoring, logging and backups."
        ]
    };
}

function main() {
    try {
        const config = loadConfig();

        validateConfig(config);

        const plan = createDeploymentPlan(config);

        process.stdout.write(JSON.stringify(plan, null, 4) + "\n");
    } catch (error) {
        if (error instanceof DeploymentError) {
            process.stderr.write(
                `DEPLOYMENT VALIDATION FAILED:\n${error.message}\n`
            );
            process.exitCode = 1;
        } else {
            process.stderr.write("Unexpected deployment planning error.\n");
            process.exitCode = 2;
        }
    }
}

main();
