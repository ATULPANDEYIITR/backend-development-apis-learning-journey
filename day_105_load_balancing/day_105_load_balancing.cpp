#include <algorithm>
#include <cstdint>
#include <exception>
#include <iostream>
#include <limits>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

/*
 * Load Balancing Simulator
 * Standard: C++17
 *
 * Features:
 * - Horizontal scaling
 * - Health checks
 * - Round-robin
 * - Least-connections
 * - Weighted round-robin
 * - Connection tracking
 * - Graceful draining
 * - Input validation
 */

enum class Algorithm {
    ROUND_ROBIN,
    LEAST_CONNECTIONS,
    WEIGHTED_ROUND_ROBIN
};

struct Server {
    std::string id;
    std::string address;
    int weight;
    bool healthy = true;
    bool draining = false;
    std::uint64_t activeConnections = 0;
    std::uint64_t totalRequests = 0;

    Server(
        const std::string& serverId,
        const std::string& serverAddress,
        int serverWeight = 1
    ) :
        id(serverId),
        address(serverAddress),
        weight(serverWeight) {

        if (id.empty()) {
            throw std::invalid_argument("Server ID cannot be empty.");
        }

        if (address.empty()) {
            throw std::invalid_argument("Address cannot be empty.");
        }

        if (weight <= 0) {
            throw std::invalid_argument("Weight must be positive.");
        }
    }
};

class LoadBalancer {
private:
    std::map<std::string, Server> servers;
    Algorithm algorithm;

    std::uint64_t roundRobinIndex = 0;
    std::uint64_t weightedIndex = 0;

    Server& getServer(const std::string& id) {
        auto it = servers.find(id);

        if (it == servers.end()) {
            throw std::runtime_error("Unknown server: " + id);
        }

        return it->second;
    }

    std::vector<Server*> availableServers() {
        std::vector<Server*> available;

        for (auto& entry : servers) {
            Server& server = entry.second;

            if (server.healthy && !server.draining) {
                available.push_back(&server);
            }
        }

        return available;
    }

    Server* selectRoundRobin(
        const std::vector<Server*>& available
    ) {
        const std::size_t index =
            static_cast<std::size_t>(
                roundRobinIndex % available.size()
            );

        ++roundRobinIndex;

        return available[index];
    }

    Server* selectLeastConnections(
        const std::vector<Server*>& available
    ) {
        return *std::min_element(
            available.begin(),
            available.end(),
            [](const Server* a, const Server* b) {
                if (a->activeConnections != b->activeConnections) {
                    return a->activeConnections < b->activeConnections;
                }

                if (a->totalRequests != b->totalRequests) {
                    return a->totalRequests < b->totalRequests;
                }

                return a->id < b->id;
            }
        );
    }

    Server* selectWeightedRoundRobin(
        const std::vector<Server*>& available
    ) {
        std::uint64_t totalWeight = 0;

        for (const Server* server : available) {
            if (
                totalWeight >
                std::numeric_limits<std::uint64_t>::max() -
                static_cast<std::uint64_t>(server->weight)
            ) {
                throw std::overflow_error("Total weight overflow.");
            }

            totalWeight += static_cast<std::uint64_t>(server->weight);
        }

        const std::uint64_t position = weightedIndex % totalWeight;
        ++weightedIndex;

        std::uint64_t current = 0;

        for (Server* server : available) {
            current += static_cast<std::uint64_t>(server->weight);

            if (position < current) {
                return server;
            }
        }

        throw std::runtime_error("Weighted selection failed.");
    }

public:
    explicit LoadBalancer(
        Algorithm selectedAlgorithm = Algorithm::ROUND_ROBIN
    ) : algorithm(selectedAlgorithm) {}

    void addServer(const Server& server) {
        if (servers.find(server.id) != servers.end()) {
            throw std::runtime_error("Server already exists.");
        }

        servers.emplace(server.id, server);

        std::cout << "Added server: " << server.id << '\n';
    }

    void removeServer(const std::string& id) {
        Server& server = getServer(id);

        if (server.activeConnections > 0) {
            server.draining = true;
            std::cout << "Server marked for draining: "
                      << id << '\n';
            return;
        }

        servers.erase(id);
        std::cout << "Removed server: " << id << '\n';
    }

    void setHealth(const std::string& id, bool healthy) {
        Server& server = getServer(id);
        server.healthy = healthy;

        std::cout << id << ": "
                  << (healthy ? "HEALTHY" : "UNHEALTHY")
                  << '\n';
    }

