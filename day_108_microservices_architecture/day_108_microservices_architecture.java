/*
 * Day 108 - Microservices Architecture
 * Java 17 service registry and dependency graph simulator.
 * Compile: javac day_108_microservices_architecture.java
 * Run:     java Day108MicroservicesArchitecture
 */
import java.util.*;

class Day108MicroservicesArchitecture {
    record Service(String name, String baseUrl, String owner, List<String> dependencies) {
        Service {
            dependencies = List.copyOf(dependencies);
            if (name == null || !name.matches("[A-Za-z0-9-]+")) {
                throw new IllegalArgumentException("Invalid service name.");
            }
            if (baseUrl == null || !(baseUrl.startsWith("http://") || baseUrl.startsWith("https://"))) {
                throw new IllegalArgumentException("Service URL must use HTTP or HTTPS.");
            }
            if (owner == null || owner.isBlank()) {
                throw new IllegalArgumentException("Owning team is required.");
            }
        }
    }

    static class ServiceRegistry {
        private final Map<String, Service> services = new LinkedHashMap<>();

        void register(Service service) {
            if (services.putIfAbsent(service.name(), service) != null) {
                throw new IllegalArgumentException("Duplicate service: " + service.name());
            }
        }

        String resolve(String name) {
            Service service = services.get(name);
            if (service == null) throw new NoSuchElementException("Service not registered: " + name);
            return service.baseUrl();
        }

        List<String> validateDependencies() {
            List<String> errors = new ArrayList<>();
            for (Service service : services.values()) {
                for (String dependency : service.dependencies()) {
                    if (!services.containsKey(dependency)) {
                        errors.add(service.name() + " depends on unknown service " + dependency);
                    }
                }
            }
            return errors;
        }

        List<String> callPlan(String start) {
            List<String> order = new ArrayList<>();
            visit(start, new HashSet<>(), new HashSet<>(), order);
            return order;
        }

        private void visit(String name, Set<String> visiting, Set<String> visited,
                           List<String> order) {
            if (visiting.contains(name)) throw new IllegalStateException("Dependency cycle at " + name);
            if (visited.contains(name)) return;
            Service service = services.get(name);
            if (service == null) throw new NoSuchElementException("Unknown dependency: " + name);
            visiting.add(name);
            for (String dependency : service.dependencies()) visit(dependency, visiting, visited, order);
            visiting.remove(name);
            visited.add(name);
            order.add(name);
        }
    }

    public static void main(String[] args) {
        ServiceRegistry registry = new ServiceRegistry();
        registry.register(new Service("identity", "http://identity:8000", "Platform", List.of()));
        registry.register(new Service("catalog", "http://catalog:8000", "Commerce", List.of("identity")));
        registry.register(new Service("inventory", "http://inventory:8000", "Operations", List.of()));
        registry.register(new Service("orders", "http://orders:8000", "Commerce",
                List.of("identity", "catalog", "inventory")));

        System.out.println("orders resolves to " + registry.resolve("orders"));
        System.out.println("Dependency errors: " + registry.validateDependencies());
        System.out.println("Dependency-first plan: " + String.join(" -> ", registry.callPlan("orders")));
        try {
            registry.resolve("payments");
        } catch (NoSuchElementException error) {
            System.out.println("Expected discovery failure: " + error.getMessage());
        }
        System.out.println("Production note: use platform discovery, TLS, bounded timeouts, and contracts.");
    }
}
