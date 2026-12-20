/*
 * Day 115 - Performance Engineering
 * C++17 lookup benchmark with elapsed-time and memory-size observations.
 * Build: g++ -std=c++17 -O2 -Wall -Wextra -pedantic day_115_performance_engineering.cpp -o day115
 */
#include <chrono>
#include <iostream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

using Clock = std::chrono::steady_clock;

std::string linearLookup(const std::vector<std::pair<int, std::string>>& records, int target) {
    for (const auto& item : records)
        if (item.first == target) return item.second;
    return "";
}

template <typename Operation>
double benchmark(const std::string& label, Operation operation, int iterations = 5000) {
    const auto start = Clock::now();
    for (int i = 0; i < iterations; ++i) operation();
    const auto end = Clock::now();
    const double ms = std::chrono::duration<double, std::milli>(end - start).count();
    std::cout << label << ": " << ms << " ms for " << iterations << " iterations\n";
    return ms;
}

int main() {
    std::vector<std::pair<int, std::string>> records;
    std::unordered_map<int, std::string> index;
    for (int i = 0; i < 20000; ++i) {
        records.emplace_back(i, "customer-" + std::to_string(i));
        index.emplace(i, "customer-" + std::to_string(i));
    }
    constexpr int target = 19999;
    if (linearLookup(records, target) != index.at(target))
        throw std::runtime_error("Lookup implementations disagree.");

    benchmark("Linear scan", [&] { (void)linearLookup(records, target); });
    benchmark("Hash lookup", [&] { (void)index.at(target); });
    std::cout << "Vector capacity: " << records.capacity() << " records\n";
    std::cout << "Hash buckets: " << index.bucket_count() << '\n';
    std::cout << "Complexity: scan O(n), average hash lookup O(1); memory is a trade-off.\n";
}
