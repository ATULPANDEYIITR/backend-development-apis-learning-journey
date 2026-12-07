#include <algorithm>
#include <cctype>
#include <exception>
#include <iostream>
#include <map>
#include <queue>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

/*
 * Docker Compose Repository-Independent Orchestration Engine
 *
 * Models multi-container deployments using:
 * - Explicit service domain types
 * - Dependency graph
 * - Topological sorting
 * - Startup and shutdown state transitions
 * - Health checks
 * - Port collision detection
 * - Environment configuration
 * - Profiles
 * - Restart decisions
 * - Deployment eligibility
 *
 * Compile:
 * g++ -std=c++17 -Wall -Wextra -pedantic compose_engine.cpp -o compose_engine
 */

enum class ServiceState {
    Created,
    Starting,
    Running,
    Healthy,
    Unhealthy,
    Failed,
    Stopping,
    Stopped
};

enum class DependencyCondition {
    Started,
    Healthy,
    CompletedSuccessfully
};

enum class RestartPolicy {
    No,
    Always,
    OnFailure,
    UnlessStopped
};

enum class DeploymentStatus {
    Ready,
    Blocked,
    Failed
};

std::string toString(ServiceState state) {
    switch (state) {
        case ServiceState::Created: return "CREATED";
        case ServiceState::Starting: return "STARTING";
        case ServiceState::Running: return "RUNNING";
        case ServiceState::Healthy: return "HEALTHY";
        case ServiceState::Unhealthy: return "UNHEALTHY";
        case ServiceState::Failed: return "FAILED";
        case ServiceState::Stopping: return "STOPPING";
        case ServiceState::Stopped: return "STOPPED";
    }
    throw std::logic_error("Unknown service state");
}

std::string toString(DeploymentStatus status) {
    switch (status) {
        case DeploymentStatus::Ready: return "READY";
        case DeploymentStatus::Blocked: return "BLOCKED";
        case DeploymentStatus::Failed: return "FAILED";
    }
    throw std::logic_error("Unknown deployment status");
}

struct Dependency {
    std::string serviceName;
    DependencyCondition condition;
};

struct PortMapping {
    int hostPort;
    int containerPort;
};

struct HealthCheck {
    std::string command;
    int intervalSeconds = 5;
    int retries = 3;
};

struct Service {
    std::string name;
    std::string image;
    std::vector<Dependency> dependencies;
    std::vector<PortMapping> ports;
    std::map<std::string, std::string> environment;
    std::set<std::string> profiles;
    RestartPolicy restart = RestartPolicy::No;
    bool hasHealthCheck = false;
    HealthCheck healthCheck;
    ServiceState state = ServiceState::Created;
    std::string failureReason;
    int failureCount = 0;
};

struct DeploymentDecision {
    DeploymentStatus status;
    std::vector<std::string> reasons;
    std::vector<std::string> startupOrder;
};

class ComposeEngine {
private:
    std::string projectName;
    std::map<std::string, Service> services;
    std::vector<std::string> events;

    void log(const std::string& event) {
        events.push_back(
            std::to_string(events.size() + 1) + ": " + event
        );
    }

    bool isActive(
        const Service& service,
        const std::set<std::string>& enabledProfiles
    ) const {
        if (service.profiles.empty()) {
            return true;
        }

        for (const auto& profile : service.profiles) {
            if (enabledProfiles.count(profile)) {
                return true;
            }
        }

        return false;
    }

    bool dependencySatisfied(const Dependency& dependency) const {
        const auto it = services.find(dependency.serviceName);

        if (it == services.end()) {
            return false;
        }

        const ServiceState state = it->second.state;

        switch (dependency.condition) {
            case DependencyCondition::Started:
                return state == ServiceState::Starting ||
                       state == ServiceState::Running ||
                       state == ServiceState::Healthy;

            case DependencyCondition::Healthy:
                return state == ServiceState::Healthy;

            case DependencyCondition::CompletedSuccessfully:
                return state == ServiceState::Stopped;
        }

        return false;
    }

public:
    explicit ComposeEngine(std::string name)
        : projectName(std::move(name)) {
        if (projectName.empty()) {
            throw std::invalid_argument("Project name cannot be empty");
        }
    }

