#include <algorithm>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace std;

enum class StageType {
    BUILD,
    TEST,
    RUNTIME
};

enum class HealthStatus {
    STARTING,
    HEALTHY,
    UNHEALTHY
};

enum class DeploymentStatus {
    CREATED,
    VALIDATED,
    BUILT,
    RUNNING,
    FAILED,
    STOPPED
};

string toString(StageType type) {
    switch (type) {
        case StageType::BUILD: return "BUILD";
        case StageType::TEST: return "TEST";
        case StageType::RUNTIME: return "RUNTIME";
    }

    throw logic_error("Unknown stage type.");
}

string toString(HealthStatus status) {
    switch (status) {
        case HealthStatus::STARTING: return "STARTING";
        case HealthStatus::HEALTHY: return "HEALTHY";
        case HealthStatus::UNHEALTHY: return "UNHEALTHY";
    }

    throw logic_error("Unknown health status.");
}

string toString(DeploymentStatus status) {
    switch (status) {
        case DeploymentStatus::CREATED: return "CREATED";
        case DeploymentStatus::VALIDATED: return "VALIDATED";
        case DeploymentStatus::BUILT: return "BUILT";
        case DeploymentStatus::RUNNING: return "RUNNING";
        case DeploymentStatus::FAILED: return "FAILED";
        case DeploymentStatus::STOPPED: return "STOPPED";
    }

    throw logic_error("Unknown deployment status.");
}


struct BuildStage {
    string name;
    string baseImage;
    StageType type;
    set<string> packages;
    set<string> artifacts;
};


struct ContainerImage {
    string name;
    string tag;
    vector<BuildStage> stages;
    string runtimeUser;
    int port;
    double sizeMB;
    string healthEndpoint;
};


struct Policy {
    double maximumSizeMB = 250.0;
    bool requireNonRoot = true;
    bool requireMultiStage = true;
    bool requireHealthCheck = true;

    set<string> forbiddenRuntimePackages = {
        "gcc", "g++", "make", "git"
    };
};


struct ValidationResult {
    bool accepted = false;
    vector<string> errors;
    vector<string> warnings;
};


class ContainerValidator {
public:
    static ValidationResult evaluate(
        const ContainerImage& image,
        const Policy& policy
    ) {
        ValidationResult result;

        if (image.name.empty()) {
            result.errors.push_back("Image name is empty.");
        }

        if (image.tag.empty()) {
            result.errors.push_back("Image tag is empty.");
        }

        if (image.port < 1 || image.port > 65535) {
            result.errors.push_back("Invalid exposed port.");
        }

        if (image.sizeMB <= 0 ||
            !isfinite(image.sizeMB)) {
            result.errors.push_back("Invalid image size.");
        } else if (image.sizeMB > policy.maximumSizeMB) {
            result.errors.push_back("Image size exceeds policy.");
        }

        if (policy.requireNonRoot &&
            (image.runtimeUser.empty() ||
             image.runtimeUser == "root" ||
             image.runtimeUser == "0")) {
            result.errors.push_back(
                "Root execution is prohibited."
            );
        }

        if (policy.requireHealthCheck &&
            image.healthEndpoint.empty()) {
            result.errors.push_back(
                "Health endpoint is required."
            );
        }

        if (policy.requireMultiStage &&
            image.stages.size() < 2) {
            result.errors.push_back(
                "Multi-stage build is required."
            );
        }

        set<string> names;
        bool hasBuild = false;
        bool hasRuntime = false;

        for (const auto& stage : image.stages) {
            if (stage.name.empty() || stage.baseImage.empty()) {
                result.errors.push_back(
                    "Stage requires a name and base image."
                );
            }

            if (!names.insert(stage.name).second) {
                result.errors.push_back(
                    "Duplicate build stage: " + stage.name
                );
            }

            if (stage.type == StageType::BUILD) {
                hasBuild = true;
            }

            if (stage.type == StageType::RUNTIME) {
                hasRuntime = true;

                for (const auto& package : stage.packages) {
                    if (policy.forbiddenRuntimePackages.count(
                        package
                    )) {
                        result.errors.push_back(
                            "Forbidden runtime package: " + package
                        );
                    }
                }
            }
        }

        if (!hasBuild) {
            result.errors.push_back("Build stage is missing.");
        }

        if (!hasRuntime) {
            result.errors.push_back("Runtime stage is missing.");
        }

        result.accepted = result.errors.empty();

        return result;
    }
};


