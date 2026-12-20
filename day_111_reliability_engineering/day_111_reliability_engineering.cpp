/*
 * Day 111 - Reliability Engineering
 * C++17 retry, circuit breaker, bulkhead, and fallback simulation.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_111_reliability_engineering.cpp -o day111
 */
#include <algorithm>
#include <iomanip>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

struct RetryPolicy {
    int maxAttempts = 4;
    double baseDelay = 0.5;
    double maxDelay = 4.0;

    std::vector<double> delays(unsigned seed = 7) const {
        if (maxAttempts < 1 || baseDelay < 0 || maxDelay < 0)
            throw std::invalid_argument("Invalid retry policy.");
        std::mt19937 generator(seed);
        std::vector<double> result;
        for (int attempt = 0; attempt < maxAttempts - 1; ++attempt) {
            const double cap = std::min(maxDelay, baseDelay * (1 << attempt));
            std::uniform_real_distribution<double> distribution(0.0, cap);
            result.push_back(distribution(generator));
        }
        return result;
    }
};

class CircuitBreaker {
    int threshold;
    double resetTimeout;
    int failures = 0;
    double openedAt = 0;
    std::string state = "CLOSED";
public:
    CircuitBreaker(int limit, double timeout) : threshold(limit), resetTimeout(timeout) {
        if (limit < 1 || timeout <= 0) throw std::invalid_argument("Invalid breaker settings.");
    }
    bool allow(double now) {
        if (state == "OPEN") {
            if (now - openedAt >= resetTimeout) { state = "HALF_OPEN"; return true; }
            return false;
        }
        return state != "HALF_OPEN";
    }
    void success() { failures = 0; state = "CLOSED"; openedAt = 0; }
    void failure(double now) {
        ++failures;
        if (state == "HALF_OPEN" || failures >= threshold) { state = "OPEN"; openedAt = now; }
    }
    const std::string& status() const { return state; }
};

class Bulkhead {
    int capacity;
    int inFlight = 0;
public:
    explicit Bulkhead(int limit) : capacity(limit) {
        if (limit < 1) throw std::invalid_argument("Bulkhead capacity must be positive.");
    }
    bool acquire() {
        if (inFlight >= capacity) return false;
        ++inFlight;
        return true;
    }
    void release() {
        if (inFlight == 0) throw std::logic_error("No slot is held.");
        --inFlight;
    }
};

int main() {
    try {
        RetryPolicy policy;
        std::cout << "Retry delays:";
        for (double delay : policy.delays()) std::cout << ' ' << std::fixed << std::setprecision(3) << delay;
        std::cout << '\n';

        CircuitBreaker breaker(2, 5.0);
        for (double now : {1.0, 2.0}) {
            if (breaker.allow(now)) breaker.failure(now);
            std::cout << "time " << now << " state " << breaker.status() << '\n';
        }
        std::cout << "time 3 allowed: " << breaker.allow(3.0) << '\n';
        std::cout << "time 7.1 allowed: " << breaker.allow(7.1)
                  << " state " << breaker.status() << '\n';
        breaker.success();
        std::cout << "after successful trial: " << breaker.status() << '\n';

        Bulkhead bulkhead(2);
        std::cout << "Bulkhead slots: " << bulkhead.acquire() << ' '
                  << bulkhead.acquire() << ' ' << bulkhead.acquire() << '\n';
        bulkhead.release();
        std::cout << "After release: " << bulkhead.acquire() << '\n';
        std::cout << "Fallback response: cached response\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