    void addService(Service service) {
        if (service.name.empty() || service.image.empty()) {
            throw std::invalid_argument(
                "Service name and image are required"
            );
        }

        if (services.count(service.name)) {
            throw std::invalid_argument(
                "Duplicate service: " + service.name
            );
        }

        for (const auto& port : service.ports) {
            if (port.hostPort < 1 || port.hostPort > 65535 ||
                port.containerPort < 1 || port.containerPort > 65535) {
                throw std::invalid_argument("Invalid port mapping");
            }
        }

        if (service.hasHealthCheck &&
            (service.healthCheck.retries <= 0 ||
             service.healthCheck.intervalSeconds <= 0)) {
            throw std::invalid_argument("Invalid health check");
        }

        services.emplace(service.name, std::move(service));
    }

    void validate() const {
        if (services.empty()) {
            throw std::invalid_argument("No services defined");
        }

        std::set<int> hostPorts;

        for (const auto& entry : services) {
            const Service& service = entry.second;

            for (const auto& port : service.ports) {
                if (!hostPorts.insert(port.hostPort).second) {
                    throw std::invalid_argument(
                        "Duplicate host port: " +
                        std::to_string(port.hostPort)
                    );
                }
            }

            for (const auto& dependency : service.dependencies) {
                if (!services.count(dependency.serviceName)) {
                    throw std::invalid_argument(
                        service.name + " depends on missing service " +
                        dependency.serviceName
                    );
                }

                if (dependency.serviceName == service.name) {
                    throw std::invalid_argument(
                        "Service cannot depend on itself"
                    );
                }
            }
        }

        const auto order = topologicalOrder();

        if (order.size() != services.size()) {
            throw std::logic_error("Invalid dependency graph");
        }
    }

    std::vector<std::string> topologicalOrder(
        const std::set<std::string>& enabledProfiles = {}
    ) const {
        std::map<std::string, int> indegree;
        std::map<std::string, std::vector<std::string>> adjacency;

        for (const auto& entry : services) {
            if (isActive(entry.second, enabledProfiles)) {
                indegree[entry.first] = 0;
            }
        }

        for (const auto& nameEntry : indegree) {
            const Service& service = services.at(nameEntry.first);

            for (const auto& dependency : service.dependencies) {
                if (!indegree.count(dependency.serviceName)) {
                    throw std::invalid_argument(
                        service.name + " requires inactive service " +
                        dependency.serviceName
                    );
                }

                adjacency[dependency.serviceName].push_back(
                    service.name
                );

                indegree[service.name]++;
            }
        }

        std::queue<std::string> ready;

        for (const auto& entry : indegree) {
            if (entry.second == 0) {
                ready.push(entry.first);
            }
        }

        std::vector<std::string> order;

        while (!ready.empty()) {
            const std::string current = ready.front();
            ready.pop();

            order.push_back(current);

            for (const auto& dependent : adjacency[current]) {
                --indegree[dependent];

                if (indegree[dependent] == 0) {
                    ready.push(dependent);
                }
            }
        }

        if (order.size() != indegree.size()) {
            throw std::runtime_error(
                "Circular service dependency detected"
            );
        }

        return order;
    }

    DeploymentDecision evaluate(
        const std::set<std::string>& enabledProfiles = {}
    ) const {
        DeploymentDecision decision;
        decision.status = DeploymentStatus::Ready;

        try {
            validate();
            decision.startupOrder = topologicalOrder(enabledProfiles);

            for (const auto& name : decision.startupOrder) {
                const Service& service = services.at(name);

                if (service.state == ServiceState::Failed ||
                    service.state == ServiceState::Unhealthy) {
                    decision.reasons.push_back(
                        name + " is not ready"
                    );
                    decision.status = DeploymentStatus::Blocked;
                }
            }

        } catch (const std::exception& error) {
            decision.status = DeploymentStatus::Failed;
            decision.reasons.push_back(error.what());
        }

        if (decision.reasons.empty()) {
            decision.reasons.push_back(
                "Configuration and dependency graph are valid"
            );
        }

        return decision;
    }

