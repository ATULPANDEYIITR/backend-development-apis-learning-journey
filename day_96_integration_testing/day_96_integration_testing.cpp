#include <algorithm>
#include <cassert>
#include <cmath>
#include <exception>
#include <functional>
#include <iostream>
#include <map>
#include <optional>
#include <queue>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace std;

// Integration Testing: Repository Governance for Distributed Services.
// This program implements a merge-independent service integration
// test engine with database transactions and queue delivery semantics.

class IntegrationException : public runtime_error {
public:
    using runtime_error::runtime_error;
};

enum class OrderStatus {
    Pending,
    Confirmed,
    Failed
};

enum class EventStatus {
    Pending,
    Published,
    Processed,
    DeadLetter
};

struct Order {
    string id;
    string customer;
    double amount;
    OrderStatus status;
};

struct Event {
    string id;
    string type;
    string orderId;
    EventStatus status = EventStatus::Pending;
    int attempts = 0;
};

class Database {
private:
    map<string, Order> orders;
    map<string, Event> outbox;
    set<string> processed;
    bool available = true;

public:
    void setAvailable(bool value) {
        available = value;
    }

    void ensureAvailable() const {
        if (!available) {
            throw IntegrationException("Database unavailable");
        }
    }

    // Transaction simulation: state is restored on failure.
    template<typename Function>
    void transaction(Function operation) {
        ensureAvailable();

        auto oldOrders = orders;
        auto oldOutbox = outbox;
        auto oldProcessed = processed;

        try {
            operation();
        } catch (...) {
            orders = move(oldOrders);
            outbox = move(oldOutbox);
            processed = move(oldProcessed);
            throw;
        }
    }

    void createOrder(const Order& order, const Event& event) {
        transaction([&]() {
            if (orders.count(order.id)) {
                throw IntegrationException("Duplicate order ID");
            }

            if (outbox.count(event.id)) {
                throw IntegrationException("Duplicate event ID");
            }

            orders.emplace(order.id, order);
            outbox.emplace(event.id, event);
        });
    }

    optional<Order> findOrder(const string& id) const {
        ensureAvailable();

        auto it = orders.find(id);

        if (it == orders.end()) {
            return nullopt;
        }

        return it->second;
    }

    vector<Event> pendingEvents() const {
        ensureAvailable();

        vector<Event> result;

        for (const auto& [id, event] : outbox) {
            if (event.status == EventStatus::Pending) {
                result.push_back(event);
            }
        }

        return result;
    }

    void markPublished(const string& id) {
        ensureAvailable();

        auto it = outbox.find(id);

        if (it == outbox.end()) {
            throw IntegrationException("Outbox event not found");
        }

        it->second.status = EventStatus::Published;
    }

    bool confirmOrder(const Event& event) {
        bool changed = false;

        transaction([&]() {
            if (processed.count(event.id)) {
                return;
            }

            auto it = orders.find(event.orderId);

            if (it == orders.end()) {
                throw IntegrationException("Order does not exist");
            }

            it->second.status = OrderStatus::Confirmed;
            processed.insert(event.id);

            auto outboxIt = outbox.find(event.id);

            if (outboxIt != outbox.end()) {
                outboxIt->second.status = EventStatus::Processed;
            }

            changed = true;
        });

        return changed;
    }

    size_t orderCount() const {
        return orders.size();
    }

    size_t processedCount() const {
        return processed.size();
    }
};

class MessageQueue {
private:
    queue<Event> messages;
    vector<Event> deadLetters;
    bool available = true;

public:
    void setAvailable(bool value) {
        available = value;
    }

    void publish(const Event& event) {
        if (!available) {
            throw IntegrationException("Message queue unavailable");
        }

        messages.push(event);
    }

    optional<Event> consume() {
        if (!available) {
            throw IntegrationException("Message queue unavailable");
        }

        if (messages.empty()) {
            return nullopt;
        }

        Event event = messages.front();
        messages.pop();

        return event;
    }

    void retry(Event event) {
        if (!available) {
            throw IntegrationException("Message queue unavailable");
        }

        messages.push(move(event));
    }

    void deadLetter(Event event) {
        event.status = EventStatus::DeadLetter;
        deadLetters.push_back(move(event));
    }

    size_t size() const {
        return messages.size();
    }

    size_t deadLetterCount() const {
        return deadLetters.size();
    }
};

class OrderService {
private:
    Database& database;
    int sequence = 1;

public:
    explicit OrderService(Database& db) : database(db) {}

    Order createOrder(const string& customer, double amount) {
        if (customer.empty()) {
            throw invalid_argument("Customer is required");
        }

        if (!isfinite(amount) || amount <= 0 || amount > 1000000) {
            throw invalid_argument("Invalid order amount");
        }

        string id = "ORD-" + to_string(sequence++);
        string eventId = "EVT-" + id;

        Order order{
            id,
            customer,
            amount,
            OrderStatus::Pending
        };

        Event event{
            eventId,
            "ORDER_CREATED",
            id,
            EventStatus::Pending,
            0
        };

        database.createOrder(order, event);

        return order;
    }
};

