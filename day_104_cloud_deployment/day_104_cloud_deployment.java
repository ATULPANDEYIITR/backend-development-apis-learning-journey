import java.net.URI;
import java.net.URISyntaxException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/**
 * Cloud Deployment Configuration Validator and Deployment Planner.
 *
 * Java version: 17
 * Dependencies: Java standard library only.
 *
 * Validates API container settings, PostgreSQL configuration,
 * environment variables, CORS origins and production security.
 */
public class CloudDeployment {

    record DeploymentConfig(
        String appName,
        String apiImage,
        int apiPort,
        String environment,
        String databaseUrl,
        String secretKey,
        int replicas,
        List<String> allowedOrigins
    ) {}

    static class DeploymentException extends Exception {
        DeploymentException(String message) {
            super(message);
        }
    }

    static String requiredEnv(String name) throws DeploymentException {
        String value = System.getenv(name);

        if (value == null || value.isBlank()) {
            throw new DeploymentException(
                "Required environment variable is missing: " + name
            );
        }

        return value.trim();
    }

    static int integerEnv(String name) throws DeploymentException {
        String value = requiredEnv(name);

        if (!value.matches("[0-9]+")) {
            throw new DeploymentException(name + " must be an integer.");
        }

        try {
            return Integer.parseInt(value);
        } catch (NumberFormatException exception) {
            throw new DeploymentException(name + " exceeds the integer range.");
        }
    }

    static DeploymentConfig loadConfig() throws DeploymentException {
        List<String> origins = Arrays.stream(
                requiredEnv("ALLOWED_ORIGINS").split(",")
            )
            .map(String::trim)
            .filter(value -> !value.isEmpty())
            .toList();

        return new DeploymentConfig(
            requiredEnv("APP_NAME"),
            requiredEnv("API_IMAGE"),
            integerEnv("API_PORT"),
            requiredEnv("APP_ENV").toLowerCase(),
            requiredEnv("DATABASE_URL"),
            requiredEnv("SECRET_KEY"),
            integerEnv("API_REPLICAS"),
            origins
        );
    }

    static void validateConfig(DeploymentConfig config)
            throws DeploymentException {

        List<String> errors = new ArrayList<>();

        if (!config.appName().matches("[a-z][a-z0-9-]{1,48}")) {
            errors.add("Invalid APP_NAME.");
        }

        if (!config.apiImage().matches("[a-zA-Z0-9._/:@-]+")) {
            errors.add("Invalid API_IMAGE.");
        }

        if (config.apiPort() < 1 || config.apiPort() > 65535) {
            errors.add("API_PORT must be between 1 and 65535.");
        }

        if (!List.of("development", "staging", "production")
                .contains(config.environment())) {
            errors.add("Invalid APP_ENV.");
        }

        if (config.replicas() < 1 || config.replicas() > 100) {
            errors.add("API_REPLICAS must be between 1 and 100.");
        }

        if (config.secretKey().length() < 32) {
            errors.add("SECRET_KEY must contain at least 32 characters.");
        }

        boolean production = config.environment().equals("production");

        if (production) {
            String secret = config.secretKey().toLowerCase();

            if (List.of("change-me", "password", "secret",
                    "development-secret").contains(secret)) {
                errors.add("Production requires a non-default SECRET_KEY.");
            }

            if (config.apiImage().endsWith(":latest")) {
                errors.add("Production requires a pinned container image.");
            }

            if (config.allowedOrigins().contains("*")) {
                errors.add("Wildcard CORS is forbidden in production.");
            }
        }

        if (config.allowedOrigins().isEmpty()) {
            errors.add("ALLOWED_ORIGINS cannot be empty.");
        }

        for (String origin : config.allowedOrigins()) {
            try {
                URI uri = new URI(origin);

                if (!List.of("http", "https").contains(uri.getScheme()) ||
                    uri.getHost() == null ||
                    uri.getRawUserInfo() != null ||
                    (uri.getRawPath() != null &&
                     !uri.getRawPath().isEmpty() &&
                     !uri.getRawPath().equals("/")) ||
                    uri.getRawQuery() != null ||
                    uri.getRawFragment() != null) {

                    errors.add("Invalid CORS origin: " + origin);
                }

                if (production && !"https".equals(uri.getScheme())) {
                    errors.add("Production CORS origins must use HTTPS.");
                }

            } catch (URISyntaxException exception) {
                errors.add("Invalid CORS origin: " + origin);
            }
        }

        try {
            URI database = new URI(config.databaseUrl());

            if (!List.of("postgresql", "postgres").contains(database.getScheme())) {
                errors.add("DATABASE_URL must use PostgreSQL.");
            }

            if (database.getHost() == null ||
                database.getPath() == null ||
                database.getPath().length() < 2 ||
                database.getUserInfo() == null ||
                !database.getUserInfo().contains(":")) {
                errors.add("DATABASE_URL must contain credentials, host and database.");
            }

            if (production) {
                if (!"postgresql".equals(database.getScheme())) {
                    errors.add("Production must use postgresql://.");
                }

                String query = database.getRawQuery();

                if (query == null ||
                    !query.matches("(?i).*(^|&)sslmode=(require|verify-ca|verify-full)(&|$).*")) {
                    errors.add("Production DATABASE_URL must enforce SSL.");
                }
            }

        } catch (URISyntaxException exception) {
            errors.add("DATABASE_URL is malformed.");
        }

        if (!errors.isEmpty()) {
            throw new DeploymentException(
                "DEPLOYMENT VALIDATION FAILED:\n- " +
                String.join("\n- ", errors)
            );
        }
    }

