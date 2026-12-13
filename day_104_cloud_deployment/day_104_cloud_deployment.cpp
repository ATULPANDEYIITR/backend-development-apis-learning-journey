#include <algorithm>
#include <cstdlib>
#include <iostream>
#include <regex>
#include <stdexcept>
#include <string>
#include <vector>

/*
 * Cloud Deployment Configuration Validator.
 *
 * Standard: C++17
 * Dependencies: Standard library only.
 *
 * Validates API image, deployment settings, PostgreSQL URL,
 * production security and CORS configuration.
 */

class DeploymentError : public std::runtime_error {
public:
    explicit DeploymentError(const std::string& message)
        : std::runtime_error(message) {}
};

struct DeploymentConfig {
    std::string appName;
    std::string apiImage;
    int apiPort;
    std::string environment;
    std::string databaseUrl;
    std::string secretKey;
    int replicas;
    std::vector<std::string> allowedOrigins;
};

std::string getEnv(const std::string& name) {
    const char* value = std::getenv(name.c_str());

    if (value == nullptr || std::string(value).empty()) {
        throw DeploymentError(
            "Required environment variable is missing: " + name
        );
    }

    return value;
}

int getIntegerEnv(const std::string& name) {
    std::string value = getEnv(name);

    if (!std::regex_match(value, std::regex("[0-9]+"))) {
        throw DeploymentError(name + " must be a positive integer.");
    }

    try {
        size_t position = 0;
        long long number = std::stoll(value, &position);

        if (position != value.size() ||
            number > 2147483647LL ||
            number < 0) {
            throw DeploymentError(name + " is outside the supported range.");
        }

        return static_cast<int>(number);
    } catch (const std::invalid_argument&) {
        throw DeploymentError(name + " must be an integer.");
    } catch (const std::out_of_range&) {
        throw DeploymentError(name + " exceeds the integer range.");
    }
}

std::vector<std::string> split(const std::string& input, char delimiter) {
    std::vector<std::string> result;
    std::string current;

    for (char character : input) {
        if (character == delimiter) {
            if (!current.empty()) {
                result.push_back(current);
                current.clear();
            }
        } else {
            current += character;
        }
    }

    if (!current.empty()) {
        result.push_back(current);
    }

    return result;
}

DeploymentConfig loadConfig() {
    return {
        getEnv("APP_NAME"),
        getEnv("API_IMAGE"),
        getIntegerEnv("API_PORT"),
        getEnv("APP_ENV"),
        getEnv("DATABASE_URL"),
        getEnv("SECRET_KEY"),
        getIntegerEnv("API_REPLICAS"),
        split(getEnv("ALLOWED_ORIGINS"), ',')
    };
}

void validateConfig(const DeploymentConfig& config) {
    std::vector<std::string> errors;

    if (!std::regex_match(
            config.appName,
            std::regex("[a-z][a-z0-9-]{1,48}"))) {
        errors.push_back("Invalid APP_NAME.");
    }

    if (!std::regex_match(
            config.apiImage,
            std::regex("[a-zA-Z0-9._/:@-]+"))) {
        errors.push_back("Invalid API_IMAGE.");
    }

    if (config.apiPort < 1 || config.apiPort > 65535) {
        errors.push_back("API_PORT must be between 1 and 65535.");
    }

    if (config.environment != "development" &&
        config.environment != "staging" &&
        config.environment != "production") {
        errors.push_back("Invalid APP_ENV.");
    }

    if (config.replicas < 1 || config.replicas > 100) {
        errors.push_back("API_REPLICAS must be between 1 and 100.");
    }

    if (config.secretKey.size() < 32) {
        errors.push_back("SECRET_KEY must contain at least 32 characters.");
    }

    bool production = config.environment == "production";

    if (production) {
        std::string key = config.secretKey;

        std::transform(key.begin(), key.end(), key.begin(),
            [](unsigned char c) {
                return static_cast<char>(std::tolower(c));
            });

        if (key == "change-me" || key == "password" ||
            key == "secret" || key == "development-secret") {
            errors.push_back("Production requires a non-default SECRET_KEY.");
        }

        if (config.apiImage.size() >= 7 &&
            config.apiImage.substr(config.apiImage.size() - 7) == ":latest") {
            errors.push_back("Production requires a pinned container image.");
        }
    }

    if (config.allowedOrigins.empty()) {
        errors.push_back("ALLOWED_ORIGINS cannot be empty.");
    }

    for (const auto& origin : config.allowedOrigins) {
        size_t separator = origin.find("://");

        if (separator == std::string::npos) {
            errors.push_back("Invalid CORS origin: " + origin);
            continue;
        }

        std::string protocol = origin.substr(0, separator);
        std::string host = origin.substr(separator + 3);

        if ((protocol != "http" && protocol != "https") ||
            host.empty() ||
            host.find_first_of("/?#@ ") != std::string::npos) {
            errors.push_back("Invalid CORS origin: " + origin);
        }

        if (production && protocol != "https") {
            errors.push_back("Production CORS origins must use HTTPS.");
        }

        if (production && origin == "*") {
            errors.push_back("Wildcard CORS is forbidden in production.");
        }
    }

    const std::string& db = config.databaseUrl;

    if (db.rfind("postgresql://", 0) != 0 &&
        db.rfind("postgres://", 0) != 0) {
        errors.push_back("DATABASE_URL must use PostgreSQL.");
    } else {
        size_t schemeEnd = db.find("://") + 3;
        size_t at = db.find('@', schemeEnd);
        size_t slash = db.find('/', at == std::string::npos ? schemeEnd : at);

        if (at == std::string::npos || slash == std::string::npos ||
            at == schemeEnd || slash == at + 1 ||
            slash + 1 >= db.size()) {
            errors.push_back("DATABASE_URL must include credentials, host and database.");
        }

        if (production) {
            if (db.rfind("postgresql://", 0) != 0) {
                errors.push_back("Production must use postgresql://.");
            }

            size_t query = db.find('?');

            if (query == std::string::npos ||
                (db.substr(query).find("sslmode=require") == std::string::npos &&
                 db.substr(query).find("sslmode=verify-ca") == std::string::npos &&
                 db.substr(query).find("sslmode=verify-full") == std::string::npos)) {
                errors.push_back("Production DATABASE_URL must enforce SSL.");
            }
        }
    }

    if (production &&
        std::find(config.allowedOrigins.begin(),
                  config.allowedOrigins.end(), "*") != config.allowedOrigins.end()) {
        errors.push_back("Wildcard CORS origins are forbidden in production.");
    }

    if (!errors.empty()) {
        std::string message = "DEPLOYMENT VALIDATION FAILED:\n";

        for (const auto& error : errors) {
            message += "- " + error + "\n";
        }

        throw DeploymentError(message);
    }
}