    void start(
        const std::set<std::string>& enabledProfiles = {}
    ) {
        validate();

        const auto order = topologicalOrder(enabledProfiles);
        std::vector<std::string> started;

        std::cout << "\nStarting project: "
                  << projectName << "\n";

        try {
            for (const auto& name : order) {
                Service& service = services.at(name);

                for (const auto& dependency : service.dependencies) {
                    if (!dependencySatisfied(dependency)) {
                        throw std::runtime_error(
                            name + " cannot start because " +
                            dependency.serviceName +
                            " has not satisfied its dependency condition"
                        );
                    }
                }

                service.state = ServiceState::Starting;
                log("Starting " + name);

                std::cout << "STARTING " << name
                          << " [" << service.image << "]\n";

                service.state = ServiceState::Running;
                started.push_back(name);
                log("Running " + name);

                if (service.hasHealthCheck) {
                    // This standalone model simulates a successful probe.
                    service.state = ServiceState::Healthy;
                    log("Healthy " + name);
                }

                std::cout << "RUNNING  " << name
                          << " [" << toString(service.state) << "]\n";
            }

            log("Project startup completed");

        } catch (...) {
            // Roll back successfully started services.
            for (auto it = started.rbegin(); it != started.rend(); ++it) {
                services.at(*it).state = ServiceState::Stopped;
                log("Rollback " + *it);
            }

            throw;
        }
    }

    void recordFailure(
        const std::string& name,
        const std::string& reason
    ) {
        auto it = services.find(name);

        if (it == services.end()) {
            throw std::invalid_argument("Unknown service: " + name);
        }

        Service& service = it->second;

        service.state = ServiceState::Failed;
        service.failureReason = reason;
        service.failureCount++;

        log("Failure " + name + ": " + reason);

        std::cout << "\nFailure: " << name
                  << " | " << reason << "\n";

        const bool restart =
            service.restart == RestartPolicy::Always ||
            service.restart == RestartPolicy::UnlessStopped ||
            service.restart == RestartPolicy::OnFailure;

        std::cout << "Restart decision: "
                  << (restart ? "RESTART REQUIRED" : "NO RESTART")
                  << "\n";
    }

    void stop(
        const std::set<std::string>& enabledProfiles = {}
    ) {
        auto order = topologicalOrder(enabledProfiles);

        std::cout << "\nStopping project: "
                  << projectName << "\n";

        for (auto it = order.rbegin(); it != order.rend(); ++it) {
            Service& service = services.at(*it);

            if (service.state == ServiceState::Running ||
                service.state == ServiceState::Healthy ||
                service.state == ServiceState::Unhealthy ||
                service.state == ServiceState::Failed) {

                service.state = ServiceState::Stopping;
                log("Stopping " + service.name);

                service.state = ServiceState::Stopped;
                log("Stopped " + service.name);

                std::cout << "STOPPED  " << service.name << "\n";
            }
        }
    }

    void report() const {
        std::cout << "\n========== DEPLOYMENT REPORT ==========\n";
        std::cout << "Project: " << projectName << "\n";

        for (const auto& entry : services) {
            const Service& service = entry.second;

            std::cout << "\nService: " << service.name
                      << "\nImage: " << service.image
                      << "\nState: " << toString(service.state)
                      << "\nDependencies: ";

            if (service.dependencies.empty()) {
                std::cout << "none";
            }

            for (const auto& dependency : service.dependencies) {
                std::cout << dependency.serviceName << " ";
            }

            if (!service.failureReason.empty()) {
                std::cout << "\nFailure: " << service.failureReason;
            }

            std::cout << "\n";
        }

        std::cout << "\nEvent log:\n";

        for (const auto& event : events) {
            std::cout << event << "\n";
        }
    }
};

