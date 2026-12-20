/*
 * Day 112 - Observability
 * C++17 structured logging, correlation IDs, redaction, and request counters.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_112_observability.cpp -o day112
 */
#include <iostream>
#include <map>
#include <set>
#include <string>

std::string jsonEscape(const std::string& input) {
    std::string output;
    for (char c : input) {
        if (c == '"' || c == '\\') output += '\\';
        if (c == '\n') { output += "\\n"; continue; }
        output += c;
    }
    return output;
}

std::string redactField(const std::string& key, const std::string& value) {
    static const std::set<std::string> sensitive = {
        "password", "authorization", "access_token", "refresh_token", "api_key"
    };
    return sensitive.count(key) ? "[REDACTED]" : value;
}

void emitLog(const std::string& level, const std::string& event,
             const std::string& correlationId,
             const std::map<std::string, std::string>& fields) {
    std::cout << "{\"level\":\"" << jsonEscape(level)
              << "\",\"event\":\"" << jsonEscape(event)
              << "\",\"correlation_id\":\"" << jsonEscape(correlationId)
              << "\",\"service\":\"orders-api\",\"fields\":{";
    bool first = true;
    for (const auto& [key, value] : fields) {
        if (!first) std::cout << ',';
        first = false;
        std::cout << "\"" << jsonEscape(key) << "\":\""
                  << jsonEscape(redactField(key, value)) << "\"";
    }
    std::cout << "}}\n";
}

class RequestMetrics {
    std::map<std::string, int> requests;
    std::map<std::string, int> errors;
public:
    void observe(const std::string& route, int statusCode) {
        ++requests[route];
        if (statusCode >= 500) ++errors[route];
    }
    void print() const {
        for (const auto& [route, count] : requests) {
            const int failed = errors.count(route) ? errors.at(route) : 0;
            std::cout << route << " requests=" << count << " server_errors=" << failed
                      << " error_rate=" << static_cast<double>(failed) / count << '\n';
        }
    }
};

int main() {
    const std::string correlationId = "trace-7f2a-order-1001";
    RequestMetrics metrics;
    emitLog("INFO", "order.accepted", correlationId, {{"order_id", "ORD-1001"}});
    emitLog("INFO", "inventory.requested", correlationId, {{"dependency", "inventory"}});
    metrics.observe("/orders", 201);
    emitLog("WARN", "authentication.rejected", correlationId,
            {{"authorization", "Bearer example-secret"}, {"reason", "expired token"}});
    metrics.observe("/orders", 503);
    std::cout << "\nMetrics snapshot:\n";
    metrics.print();
    std::cout << "Use a structured logging library in production; do not hand-build JSON.\n";
}