class OutboxPublisher {
private:
    Database& database;
    MessageQueue& queue;

public:
    OutboxPublisher(Database& db, MessageQueue& q)
        : database(db), queue(q) {}

    size_t dispatch() {
        size_t count = 0;

        for (const Event& event : database.pendingEvents()) {
            queue.publish(event);
            database.markPublished(event.id);
            ++count;
        }

        return count;
    }
};

class OrderWorker {
private:
    Database& database;
    MessageQueue& queue;
    int maximumAttempts;

public:
    OrderWorker(
        Database& db,
        MessageQueue& q,
        int maxAttempts = 3
    ) : database(db), queue(q), maximumAttempts(maxAttempts) {
        if (maximumAttempts < 1) {
            throw invalid_argument("Maximum attempts must be positive");
        }
    }

    bool processNext() {
        auto optionalEvent = queue.consume();

        if (!optionalEvent.has_value()) {
            return false;
        }

        Event event = optionalEvent.value();

        if (event.type != "ORDER_CREATED") {
            queue.deadLetter(event);
            return false;
        }

        try {
            database.confirmOrder(event);
            return true;
        } catch (const exception&) {
            ++event.attempts;

            if (event.attempts >= maximumAttempts) {
                queue.deadLetter(event);
            } else {
                queue.retry(event);
            }

            throw;
        }
    }
};

void testCompleteWorkflow() {
    Database database;
    MessageQueue queue;

    OrderService service(database);
    OutboxPublisher publisher(database, queue);
    OrderWorker worker(database, queue);

    Order order = service.createOrder("Customer A", 2500);

    assert(order.status == OrderStatus::Pending);
    assert(publisher.dispatch() == 1);
    assert(queue.size() == 1);

    assert(worker.processNext());

    auto updated = database.findOrder(order.id);

    assert(updated.has_value());
    assert(updated->status == OrderStatus::Confirmed);
}

void testDatabaseRollback() {
    Database database;

    Order order{
        "ORD-1",
        "Customer B",
        1000,
        OrderStatus::Pending
    };

    Event event{
        "EVT-1",
        "ORDER_CREATED",
        "ORD-1"
    };

    database.createOrder(order, event);

    try {
        database.createOrder(order, Event{
            "EVT-2",
            "ORDER_CREATED",
            "ORD-1"
        });

        assert(false);
    } catch (const IntegrationException&) {
        assert(database.orderCount() == 1);
    }
}

void testQueueOutage() {
    Database database;
    MessageQueue queue;

    OrderService service(database);
    OutboxPublisher publisher(database, queue);

    service.createOrder("Customer C", 750);

    queue.setAvailable(false);

    try {
        publisher.dispatch();
        assert(false);
    } catch (const IntegrationException&) {
        assert(database.pendingEvents().size() == 1);
    }

    queue.setAvailable(true);

    assert(publisher.dispatch() == 1);
}

void testIdempotency() {
    Database database;

    Order order{
        "ORD-10",
        "Customer D",
        500,
        OrderStatus::Pending
    };

    Event event{
        "EVT-10",
        "ORDER_CREATED",
        "ORD-10"
    };

    database.createOrder(order, event);

    assert(database.confirmOrder(event));
    assert(!database.confirmOrder(event));

    assert(database.processedCount() == 1);
}

void testValidation() {
    Database database;
    OrderService service(database);

    bool emptyRejected = false;
    bool invalidAmountRejected = false;

    try {
        service.createOrder("", 100);
    } catch (const invalid_argument&) {
        emptyRejected = true;
    }

    try {
        service.createOrder("Customer E", -10);
    } catch (const invalid_argument&) {
        invalidAmountRejected = true;
    }

    assert(emptyRejected);
    assert(invalidAmountRejected);
}

void testDatabaseUnavailable() {
    Database database;
    database.setAvailable(false);

    bool rejected = false;

    try {
        database.findOrder("ORD-1");
    } catch (const IntegrationException&) {
        rejected = true;
    }

    assert(rejected);
}

void testEmptyQueue() {
    Database database;
    MessageQueue queue;
    OrderWorker worker(database, queue);

    assert(!worker.processNext());
}

int main() {
    try {
        testCompleteWorkflow();
        testDatabaseRollback();
        testQueueOutage();
        testIdempotency();
        testValidation();
        testDatabaseUnavailable();
        testEmptyQueue();

        cout << "All C++17 integration tests passed.\n";
        cout << "Validated components:\n";
        cout << "- Service and database integration\n";
        cout << "- Database transaction rollback\n";
        cout << "- Transactional outbox publishing\n";
        cout << "- Queue availability and delivery\n";
        cout << "- Idempotent message processing\n";
        cout << "- Input validation and failure handling\n";

        return 0;
    } catch (const exception& error) {
        cerr << "Integration test failure: "
             << error.what() << '\n';

        return 1;
    }
}
