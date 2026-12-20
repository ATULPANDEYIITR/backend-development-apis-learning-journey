/*
 * Day 113 - Monitoring
 * C++17 monitoring window: latency, throughput, errors, saturation, alerts.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_113_monitoring.cpp -o day113
 */
#include <algorithm>
#include <cmath>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

struct Sample {
    double latencyMs;
    int statusCode;
    int activeRequests;
    int capacity;
};

double percentile(std::vector<double> values, double p) {
    if (values.empty() || p <= 0 || p > 100)
        throw std::invalid_argument("Invalid percentile input.");
    std::sort(values.begin(), values.end());
    const auto index = static_cast<std::size_t>(
        std::max(0.0, std::ceil(p / 100.0 * values.size()) - 1.0));
    return values.at(index);
}

struct Report {
    int requests;
    double throughput;
    double p50;
    double p95;
    double errorRate;
    double saturation;
};

Report summarize(const std::vector<Sample>& samples, double windowSeconds) {
    if (samples.empty() || windowSeconds <= 0)
        throw std::invalid_argument("A non-empty sample set and positive window are required.");
    std::vector<double> latency;
    int errors = 0;
    double maxSaturation = 0;
    for (const auto& sample : samples) {
        if (sample.latencyMs < 0 || sample.capacity <= 0 || sample.activeRequests < 0)
            throw std::invalid_argument("Invalid metric sample.");
        latency.push_back(sample.latencyMs);
        if (sample.statusCode >= 500) ++errors;
        maxSaturation = std::max(maxSaturation,
            100.0 * sample.activeRequests / sample.capacity);
    }
    return {static_cast<int>(samples.size()), samples.size() / windowSeconds,
            percentile(latency, 50), percentile(latency, 95),
            100.0 * errors / samples.size(), maxSaturation};
}

int main() {
    const std::vector<Sample> samples{
        {80, 200, 30, 100}, {120, 200, 45, 100}, {640, 503, 92, 100},
        {510, 200, 88, 100}, {95, 201, 70, 100}, {720, 500, 96, 100}
    };
    try {
        const Report r = summarize(samples, 10);
        std::cout << "requests=" << r.requests << '\n'
                  << "throughput_rps=" << r.throughput << '\n'
                  << "p50_latency_ms=" << r.p50 << '\n'
                  << "p95_latency_ms=" << r.p95 << '\n'
                  << "error_rate_percent=" << r.errorRate << '\n'
                  << "max_saturation_percent=" << r.saturation << '\n';
        if (r.p95 > 500) std::cout << "ALERT HIGH_P95_LATENCY\n";
        if (r.errorRate > 2) std::cout << "ALERT ERROR_BUDGET_BURN\n";
        if (r.saturation > 85) std::cout << "ALERT HIGH_RESOURCE_SATURATION\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
