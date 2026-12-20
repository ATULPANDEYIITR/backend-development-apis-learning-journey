/*
 * Day 108 - Microservices Architecture
 * C++17 service registry and dependency graph simulator.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_108_microservices_architecture.cpp -o day108
 * Run:   ./day108
 */
#include <algorithm>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

struct Service {
    std::string name;
    std::string baseUrl;
    std::string owner;
    std::vector<std::string> dependencies;
};

class ServiceRegistry {
private:
    std::map<std::string, Service> services;

    void visit(const std::string& name, std::set<std::string>& visiting,
               std::set<std::string>& visited, std::vector<std::string>& order) const {
        if (visiting.count(name)) throw std::runtime_error("Dependency cycle at " + name);
        if (visited.count(name)) return;
        auto it = services.find(name);
        if (it == services.end()) throw std::runtime_error("Unknown dependency: " + name);
        visiting.insert(name);
        for (const auto& dependency : it->second.dependencies)
            visit(dependency, visiting, visited, order);
        visiting.erase(name);
        visited.insert(name);
        order.push_back(name);
    }

public:
    void registerService(const Service& service) {
        if (service.name.empty() || service.owner.empty())
            throw std::invalid_argument("Service name and owner are required.");
        if (service.baseUrl.rfind("http://", 0) != 0 &&
            service.baseUrl.rfind("https://", 0) != 0)
            throw std::invalid_argument("Service URL must use HTTP or HTTPS.");
        if (services.count(service.name))
            throw std::invalid_argument("Duplicate service: " + service.name);
        services.emplace(service.name, service);
    }

    std::string resolve(const std::string& name) const {
        auto it = services.find(name);
        if (it == services.end()) throw std::runtime_error("Service not registered: " + name);
        return it->second.baseUrl;
    }

    std::vector<std::string> dependencyErrors() const {
        std::vector<std::string> errors;
        for (const auto& [name, service] : services)
            for (const auto& dependency : service.dependencies)
                if (!services.count(dependency))
                    errors.push_back(name + " depends on unknown service " + dependency);
        return errors;
    }

    std::vector<std::string> callPlan(const std::string& start) const {
        std::set<std::string> visiting, visited;
        std::vector<std::string> order;
        visit(start, visiting, visited, order);
        return order;
    }
};

int main() {
    try {
        ServiceRegistry registry;
        registry.registerService({"identity", "http://identity:8000", "Platform", {}});
        registry.registerService({"catalog", "http://catalog:8000", "Commerce", {"identity"}});
        registry.registerService({"inventory", "http://inventory:8000", "Operations", {}});
        registry.registerService({"orders", "http://orders:8000", "Commerce",
                                  {"identity", "catalog", "inventory"}});

        std::cout << "orders resolves to " << registry.resolve("orders") << '\n';
        const auto errors = registry.dependencyErrors();
        std::cout << "Dependency configuration: " << (errors.empty() ? "valid" : "invalid") << '\n';
        std::cout << "Dependency-first plan: ";
        for (const auto& name : registry.callPlan("orders")) std::cout << name << ' ';
        std::cout << '\n';
        try {
            registry.resolve("payments");
        } catch (const std::exception& error) {
            std::cout << "Expected discovery failure: " << error.what() << '\n';
        }
        std::cout << "A real deployment also needs health-aware discovery, timeouts, "
                     "authentication, and versioned service contracts.\n";
    } catch (const std::exception& error) {
        std::cerr << "Configuration error: " << error.what() << '\n';
        return 1;
    }
    return 0;
}