class ImageOptimizer {
public:
    static double optimize(
        double baseSizeMB,
        const map<string, double>& packages,
        const set<string>& removable
    ) {
        if (baseSizeMB <= 0 || !isfinite(baseSizeMB)) {
            throw invalid_argument("Invalid base image size.");
        }

        double result = baseSizeMB;

        for (const auto& [name, size] : packages) {
            if (size < 0 || !isfinite(size)) {
                throw invalid_argument(
                    "Invalid package size: " + name
                );
            }

            result += size;

            if (removable.count(name)) {
                result -= size;
            }
        }

        return max(0.1, result);
    }
};


class HealthMonitor {
private:
    int failureThreshold;
    int consecutiveFailures = 0;
    HealthStatus status = HealthStatus::STARTING;

public:
    explicit HealthMonitor(int threshold = 3)
        : failureThreshold(threshold) {
        if (threshold < 1) {
            throw invalid_argument(
                "Failure threshold must be positive."
            );
        }
    }

    HealthStatus check(
        bool available,
        double latencyMS,
        double timeoutMS
    ) {
        if (latencyMS < 0 || timeoutMS <= 0 ||
            !isfinite(latencyMS)) {
            throw invalid_argument("Invalid health timing.");
        }

        if (available && latencyMS <= timeoutMS) {
            consecutiveFailures = 0;
            status = HealthStatus::HEALTHY;
        } else {
            ++consecutiveFailures;

            status =
                consecutiveFailures >= failureThreshold
                ? HealthStatus::UNHEALTHY
                : HealthStatus::STARTING;
        }

        return status;
    }

    HealthStatus getStatus() const {
        return status;
    }
};


class Deployment {
private:
    ContainerImage image;
    Policy policy;
    DeploymentStatus status = DeploymentStatus::CREATED;

    void transition(DeploymentStatus next) {
        bool allowed = false;

        switch (status) {
            case DeploymentStatus::CREATED:
                allowed =
                    next == DeploymentStatus::VALIDATED ||
                    next == DeploymentStatus::FAILED;
                break;

            case DeploymentStatus::VALIDATED:
                allowed =
                    next == DeploymentStatus::BUILT ||
                    next == DeploymentStatus::FAILED;
                break;

            case DeploymentStatus::BUILT:
                allowed =
                    next == DeploymentStatus::RUNNING ||
                    next == DeploymentStatus::FAILED;
                break;

            case DeploymentStatus::RUNNING:
                allowed =
                    next == DeploymentStatus::STOPPED ||
                    next == DeploymentStatus::FAILED;
                break;

            case DeploymentStatus::FAILED:
                allowed = next == DeploymentStatus::STOPPED;
                break;

            case DeploymentStatus::STOPPED:
                allowed = false;
                break;
        }

        if (!allowed) {
            throw logic_error("Invalid deployment transition.");
        }

        status = next;
    }

public:
    Deployment(ContainerImage selectedImage, Policy selectedPolicy)
        : image(move(selectedImage)),
          policy(move(selectedPolicy)) {}

