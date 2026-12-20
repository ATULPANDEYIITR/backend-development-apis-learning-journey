/*
 * Day 109 - Distributed Systems
 * C++17 replication, quorum, and partition simulation.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_109_distributed_systems.cpp -o day109
 */
#include <algorithm>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

struct Replica {
    std::string name;
    bool available = true;
    std::string value = "initial";
    int version = 0;
};

class ReplicatedStore {
    std::vector<Replica> replicas;

public:
    explicit ReplicatedStore(const std::vector<std::string>& names) {
        if (names.size() < 3) throw std::invalid_argument("At least three replicas are required.");
        for (const auto& name : names) replicas.push_back({name, true, "initial", 0});
    }

    void setAvailable(const std::string& name, bool available) {
        auto it = std::find_if(replicas.begin(), replicas.end(),
            [&](const Replica& r) { return r.name == name; });
        if (it == replicas.end()) throw std::out_of_range("Unknown replica: " + name);
        it->available = available;
    }

    int write(const std::string& value, int quorum) {
        if (quorum < 1 || quorum > static_cast<int>(replicas.size()))
            throw std::invalid_argument("Invalid write quorum.");
        int reachable = 0, version = 1;
        for (const auto& r : replicas) {
            version = std::max(version, r.version + 1);
            if (r.available) ++reachable;
        }
        if (reachable < quorum) throw std::runtime_error("Write quorum unavailable.");
        for (auto& r : replicas) {
            if (r.available) { r.value = value; r.version = version; }
        }
        return version;
    }

    std::pair<std::string, int> read(bool quorumMode, int quorum = 1) const {
        const Replica* chosen = nullptr;
        int reachable = 0;
        for (const auto& r : replicas) {
            if (!r.available) continue;
            ++reachable;
            if (!chosen || (quorumMode && r.version > chosen->version)) chosen = &r;
        }
        if (!chosen) throw std::runtime_error("No replica is reachable.");
        if (quorumMode && reachable < quorum) throw std::runtime_error("Read quorum unavailable.");
        return {chosen->value, chosen->version};
    }

    void show() const {
        for (const auto& r : replicas)
            std::cout << r.name << " " << (r.available ? "UP" : "PARTITIONED")
                      << " value=" << r.value << " version=" << r.version << '\n';
    }
};

int main() {
    try {
        ReplicatedStore store({"replica-a", "replica-b", "replica-c"});
        store.write("profile-v1", 2);
        store.setAvailable("replica-c", false);
        store.write("profile-v2", 2);
        auto strongRead = store.read(true, 2);
        std::cout << "Quorum read: " << strongRead.first << " v" << strongRead.second << '\n';
        auto localRead = store.read(false);
        std::cout << "Local read: " << localRead.first << " v" << localRead.second << '\n';
        store.show();

        store.setAvailable("replica-a", false);
        try { store.write("profile-v3", 2); }
        catch (const std::exception& error) {
            std::cout << "Consistency-oriented write rejected: " << error.what() << '\n';
        }
        auto availableRead = store.read(false);
        std::cout << "Local availability: " << availableRead.first << '\n';
        std::cout << "CAP concerns the choice exposed during a network partition; "
                     "this is not a consensus implementation.\n";
    } catch (const std::exception& error) {
        std::cerr << "Simulation error: " << error.what() << '\n';
        return 1;
    }
    return 0;
}
