/*
 * Day 119 - Capstone: Production Backend Platform
 * C++17 order workflow with role checks, idempotency, stock, outbox, and health.
 * Build: g++ -std=c++17 -Wall -Wextra -pedantic day_119_capstone_production_backend_platform.cpp -o day119
 */
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

struct Product {
    std::string sku, name;
    int priceCents, available;
};
struct Order {
    int orderId;
    std::string customerId, sku, status;
    int quantity, totalCents;
};
struct OutboxEvent {
    std::string eventId, eventType;
    int aggregateId;
    bool published = false;
};

class OrderPlatform {
    std::map<std::string, Product> products;
    std::map<int, Order> orders;
    std::map<std::string, int> idempotency;
    std::vector<OutboxEvent> outbox;
    int nextOrderId = 1;
    bool databaseHealthy = true, cacheHealthy = true, brokerHealthy = true;
public:
    OrderPlatform() {
        products.emplace("SKU-1001", Product{"SKU-1001", "Mechanical Keyboard", 7500, 10});
    }

    const Product& productView(const std::string& sku) const {
        auto it = products.find(sku);
        if (it == products.end()) throw std::out_of_range("Product does not exist.");
        return it->second;
    }

    const Order& createOrder(const std::string& role, const std::string& customerId,
                             const std::string& sku, int quantity,
                             const std::string& idempotencyKey) {
        if (role != "customer" && role != "admin")
            throw std::runtime_error("Role cannot create orders.");
        if (customerId.empty() || idempotencyKey.empty())
            throw std::invalid_argument("Customer and idempotency key required.");
        if (quantity < 1 || quantity > 20)
            throw std::invalid_argument("Quantity must be between 1 and 20.");
        auto previous = idempotency.find(idempotencyKey);
        if (previous != idempotency.end()) return orders.at(previous->second);
        auto product = products.find(sku);
        if (product == products.end()) throw std::out_of_range("Product does not exist.");
        if (product->second.available < quantity) throw std::runtime_error("Insufficient stock.");

        // A production implementation uses a transaction and conditional stock update.
        product->second.available -= quantity;
        const int id = nextOrderId++;
        orders.emplace(id, Order{id, customerId, sku, "PENDING_PAYMENT",
                                 quantity, product->second.priceCents * quantity});
        idempotency.emplace(idempotencyKey, id);
        outbox.push_back({"order-created-" + std::to_string(id), "order.created", id, false});
        return orders.at(id);
    }

    int publishOutbox() {
        if (!brokerHealthy) throw std::runtime_error("Broker unavailable; events remain pending.");
        int count = 0;
        for (auto& event : outbox) {
            if (!event.published) { event.published = true; ++count; }
        }
        return count;
    }

    void health() const {
        const bool healthy = databaseHealthy && cacheHealthy && brokerHealthy;
        std::cout << "status=" << (healthy ? "healthy" : "degraded")
                  << " database=" << databaseHealthy << " cache=" << cacheHealthy
                  << " event_broker=" << brokerHealthy << '\n';
    }
};

int main() {
    try {
        OrderPlatform platform;
        std::cout << "Product view: " << platform.productView("SKU-1001").name << '\n';
        const Order& order = platform.createOrder("customer", "customer-42",
                                                  "SKU-1001", 2, "checkout-abc");
        const Order& replay = platform.createOrder("customer", "customer-42",
                                                   "SKU-1001", 2, "checkout-abc");
        std::cout << "Created order " << order.orderId << " total_cents=" << order.totalCents << '\n';
        std::cout << "Idempotent replay: " << (order.orderId == replay.orderId) << '\n';
        std::cout << "Remaining inventory: " << platform.productView("SKU-1001").available << '\n';
        std::cout << "Outbox events published: " << platform.publishOutbox() << '\n';
        platform.health();
        try {
            platform.createOrder("guest", "guest-1", "SKU-1001", 1, "guest-key");
        } catch (const std::exception& error) {
            std::cout << "Expected authorization rejection: " << error.what() << '\n';
        }
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
