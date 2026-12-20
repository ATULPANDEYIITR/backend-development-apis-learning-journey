/*
 * Day 114 - Distributed Tracing
 * C++17 trace IDs, parent-child spans, and trace context propagation.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_114_distributed_tracing.cpp -o day114
 */
#include <iomanip>
#include <iostream>
#include <optional>
#include <random>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

std::string makeId(std::size_t length) {
    static std::mt19937_64 generator(42);
    static const char digits[] = "0123456789abcdef";
    std::string value;
    for (std::size_t i = 0; i < length; ++i) value += digits[generator() % 16];
    return value;
}

struct Span {
    std::string traceId, spanId, name, service;
    std::optional<std::string> parentSpanId;
    double startMs;
    std::optional<double> endMs;
};

class Tracer {
    std::string traceId = makeId(32);
    std::vector<Span> spans;
public:
    Span& start(const std::string& name, const std::string& service,
                const Span* parent, double startMs) {
        spans.push_back({traceId, makeId(16), name, service,
                         parent ? std::optional<std::string>(parent->spanId) : std::nullopt,
                         startMs, std::nullopt});
        return spans.back();
    }
    void finish(Span& span, double endMs) {
        if (endMs < span.startMs || span.endMs.has_value())
            throw std::invalid_argument("Invalid or repeated span completion.");
        span.endMs = endMs;
    }
    std::string traceIdValue() const { return traceId; }
    std::string headers(const Span& span) const {
        return "00-" + span.traceId + "-" + span.spanId + "-01";
    }
    void print() const {
        for (const auto& span : spans) {
            if (!span.endMs) throw std::logic_error("Unfinished span: " + span.name);
            std::cout << span.service << " " << span.name << " parent="
                      << (span.parentSpanId ? *span.parentSpanId : "ROOT")
                      << " duration_ms=" << (*span.endMs - span.startMs) << '\n';
        }
    }
};

int main() {
    try {
        Tracer tracer;
        Span& root = tracer.start("POST /orders", "api-gateway", nullptr, 0);
        const Span* rootPtr = &root;
        Span& auth = tracer.start("validate-token", "identity", rootPtr, 2);
        tracer.finish(auth, 8);
        Span& inventory = tracer.start("reserve-stock", "inventory", rootPtr, 10);
        tracer.finish(inventory, 38);
        Span& insert = tracer.start("insert-order", "orders", rootPtr, 40);
        tracer.finish(insert, 55);
        tracer.finish(root, 60);
        std::cout << "Trace ID: " << tracer.traceIdValue() << '\n';
        std::cout << "traceparent: " << tracer.headers(root) << '\n';
        std::cout << "Spans:\n";
        tracer.print();
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