Service makeService(
    const std::string& name,
    const std::string& image,
    std::vector<Dependency> dependencies = {},
    std::vector<PortMapping> ports = {},
    bool healthcheck = false,
    RestartPolicy restart = RestartPolicy::No
) {
    Service service;

    service.name = name;
    service.image = image;
    service.dependencies = std::move(dependencies);
    service.ports = std::move(ports);
    service.hasHealthCheck = healthcheck;
    service.restart = restart;

    service.healthCheck = {
        "health probe",
        5,
        3
    };

    return service;
}

void runTests() {
    ComposeEngine engine("test-project");

    engine.addService(
        makeService("database", "postgres:18", {}, {}, true)
    );

    engine.addService(
        makeService(
            "api",
            "application-api:1.0",
            {
                {"database", DependencyCondition::Healthy}
            }
        )
    );

    const auto order = engine.topologicalOrder();

    if (order.size() != 2 ||
        order[0] != "database" ||
        order[1] != "api") {
        throw std::runtime_error("Dependency ordering test failed");
    }

    bool rejected = false;

    try {
        ComposeEngine cyclic("cycle-test");

        cyclic.addService(
            makeService(
                "a", "image-a",
                {{"b", DependencyCondition::Started}}
            )
        );

        cyclic.addService(
            makeService(
                "b", "image-b",
                {{"a", DependencyCondition::Started}}
            )
        );

        cyclic.validate();

    } catch (const std::exception&) {
        rejected = true;
    }

    if (!rejected) {
        throw std::runtime_error("Cycle detection test failed");
    }

    rejected = false;

    try {
        ComposeEngine invalid("port-test");

        invalid.addService(
            makeService(
                "a", "image-a", {}, {{8080, 80}}
            )
        );

        invalid.addService(
            makeService(
                "b", "image-b", {}, {{8080, 81}}
            )
        );

        invalid.validate();

    } catch (const std::exception&) {
        rejected = true;
    }

    if (!rejected) {
        throw std::runtime_error("Port collision test failed");
    }

    std::cout << "All C++ assertions passed.\n";
}

int main() {
    try {
        runTests();

        ComposeEngine engine("enterprise-platform");

        engine.addService(
            makeService(
                "database",
                "postgres:18",
                {},
                {{5432, 5432}},
                true,
                RestartPolicy::UnlessStopped
            )
        );

        engine.addService(
            makeService(
                "cache",
                "redis:8",
                {},
                {},
                true,
                RestartPolicy::Always
            )
        );

        engine.addService(
            makeService(
                "api",
                "enterprise-api:1.0",
                {
                    {"database", DependencyCondition::Healthy},
                    {"cache", DependencyCondition::Healthy}
                },
                {{8000, 8000}},
                true,
                RestartPolicy::OnFailure
            )
        );

        engine.addService(
            makeService(
                "web",
                "nginx:alpine",
                {
                    {"api", DependencyCondition::Healthy}
                },
                {{8080, 80}},
                false,
                RestartPolicy::UnlessStopped
            )
        );

        Service worker = makeService(
            "worker",
            "enterprise-worker:1.0",
            {
                {"database", DependencyCondition::Healthy},
                {"cache", DependencyCondition::Healthy}
            },
            {},
            false,
            RestartPolicy::OnFailure
        );

        worker.profiles.insert("background");
        engine.addService(worker);

        const auto decision = engine.evaluate({"background"});

        std::cout << "\nDeployment eligibility: "
                  << toString(decision.status) << "\n";

        for (const auto& reason : decision.reasons) {
            std::cout << "Reason: " << reason << "\n";
        }

        if (decision.status != DeploymentStatus::Ready) {
            return 1;
        }

        engine.start({"background"});

        engine.recordFailure(
            "api",
            "Simulated unexpected process termination"
        );

        engine.report();

        // The failure is recorded after the startup demonstration.
        engine.stop({"background"});

        std::cout << "\nSimulation completed successfully.\n";

        return 0;

    } catch (const std::exception& error) {
        std::cerr << "ERROR: " << error.what() << "\n";
        return 1;
    }
}
