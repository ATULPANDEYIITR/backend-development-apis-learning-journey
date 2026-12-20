/*
 * Day 118 - System Design
 * C++17 URL shortener model and capacity estimation.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_118_system_design.cpp -o day118
 */
#include <cmath>
#include <iostream>
#include <stdexcept>
#include <string>
#include <unordered_map>

const std::string ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";

std::string encodeBase62(unsigned long long number) {
    if (number == 0) return "0";
    std::string result;
    while (number > 0) {
        result.insert(result.begin(), ALPHABET[number % 62]);
        number /= 62;
    }
    return result;
}

struct CapacityPlan {
    double readsPerSecond;
    double writesPerSecond;
    double recordBytes;
    double retentionDays;
    double peakFactor = 3.0;

    void print() const {
        if (readsPerSecond <= 0 || writesPerSecond <= 0 ||
            recordBytes <= 0 || retentionDays <= 0)
            throw std::invalid_argument("Capacity inputs must be positive.");
        const double dailyWrites = writesPerSecond * 86400;
        const double rawGb = dailyWrites * retentionDays * recordBytes / (1024.0 * 1024.0 * 1024.0);
        std::cout << "daily_writes=" << dailyWrites << '\n'
                  << "peak_read_rps=" << std::ceil(readsPerSecond * peakFactor) << '\n'
                  << "peak_write_rps=" << std::ceil(writesPerSecond * peakFactor) << '\n'
                  << "raw_storage_gb=" << rawGb << '\n';
    }
};

class ShortUrlService {
    unsigned long long nextId = 1000;
    std::string domain;
    std::unordered_map<std::string, std::string> byCode;
    std::unordered_map<std::string, std::string> byUrl;
public:
    explicit ShortUrlService(std::string publicDomain) : domain(std::move(publicDomain)) {
        if (domain.rfind("https://", 0) != 0)
            throw std::invalid_argument("Use an HTTPS public domain.");
        if (!domain.empty() && domain.back() == '/') domain.pop_back();
    }
    std::string create(const std::string& longUrl) {
        if (longUrl.rfind("http://", 0) != 0 && longUrl.rfind("https://", 0) != 0)
            throw std::invalid_argument("Long URL must be absolute HTTP(S).");
        auto existing = byUrl.find(longUrl);
        if (existing != byUrl.end()) return domain + "/" + existing->second;
        const std::string code = encodeBase62(nextId++);
        byCode[code] = longUrl;
        byUrl[longUrl] = code;
        return domain + "/" + code;
    }
    std::string redirectTarget(const std::string& code) const {
        auto it = byCode.find(code);
        if (it == byCode.end()) throw std::out_of_range("Short code does not exist.");
        return it->second;
    }
};

int main() {
    try {
        ShortUrlService service("https://s.example");
        const std::string longUrl = "https://example.com/articles/backend-design";
        const std::string shortUrl = service.create(longUrl);
        std::cout << "Created: " << shortUrl << '\n';
        std::cout << "Idempotent repeat: " << service.create(longUrl) << '\n';
        std::cout << "Redirect target: " << service.redirectTarget(shortUrl.substr(shortUrl.rfind('/') + 1)) << '\n';
        std::cout << "\nCapacity estimate:\n";
        CapacityPlan{5000, 100, 500, 365}.print();
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