    void healthCheckAll() {
        for (auto& entry : servers) {
            Server& server = entry.second;

            if (server.draining) {
                continue;
            }

            std::cout << "Health check: " << server.id
                      << " -> "
                      << (server.healthy ? "PASS" : "FAIL")
                      << '\n';
        }
    }

    void setAlgorithm(Algorithm selectedAlgorithm) {
        algorithm = selectedAlgorithm;
    }

    Server& selectServer() {
        std::vector<Server*> available = availableServers();

        if (available.empty()) {
            throw std::runtime_error(
                "No healthy servers available."
            );
        }

        switch (algorithm) {
            case Algorithm::ROUND_ROBIN:
                return *selectRoundRobin(available);

            case Algorithm::LEAST_CONNECTIONS:
                return *selectLeastConnections(available);

            case Algorithm::WEIGHTED_ROUND_ROBIN:
                return *selectWeightedRoundRobin(available);
        }

        throw std::runtime_error("Invalid algorithm.");
    }

    std::string dispatchRequest() {
        Server& server = selectServer();

        if (
            server.activeConnections ==
            std::numeric_limits<std::uint64_t>::max()
        ) {
            throw std::overflow_error("Connection counter overflow.");
        }

        if (
            server.totalRequests ==
            std::numeric_limits<std::uint64_t>::max()
        ) {
            throw std::overflow_error("Request counter overflow.");
        }

        ++server.activeConnections;
        ++server.totalRequests;

        std::cout << "Request routed to: "
                  << server.id << '\n';

        return server.id;
    }

    void completeRequest(const std::string& id) {
        Server& server = getServer(id);

        if (server.activeConnections == 0) {
            throw std::runtime_error(
                "No active connection to complete."
            );
        }

        --server.activeConnections;

        if (server.draining && server.activeConnections == 0) {
            servers.erase(id);
            std::cout << "Drained server removed: "
                      << id << '\n';
        }
    }

    void scaleOut(const Server& server) {
        addServer(server);
    }

    void scaleIn(const std::string& id) {
        removeServer(id);
    }

    void displayStatus() const {
        std::cout << "\nLOAD BALANCER STATUS\n";

        for (const auto& entry : servers) {
            const Server& server = entry.second;

            std::cout
                << "ID=" << server.id
                << " Address=" << server.address
                << " Healthy=" << server.healthy
                << " Connections=" << server.activeConnections
                << " Requests=" << server.totalRequests
                << " Weight=" << server.weight
                << " Draining=" << server.draining
                << '\n';
        }
    }
};

int main() {
    try {
        LoadBalancer balancer;

        balancer.addServer(Server("S1", "10.0.0.1:8080", 3));
        balancer.addServer(Server("S2", "10.0.0.2:8080", 2));
        balancer.addServer(Server("S3", "10.0.0.3:8080", 1));

        std::cout << "\nROUND ROBIN\n";

        std::vector<std::string> requests;

        for (int i = 0; i < 6; ++i) {
            requests.push_back(balancer.dispatchRequest());
        }

        balancer.displayStatus();

        for (const auto& id : requests) {
            balancer.completeRequest(id);
        }

        std::cout << "\nHEALTH CHECK\n";
        balancer.setHealth("S2", false);

        std::cout << "\nLEAST CONNECTIONS\n";

        balancer.setAlgorithm(Algorithm::LEAST_CONNECTIONS);

        std::vector<std::string> activeRequests;

        for (int i = 0; i < 5; ++i) {
            activeRequests.push_back(balancer.dispatchRequest());
        }

        balancer.displayStatus();

        std::cout << "\nHORIZONTAL SCALING OUT\n";

        balancer.scaleOut(
            Server("S4", "10.0.0.4:8080", 2)
        );

        balancer.setHealth("S2", true);

        std::cout << "\nWEIGHTED ROUND ROBIN\n";

        balancer.setAlgorithm(
            Algorithm::WEIGHTED_ROUND_ROBIN
        );

        for (int i = 0; i < 6; ++i) {
            std::string id = balancer.dispatchRequest();
            balancer.completeRequest(id);
        }

        std::cout << "\nHORIZONTAL SCALING IN\n";

        balancer.scaleIn("S4");

        for (const auto& id : activeRequests) {
            balancer.completeRequest(id);
        }

        balancer.displayStatus();

    } catch (const std::exception& error) {
        std::cerr << "Load balancer error: "
                  << error.what() << '\n';

        return 1;
    }

    return 0;
}