void printPlan(const DeploymentConfig& config) {
    std::cout
        << "{\n"
        << "  \"application\": \"" << config.appName << "\",\n"
        << "  \"environment\": \"" << config.environment << "\",\n"
        << "  \"deployment_status\": \"READY_FOR_DEPLOYMENT\",\n"
        << "  \"api\": {\n"
        << "    \"image\": \"" << config.apiImage << "\",\n"
        << "    \"port\": " << config.apiPort << ",\n"
        << "    \"replicas\": " << config.replicas << ",\n"
        << "    \"protocol\": \"HTTPS\",\n"
        << "    \"health_check\": \"/health\"\n"
        << "  },\n"
        << "  \"managed_database\": {\n"
        << "    \"engine\": \"PostgreSQL\",\n"
        << "    \"connection_configured\": true,\n"
        << "    \"ssl_required\": "
        << (config.environment == "production" ? "true" : "false") << ",\n"
        << "    \"credentials_exposed\": false\n"
        << "  },\n"
        << "  \"environment_configuration\": {\n"
        << "    \"APP_NAME\": \"" << config.appName << "\",\n"
        << "    \"APP_ENV\": \"" << config.environment << "\",\n"
        << "    \"API_PORT\": " << config.apiPort << ",\n"
        << "    \"API_REPLICAS\": " << config.replicas << ",\n"
        << "    \"DATABASE_URL\": \"[REDACTED]\",\n"
        << "    \"SECRET_KEY\": \"[REDACTED]\",\n"
        << "    \"ALLOWED_ORIGINS\": [";

    for (size_t i = 0; i < config.allowedOrigins.size(); ++i) {
        if (i > 0) std::cout << ", ";
        std::cout << "\"" << config.allowedOrigins[i] << "\"";
    }

    std::cout
        << "]\n"
        << "  },\n"
        << "  \"deployment_steps\": [\n"
        << "    \"Authenticate with cloud provider\",\n"
        << "    \"Build and scan API container image\",\n"
        << "    \"Push image to container registry\",\n"
        << "    \"Provision managed PostgreSQL\",\n"
        << "    \"Configure database secrets\",\n"
        << "    \"Apply database migrations\",\n"
        << "    \"Configure API environment variables\",\n"
        << "    \"Deploy API container\",\n"
        << "    \"Configure HTTPS and load balancing\",\n"
        << "    \"Verify health and database connectivity\",\n"
        << "    \"Enable monitoring, logging and backups\"\n"
        << "  ]\n"
        << "}\n";
}

int main() {
    try {
        DeploymentConfig config = loadConfig();

        validateConfig(config);

        printPlan(config);

        return 0;
    } catch (const DeploymentError& error) {
        std::cerr << error.what() << '\n';
        return 1;
    } catch (const std::exception&) {
        std::cerr << "Unexpected deployment planning error.\n";
        return 2;
    }
}
