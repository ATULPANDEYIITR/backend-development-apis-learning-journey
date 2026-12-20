/*
 * Day 116 - Advanced API Performance
 * C++17 LRU cache, connection pool, and batch chunking.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_116_advanced_api_performance.cpp -o day116
 */
#include <iostream>
#include <list>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

class LruCache {
    using Entry = std::pair<std::string, std::string>;
    std::size_t capacity;
    std::list<Entry> recent;
    std::unordered_map<std::string, std::list<Entry>::iterator> lookup;
public:
    explicit LruCache(std::size_t limit) : capacity(limit) {
        if (limit == 0) throw std::invalid_argument("Cache capacity must be positive.");
    }
    void put(const std::string& key, const std::string& value) {
        auto it = lookup.find(key);
        if (it != lookup.end()) {
            recent.erase(it->second);
            lookup.erase(it);
        }
        recent.emplace_front(key, value);
        lookup[key] = recent.begin();
        if (lookup.size() > capacity) {
            lookup.erase(recent.back().first);
            recent.pop_back();
        }
    }
    std::string get(const std::string& key) {
        auto it = lookup.find(key);
        if (it == lookup.end()) return "";
        recent.splice(recent.begin(), recent, it->second);
        return it->second->second;
    }
    void showKeys() const {
        for (const auto& entry : recent) std::cout << entry.first << ' ';
        std::cout << '\n';
    }
};

class ConnectionPool {
    std::vector<bool> inUse;
public:
    explicit ConnectionPool(std::size_t size) : inUse(size, false) {
        if (size == 0) throw std::invalid_argument("Pool size must be positive.");
    }
    int acquire() {
        for (std::size_t i = 0; i < inUse.size(); ++i) {
            if (!inUse[i]) { inUse[i] = true; return static_cast<int>(i + 1); }
        }
        return -1;
    }
    void release(int id) {
        if (id < 1 || static_cast<std::size_t>(id) > inUse.size() || !inUse[id - 1])
            throw std::logic_error("Connection is unknown or not leased.");
        inUse[id - 1] = false;
    }
};

std::vector<std::vector<int>> batches(const std::vector<int>& ids, std::size_t batchSize) {
    if (batchSize == 0) throw std::invalid_argument("Batch size must be positive.");
    std::vector<std::vector<int>> result;
    for (std::size_t i = 0; i < ids.size(); i += batchSize) {
        const auto end = std::min(ids.size(), i + batchSize);
        result.emplace_back(ids.begin() + i, ids.begin() + end);
    }
    return result;
}

int main() {
    try {
        LruCache cache(2);
        cache.put("product:1", "Keyboard");
        cache.put("product:2", "Mouse");
        std::cout << "Cache hit: " << cache.get("product:1") << '\n';
        cache.put("product:3", "Monitor");
        std::cout << "LRU keys after eviction: ";
        cache.showKeys();

        ConnectionPool pool(2);
        int first = pool.acquire(), second = pool.acquire();
        std::cout << "Pool leases: " << first << ", " << second << '\n';
        std::cout << "Third acquisition while full: " << pool.acquire() << '\n';
        pool.release(first);
        std::cout << "After release: " << pool.acquire() << '\n';

        for (const auto& batch : batches({1, 2, 3, 4, 5}, 2)) {
            std::cout << "Batch:";
            for (int id : batch) std::cout << ' ' << id;
            std::cout << '\n';
        }
        std::cout << "Use asynchronous I/O to overlap network waits; never exceed "
                     "the dependency's safe concurrency budget.\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
