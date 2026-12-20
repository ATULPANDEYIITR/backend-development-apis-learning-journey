/*
 * Day 112 - Observability
 * Java 17 structured logging, correlation IDs, redaction, and request metrics.
 * Compile: javac day_112_observability.java
 * Run: java Day112Observability
 */
import java.time.Instant;
import java.util.*;

class Day112Observability {
    private static final Set<String> SENSITIVE = Set.of(
        "password", "authorization", "access_token", "refresh_token", "api_key"
    );

    static Object redact(Object value) {
        if (value instanceof Map<?, ?> map) {
            Map<String, Object> safe = new LinkedHashMap<>();
            map.forEach((key, item) -> {
                String name = String.valueOf(key);
                safe.put(name, SENSITIVE.contains(name.toLowerCase()) ? "[REDACTED]" : redact(item));
            });
            return safe;
        }
        if (value instanceof List<?> list) return list.stream().map(Day112Observability::redact).toList();
        return value;
    }

    static void emitLog(String level, String event, String correlationId, Map<String, Object> fields) {
        Map<String, Object> record = new LinkedHashMap<>();
        record.put("timestamp", Instant.now().toString());
        record.put("level", level.toUpperCase());
        record.put("event", event);
        record.put("correlation_id", correlationId);
        record.put("service", "orders-api");
        record.put("fields", redact(fields));
        System.out.println(record);
    }

    static class RequestMetrics {
        private final Map<String, Integer> requests = new TreeMap<>();
        private final Map<String, Integer> errors = new TreeMap<>();
        void observe(String route, int statusCode) {
            requests.merge(route, 1, Integer::sum);
            if (statusCode >= 500) errors.merge(route, 1, Integer::sum);
        }
        void print() {
            requests.forEach((route, count) -> {
                int failures = errors.getOrDefault(route, 0);
                System.out.printf("%s requests=%d server_errors=%d error_rate=%.3f%n",
                        route, count, failures, (double) failures / count);
            });
        }
    }

    public static void main(String[] args) {
        String correlationId = UUID.randomUUID().toString();
        RequestMetrics metrics = new RequestMetrics();
        emitLog("INFO", "order.accepted", correlationId, Map.of("order_id", "ORD-1001"));
        emitLog("INFO", "inventory.requested", correlationId, Map.of("dependency", "inventory"));
        metrics.observe("/orders", 201);
        emitLog("WARN", "authentication.rejected", correlationId,
                Map.of("authorization", "Bearer example-secret", "reason", "expired token"));
        metrics.observe("/orders", 503);
        System.out.println("\nMetrics snapshot:");
        metrics.print();
        System.out.println("Use a JSON logger and a metrics backend in a production service.");
    }
}
