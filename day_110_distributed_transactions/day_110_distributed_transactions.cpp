/*
 * Day 110 - Distributed Transactions
 * C++17 saga compensation and two-phase commit simulation.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_110_distributed_transactions.cpp -o day110
 */
#include <algorithm>
#include <functional>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

struct SagaStep {
    std::string name;
    std::function<void()> action;
    std::function<void()> compensation;
};

class Saga {
    std::vector<SagaStep> steps;
public:
    explicit Saga(std::vector<SagaStep> value) : steps(std::move(value)) {}
    bool execute(const std::string& failAt) {
        std::vector<const SagaStep*> completed;
        try {
            for (const auto& step : steps) {
                std::cout << "EXECUTE " << step.name << '\n';
                if (step.name == failAt) throw std::runtime_error("Injected failure");
                step.action();
                completed.push_back(&step);
            }
            std::cout << "SAGA COMPLETED\n";
            return true;
        } catch (const std::exception& error) {
            std::cout << "SAGA FAILED: " << error.what() << '\n';
            for (auto it = completed.rbegin(); it != completed.rend(); ++it) {
                std::cout << "COMPENSATE " << (*it)->name << '\n';
                (*it)->compensation();
            }
            return false;
        }
    }
};

struct Participant {
    std::string name;
    bool canPrepare = true;
    std::string state = "NEW";
    bool prepare() { state = canPrepare ? "PREPARED" : "VOTE_ABORT"; return canPrepare; }
    void commit() {
        if (state != "PREPARED") throw std::logic_error("Participant is not prepared");
        state = "COMMITTED";
    }
    void abort() {
        if (state == "PREPARED" || state == "VOTE_ABORT") state = "ABORTED";
    }
};

bool twoPhaseCommit(std::vector<Participant>& participants) {
    // Phase one: collect all participant votes before making a global decision.
    bool unanimous = true;
    for (auto& participant : participants) unanimous = participant.prepare() && unanimous;
    // Phase two: commit all prepared participants or abort every prepared participant.
    for (auto& participant : participants) {
        if (unanimous) participant.commit();
        else participant.abort();
    }
    std::cout << "2PC DECISION: " << (unanimous ? "COMMIT" : "ABORT") << '\n';
    for (const auto& p : participants) std::cout << p.name << " " << p.state << '\n';
    return unanimous;
}

int main() {
    Saga saga({
        {"reserve_inventory", [] {}, [] { std::cout << "  release stock\n"; }},
        {"authorize_payment", [] {}, [] { std::cout << "  void authorization\n"; }},
        {"create_shipment", [] {}, [] { std::cout << "  cancel shipment\n"; }}
    });
    std::cout << "SAGA FAILURE EXAMPLE\n";
    saga.execute("create_shipment");

    std::cout << "\n2PC: unanimous prepare\n";
    std::vector<Participant> allYes{{"orders-db"}, {"inventory-db"}, {"ledger-db"}};
    twoPhaseCommit(allYes);

    std::cout << "\n2PC: one negative vote\n";
    std::vector<Participant> oneNo{{"orders-db"}, {"inventory-db", false}, {"ledger-db"}};
    twoPhaseCommit(oneNo);
}