    static String escape(String value) {
        return value.replace("\\", "\\\\")
                    .replace("\"", "\\\"")
                    .replace("\n", "\\n")
                    .replace("\r", "\\r")
                    .replace("\t", "\\t");
    }

    static String createDeploymentPlan(DeploymentConfig config) {
        StringBuilder output = new StringBuilder();

        output.append("{\n");
        output.append("  \"application\": \"")
              .append(escape(config.appName())).append("\",\n");

        output.append("  \"environment\": \"")
              .append(escape(config.environment())).append("\",\n");

        output.append("  \"deployment_status\": \"READY_FOR_DEPLOYMENT\",\n");

        output.append("  \"api\": {\n");
        output.append("    \"image\": \"")
              .append(escape(config.apiImage())).append("\",\n");
        output.append("    \"port\": ").append(config.apiPort()).append(",\n");
        output.append("    \"replicas\": ").append(config.replicas()).append(",\n");
        output.append("    \"protocol\": \"HTTPS\",\n");
        output.append("    \"health_check\": \"/health\"\n");
        output.append("  },\n");

        output.append("  \"managed_database\": {\n");
        output.append("    \"engine\": \"PostgreSQL\",\n");
        output.append("    \"connection_configured\": true,\n");
        output.append("    \"ssl_required\": ").append(
            config.environment().equals("production")
        ).append(",\n");
        output.append("    \"credentials_exposed\": false\n");
        output.append("  },\n");

        output.append("  \"environment_configuration\": {\n");
        output.append("    \"APP_NAME\": \"")
              .append(escape(config.appName())).append("\",\n");
        output.append("    \"APP_ENV\": \"")
              .append(escape(config.environment())).append("\",\n");
        output.append("    \"API_PORT\": ").append(config.apiPort()).append(",\n");
        output.append("    \"API_REPLICAS\": ").append(config.replicas()).append(",\n");
        output.append("    \"DATABASE_URL\": \"[REDACTED]\",\n");
        output.append("    \"SECRET_KEY\": \"[REDACTED]\",\n");
        output.append("    \"ALLOWED_ORIGINS\": [");

        for (int i = 0; i < config.allowedOrigins().size(); i++) {
            if (i > 0) output.append(", ");

            output.append("\"")
                  .append(escape(config.allowedOrigins().get(i)))
                  .append("\"");
        }

        output.append("]\n  },\n");

        output.append("  \"deployment_steps\": [\n");

        List<String> steps = List.of(
            "Authenticate with cloud provider",
            "Build and scan API container image",
            "Push image to container registry",
            "Provision managed PostgreSQL",
            "Configure database secrets",
            "Apply database migrations",
            "Configure API environment variables",
            "Deploy API container",
            "Configure HTTPS and load balancing",
            "Verify health and database connectivity",
            "Enable monitoring, logging and backups"
        );

        for (int i = 0; i < steps.size(); i++) {
            output.append("    \"").append(steps.get(i)).append("\"");

            if (i < steps.size() - 1) {
                output.append(",");
            }

            output.append("\n");
        }

        output.append("  ]\n}");
        return output.toString();
    }

    public static void main(String[] args) {
        try {
            DeploymentConfig config = loadConfig();

            validateConfig(config);

            System.out.println(createDeploymentPlan(config));

        } catch (DeploymentException exception) {
            System.err.println(exception.getMessage());
            System.exit(1);

        } catch (Exception exception) {
            System.err.println("Unexpected deployment planning error.");
            System.exit(2);
        }
    }
}
