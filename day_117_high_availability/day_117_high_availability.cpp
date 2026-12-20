/*
 * Day 117 - High Availability
 * C++17 primary/standby failover simulation with replication-lag selection.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_117_high_availability.cpp -o day117
 */
#include <algorithm>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

struct Node {
    std::string name;
    std::string role;
    bool available;
    double replicationLagSeconds;
};

class Cluster {
    std::vector<Node> nodes;
    std::size_t primaryIndex;
public:
    explicit Cluster(std::vector<Node> input) : nodes(std::move(input)), primaryIndex(0) {
        int primaries = 0;
        for (std::size_t i = 0; i < nodes.size(); ++i) {
            if (nodes[i].role == "PRIMARY") { ++primaries; primaryIndex = i; }
        }
        if (primaries != 1) throw std::invalid_argument("Exactly one primary is required.");
    }
    void show() const {
        for (const auto& node : nodes)
            std::cout << node.name << " " << node.role << " available=" << node.available
                      << " lag=" << node.replicationLagSeconds << "s\n";
    }
    void failover(double maxLag, double detectionSeconds) {
        if (nodes[primaryIndex].available) throw std::logic_error("Primary is healthy.");
        std::size_t candidate = nodes.size();
        for (std::size_t i = 0; i < nodes.size(); ++i) {
            if (nodes[i].available && nodes[i].role == "STANDBY" &&
                nodes[i].replicationLagSeconds <= maxLag &&
                (candidate == nodes.size() ||
                 nodes[i].replicationLagSeconds < nodes[candidate].replicationLagSeconds)) {
                candidate = i;
            }
        }
        if (candidate == nodes.size()) throw std::runtime_error("No eligible standby is available.");
        nodes[candidate].role = "PRIMARY";
        primaryIndex = candidate;
        std::cout << "Promoted: " << nodes[candidate].name << '\n';
        std::cout << "Estimated RPO: " << nodes[candidate].replicationLagSeconds << " seconds\n";
        std::cout << "Estimated RTO: " << detectionSeconds << " seconds\n";
    }
};

int main() {
    try {
        Cluster cluster({
            {"db-primary", "PRIMARY", false, 0.0},
            {"db-standby-a", "STANDBY", true, 2.0},
            {"db-standby-b", "STANDBY", true, 0.5}
        });
        std::cout << "Before failover:\n";
        cluster.show();
        cluster.failover(5.0, 12.0);
        std::cout << "After failover:\n";
        cluster.show();
        std::cout << "Production systems need fencing, quorum, backups, restore drills, and failback.\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
