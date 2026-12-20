/*
 * Day 119 - Capstone: Production Backend Platform
 * Java 17 integrated order platform domain simulation.
 * Compile: javac day_119_capstone_production_backend_platform.java
 * Run: java Day119CapstoneProductionBackendPlatform
 */
import java.util.*;

class Day119CapstoneProductionBackendPlatform {
    record Product(String sku, String name, int priceCents, int available) {}
    record Order(int orderId, String customerId, String sku, int quantity,
                 int totalCents, String status) {}
    static class MutableProduct {
        final String sku, name;
        final int priceCents;
        int available;
        MutableProduct(String sku, String name, int priceCents, int available) {
            this.sku = sku; this.name = name; this.priceCents = priceCents; this.available = available;
        }
    }
    static class Event {
        final String eventId, eventType;
        final int aggregateId;
        boolean published = false;
        Event(int id) {
            eventId = "order-created-" + id; eventType = "order.created"; aggregateId = id;
        }
    }

    static class OrderPlatform {
        final Map<String, MutableProduct> products = new HashMap<>();
        final Map<Integer, Order> orders = new HashMap<>();
        final Map<String, Integer> idempotency = new HashMap<>();
        final List<Event> outbox = new ArrayList<>();
        int nextOrderId = 1;
        boolean databaseHealthy = true, cacheHealthy = true, brokerHealthy = true;

        OrderPlatform() {
            products.put("SKU-1001", new MutableProduct(
                    "SKU-1001", "Mechanical Keyboard", 7500, 10));
        }

        Order createOrder(String role, String customer, String sku, int quantity, String key) {
            if (!Set.of("customer", "admin").contains(role))
                throw new SecurityException("Role cannot create orders.");
            if (customer == null || customer.isBlank() || key == null || key.isBlank())
                throw new IllegalArgumentException("Customer and idempotency key required.");
            if (quantity < 1 || quantity > 20) throw new IllegalArgumentException("Invalid quantity.");
            if (idempotency.containsKey(key)) return orders.get(idempotency.get(key));
            MutableProduct product = products.get(sku);
            if (product == null) throw new NoSuchElementException("Product does not exist.");
            if (product.available < quantity) throw new IllegalStateException("Insufficient stock.");

            // Persist order, stock movement, idempotency result, and outbox row atomically in production.
            product.available -= quantity;
            int id = nextOrderId++;
            Order order = new Order(id, customer, sku, quantity,
                    product.priceCents * quantity, "PENDING_PAYMENT");
            orders.put(id, order);
            idempotency.put(key, id);
            outbox.add(new Event(id));
            return order;
        }

        int publishOutbox() {
            if (!brokerHealthy) throw new IllegalStateException("Broker unavailable; events remain pending.");
            int count = 0;
            for (Event event : outbox) {
                if (!event.published) { event.published = true; count++; }
            }
            return count;
        }

        void health() {
            boolean healthy = databaseHealthy && cacheHealthy && brokerHealthy;
            System.out.println("status=" + (healthy ? "healthy" : "degraded")
                    + " database=" + databaseHealthy + " cache=" + cacheHealthy
                    + " event_broker=" + brokerHealthy);
        }
    }

    public static void main(String[] args) {
        OrderPlatform platform = new OrderPlatform();
        System.out.println("Product view: " + platform.products.get("SKU-1001").name);
        Order order = platform.createOrder("customer", "customer-42", "SKU-1001", 2, "checkout-abc");
        Order replay = platform.createOrder("customer", "customer-42", "SKU-1001", 2, "checkout-abc");
        System.out.println("Created order: " + order);
        System.out.println("Idempotent replay: " + (order.orderId() == replay.orderId()));
        System.out.println("Remaining inventory: " + platform.products.get("SKU-1001").available);
        System.out.println("Outbox events published: " + platform.publishOutbox());
        platform.health();
        try {
            platform.createOrder("guest", "guest-1", "SKU-1001", 1, "guest-key");
        } catch (SecurityException error) {
            System.out.println("Expected authorization rejection: " + error.getMessage());
        }
    }
}
