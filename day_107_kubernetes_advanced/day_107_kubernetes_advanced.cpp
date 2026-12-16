#include <algorithm>
#include <cmath>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

struct Probe {
    string path;
    int port;
    int initialDelay = 5;
    int period = 10;
    int timeout = 2;
    int failureThreshold = 3;

    vector<string> validate(const string& name) const {
        vector<string> errors;

        if (path.empty() || path[0] != '/') {
            errors.push_back(name + ": path must start with '/'.");
        }

        if (port < 1 || port > 65535) {
            errors.push_back(name + ": invalid port.");
        }

        if (initialDelay < 0 || period <= 0 ||
            timeout <= 0 || failureThreshold <= 0) {
            errors.push_back(name + ": invalid timing configuration.");
        }

        return errors;
    }
};

struct Resources {
    int cpuRequest;
    int cpuLimit;
    int memoryRequest;
    int memoryLimit;

    vector<string> validate() const {
        vector<string> errors;

        if (cpuRequest <= 0 || cpuLimit <= 0) {
            errors.push_back("CPU values must be positive.");
        }

        if (cpuLimit < cpuRequest) {
            errors.push_back("CPU limit cannot be below request.");
        }

        if (memoryRequest <= 0 || memoryLimit <= 0) {
            errors.push_back("Memory values must be positive.");
        }

        if (memoryLimit < memoryRequest) {
            errors.push_back("Memory limit cannot be below request.");
        }

        return errors;
    }
};

struct Autoscaling {
    int minReplicas;
    int maxReplicas;
    int targetCPU;
    int targetMemory;

    vector<string> validate() const {
        vector<string> errors;

        if (minReplicas < 1 || maxReplicas < minReplicas) {
            errors.push_back("Invalid replica boundaries.");
        }

        if (targetCPU < 1 || targetCPU > 100) {
            errors.push_back("CPU target must be between 1 and 100.");
        }

        if (targetMemory < 1 || targetMemory > 100) {
            errors.push_back("Memory target must be between 1 and 100.");
        }

        return errors;
    }

    int calculateReplicas(
        int current,
        double cpu,
        double memory
    ) const {
        if (current < minReplicas || current > maxReplicas) {
            throw invalid_argument("Current replicas outside configured bounds.");
        }

        if (!isfinite(cpu) || !isfinite(memory) ||
            cpu < 0 || memory < 0) {
            throw invalid_argument("Utilization must be non-negative.");
        }

        int cpuDesired = static_cast<int>(
            ceil(current * cpu / targetCPU)
        );

        int memoryDesired = static_cast<int>(
            ceil(current * memory / targetMemory)
        );

        return max(
            minReplicas,
            min(maxReplicas, max(cpuDesired, memoryDesired))
        );
    }
};

struct RollingUpdate {
    int maxSurge;
    int maxUnavailable;

    vector<string> validate(int replicas) const {
        vector<string> errors;

        if (maxSurge < 0 || maxUnavailable < 0) {
            errors.push_back("Rolling update values cannot be negative.");
        }

        if (replicas < 1) {
            errors.push_back("Replicas must be positive.");
        } else if (maxUnavailable >= replicas && maxSurge == 0) {
            errors.push_back("Rolling update may remove all available replicas.");
        }

        return errors;
    }
};

struct Ingress {
    string host;
    string path;
    string service;
    int port;
    bool tls;

    vector<string> validate() const {
        vector<string> errors;

        if (host.empty() || host.size() > 253 ||
            host.front() == '.' || host.back() == '.') {
            errors.push_back("Invalid ingress hostname.");
        }

        if (path.empty() || path.front() != '/') {
            errors.push_back("Ingress path must start with '/'.");
        }

        if (service.empty()) {
            errors.push_back("Service name is required.");
        }

        if (port < 1 || port > 65535) {
            errors.push_back("Invalid service port.");
        }

        return errors;
    }
};

struct Configuration {
    string name;
    string nameSpace;
    int replicas;

    Resources resources;
    Autoscaling autoscaling;
    RollingUpdate rolling;
    Ingress ingress;

    Probe liveness;
    Probe readiness;
    Probe startup;

    vector<string> validate() const {
        vector<string> errors;

        if (name.empty() || name.size() > 63) {
            errors.push_back("Invalid deployment name.");
        }

        if (nameSpace.empty() || nameSpace.size() > 63) {
            errors.push_back("Invalid namespace.");
        }

        if (replicas < 1) {
            errors.push_back("Replicas must be positive.");
        }

        auto append = [&errors](const vector<string>& items) {
            errors.insert(errors.end(), items.begin(), items.end());
        };

        append(resources.validate());
        append(autoscaling.validate());
        append(rolling.validate(replicas));
        append(ingress.validate());

        append(liveness.validate("Liveness probe"));
        append(readiness.validate("Readiness probe"));
        append(startup.validate("Startup probe"));

        if (replicas < autoscaling.minReplicas ||
            replicas > autoscaling.maxReplicas) {
            errors.push_back("Initial replicas outside autoscaling bounds.");
        }

        return errors;
    }

    void printReport(const vector<string>& errors) const {
        cout << "\nKubernetes Advanced Configuration Report\n";
        cout << "=========================================\n";

        cout << "Deployment: " << name << '\n';
        cout << "Namespace: " << nameSpace << '\n';
        cout << "Replicas: " << replicas << '\n';

        cout << "\nIngress\n";
        cout << "Host: " << ingress.host << '\n';
        cout << "Path: " << ingress.path << '\n';
        cout << "Service: " << ingress.service << '\n';
        cout << "Port: " << ingress.port << '\n';
        cout << "TLS: " << (ingress.tls ? "Enabled" : "Disabled") << '\n';

        cout << "\nResources\n";
        cout << "CPU request: " << resources.cpuRequest << "m\n";
        cout << "CPU limit: " << resources.cpuLimit << "m\n";
        cout << "Memory request: " << resources.memoryRequest << "Mi\n";
        cout << "Memory limit: " << resources.memoryLimit << "Mi\n";

        cout << "\nValidation: "
             << (errors.empty() ? "PASSED" : "FAILED") << '\n';

        for (const auto& error : errors) {
            cout << "- " << error << '\n';
        }

        if (errors.empty()) {
            cout << "\nRolling Update\n";
            cout << "Maximum replicas: "
                 << replicas + rolling.maxSurge << '\n';

            cout << "Minimum available: "
                 << replicas - rolling.maxUnavailable << '\n';
        }
    }
};

int main(int argc, char* argv[]) {
    try {
        if (argc != 1) {
            throw invalid_argument(
                "This standalone example accepts no command-line arguments."
            );
        }

        Configuration config{
            "advanced-web",
            "production",
            3,
            {250, 1000, 256, 512},
            {2, 10, 70, 75},
            {1, 1},
            {"app.example.com", "/", "web-service", 8080, true},
            {"/health/live", 8080},
            {"/health/ready", 8080},
            {"/health/startup", 8080, 0, 10, 2, 30}
        };

        vector<string> errors = config.validate();

        config.printReport(errors);

        if (!errors.empty()) {
            return 1;
        }

        int desired = config.autoscaling.calculateReplicas(
            config.replicas,
            85,
            60
        );

        cout << "\nAutoscaling simulation\n";
        cout << "Current replicas: " << config.replicas << '\n';
        cout << "Desired replicas: " << desired << '\n';

        return 0;

    } catch (const exception& error) {
        cerr << "Error: " << error.what() << '\n';
        return 1;
    }
}