    bool execute() {
        try {
            cout << "Validating container image...\n";

            auto result = ContainerValidator::evaluate(
                image,
                policy
            );

            if (!result.accepted) {
                for (const auto& error : result.errors) {
                    cerr << "POLICY ERROR: " << error << '\n';
                }

                transition(DeploymentStatus::FAILED);
                return false;
            }

            transition(DeploymentStatus::VALIDATED);

            cout << "Building image...\n";
            transition(DeploymentStatus::BUILT);

            HealthMonitor monitor(3);

            cout << "Performing initial health check...\n";

            auto health = monitor.check(
                true,
                120.0,
                1000.0
            );

            if (health != HealthStatus::HEALTHY) {
                transition(DeploymentStatus::FAILED);
                return false;
            }

            transition(DeploymentStatus::RUNNING);

            cout << "Deployment successful.\n";

            return true;

        } catch (const exception& error) {
            cerr << "Deployment failed: "
                 << error.what() << '\n';

            if (status != DeploymentStatus::FAILED &&
                status != DeploymentStatus::STOPPED) {
                transition(DeploymentStatus::FAILED);
            }

            return false;
        }
    }

    void stop() {
        transition(DeploymentStatus::STOPPED);
    }

    DeploymentStatus getStatus() const {
        return status;
    }
};


ContainerImage createImage() {
    BuildStage builder{
        "builder",
        "golang:1.24-alpine",
        StageType::BUILD,
        {"go", "git", "gcc"},
        {"application-binary"}
    };

    BuildStage runtime{
        "runtime",
        "alpine:3.22",
        StageType::RUNTIME,
        {"ca-certificates"},
        {"application-binary"}
    };

    return {
        "payment-service",
        "1.0.0",
        {builder, runtime},
        "10001",
        8080,
        35.0,
        "/health"
    };
}


void runTests() {
    Policy policy;

    auto image = createImage();

    auto validation = ContainerValidator::evaluate(
        image,
        policy
    );

    if (!validation.accepted) {
        throw runtime_error(
            "Valid example image was rejected."
        );
    }

    double optimized = ImageOptimizer::optimize(
        100,
        {
            {"runtime", 20},
            {"compiler", 40},
            {"git", 10}
        },
        {"compiler", "git"}
    );

    if (abs(optimized - 120.0) > 0.001) {
        throw runtime_error("Image optimization test failed.");
    }

    HealthMonitor monitor(2);

    if (monitor.check(true, 100, 1000) !=
        HealthStatus::HEALTHY) {
        throw runtime_error("Healthy test failed.");
    }

    monitor.check(false, 1500, 1000);

    if (monitor.check(false, 1500, 1000) !=
        HealthStatus::UNHEALTHY) {
        throw runtime_error("Unhealthy test failed.");
    }

    auto invalidImage = image;
    invalidImage.runtimeUser = "root";

    if (ContainerValidator::evaluate(
        invalidImage,
        policy
    ).accepted) {
        throw runtime_error("Root execution test failed.");
    }

    cout << "All tests passed.\n";
}


int main() {
    try {
        runTests();

        Policy productionPolicy;
        productionPolicy.maximumSizeMB = 100;

        ContainerImage image = createImage();

        cout << "\nPRODUCTION IMAGE\n";
        cout << "Name: " << image.name << '\n';
        cout << "Tag: " << image.tag << '\n';
        cout << "Size: " << image.sizeMB << " MB\n";
        cout << "Runtime user: " << image.runtimeUser << '\n';
        cout << "Port: " << image.port << '\n';

        cout << "\nBUILD STAGES\n";

        for (const auto& stage : image.stages) {
            cout << stage.name << " | "
                 << toString(stage.type) << " | "
                 << stage.baseImage << '\n';
        }

        cout << "\nOPTIMIZATION\n";

        double size = ImageOptimizer::optimize(
            20,
            {
                {"application", 15},
                {"compiler", 40},
                {"git", 10}
            },
            {"compiler", "git"}
        );

        cout << "Optimized size: "
             << size << " MB\n";

        cout << "\nDEPLOYMENT\n";

        Deployment deployment(image, productionPolicy);

        deployment.execute();

        cout << "Final state: "
             << toString(deployment.getStatus())
             << '\n';

        return 0;

    } catch (const exception& error) {
        cerr << "Fatal error: " << error.what() << '\n';
        return 1;
    }
}
