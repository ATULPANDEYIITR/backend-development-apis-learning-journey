/*
 * Day 120 - Extreme Backend Engineering
 * C++17 weighted production-readiness gates and failure-drill review.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_120_extreme_backend_engineering.cpp -o day120
 */
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

struct Control {
    std::string name, category;
    int weight;
    bool passed, critical;
};

struct FailureDrill {
    std::string scenario, expected, observed;
    bool passed() const { return expected == observed; }
};

class ReadinessAssessment {
    std::vector<Control> controls;
    std::vector<FailureDrill> drills;
public:
    ReadinessAssessment(std::vector<Control> c, std::vector<FailureDrill> d)
        : controls(std::move(c)), drills(std::move(d)) {
        for (const auto& control : controls)
            if (control.weight <= 0) throw std::invalid_argument("Control weight must be positive.");
    }

    void report() const {
        int totalWeight = 0, earned = 0, passedControls = 0, passedDrills = 0;
        bool blocker = false;
        for (const auto& control : controls) {
            totalWeight += control.weight;
            if (control.passed) { earned += control.weight; ++passedControls; }
            if (control.critical && !control.passed) blocker = true;
            std::cout << '[' << (control.passed ? "PASS" : "FAIL") << "] "
                      << control.category << " " << control.name << '\n';
        }
        for (const auto& drill : drills) {
            if (drill.passed()) ++passedDrills;
            else blocker = true;
            std::cout << '[' << (drill.passed() ? "PASS" : "FAIL")
                      << "] DRILL " << drill.scenario << '\n';
        }
        const double score = totalWeight ? 100.0 * earned / totalWeight : 0;
        std::cout << "\nREADINESS SUMMARY\n"
                  << "score_percent: " << std::fixed << std::setprecision(1) << score << '\n'
                  << "passed_controls: " << passedControls << "/" << controls.size() << '\n'
                  << "passed_drills: " << passedDrills << "/" << drills.size() << '\n'
                  << "decision: " << (blocker ? "NO-GO" :
                      (score >= 90 ? "GO - subject to owner approval" : "CONDITIONAL")) << '\n';
    }
};

int main() {
    std::vector<Control> controls{
        {"Token validation and resource authorization", "security", 10, true, true},
        {"TLS and managed secret rotation", "security", 10, true, true},
        {"Input validation and rate limits", "security", 8, true, false},
        {"Capacity test at 3x expected peak", "scalability", 8, true, false},
        {"Database query and connection-pool limits", "performance", 7, true, false},
        {"Timeouts, retries, breaker, and bulkheads", "resilience", 8, true, true},
        {"Logs, metrics, and distributed traces", "observability", 7, true, true},
        {"Backup restore test and measured recovery objective", "recovery", 10, false, true},
        {"Dependency and container vulnerability review", "security", 7, true, false},
        {"Rollback and deployment rehearsal", "operations", 7, true, false}
    };
    std::vector<FailureDrill> drills{
        {"API instance termination", "traffic moved to healthy replica", "traffic moved to healthy replica"},
        {"Database primary loss", "fenced standby promoted", "standby promoted without fencing"},
        {"Message broker outage", "outbox retained and replayed", "outbox retained and replayed"}
    };

    std::cout << "INITIAL PRODUCTION READINESS REVIEW\n";
    ReadinessAssessment(controls, drills).report();

    std::cout << "\nREMEDIATION: restore test completed and fencing drill repeated.\n";
    controls[7].passed = true;
    drills[1].observed = "fenced standby promoted";
    std::cout << "\nUPDATED ASSESSMENT\n";
    ReadinessAssessment(controls, drills).report();
}
