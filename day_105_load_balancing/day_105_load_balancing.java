import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/*
 * Load Balancing Simulator
 * Java 17
 *
 * Features:
 * - Horizontal scaling
 * - Health checks
 * - Round-robin
 * - Least-connections
 * - Weighted round-robin
 * - Connection tracking
 * - Graceful draining
 * - Input validation
 */

public class LoadBalancer {

    enum Algorithm {
        ROUND_ROBIN,
        LEAST_CONNECTIONS,
        WEIGHTED_ROUND_ROBIN
    }

    static final class Server {
        private final String id;
        private final String address;
        private final int weight;

        private boolean healthy = true;
        private boolean draining = false;

        private long activeConnections = 0;
        private long totalRequests = 0;

        Server(String id, String address, int weight) {
            if (id == null || id.isBlank()) {
                throw new IllegalArgumentException(
                    "Server ID cannot be empty."
                );
            }

            if (address == null || address.isBlank()) {
                throw new IllegalArgumentException(
                    "Address cannot be empty."
                );
            }

            if (weight <= 0) {
                throw new IllegalArgumentException(
                    "Weight must be positive."
                );
            }

            this.id = id;
            this.address = address;
            this.weight = weight;
        }

        String getId() {
            return id;
        }

        int getWeight() {
            return weight;
        }

        long getActiveConnections() {
            return activeConnections;
        }

        long getTotalRequests() {
            return totalRequests;
        }
    }

    private final Map<String, Server> servers = new HashMap<>();

    private Algorithm algorithm;

    private long roundRobinIndex = 0;
    private long weightedIndex = 0;

    public LoadBalancer(Algorithm algorithm) {
        setAlgorithm(algorithm);
    }

    public synchronized void setAlgorithm(Algorithm algorithm) {
        if (algorithm == null) {
            throw new IllegalArgumentException(
                "Algorithm cannot be null."
            );
        }

        this.algorithm = algorithm;
    }

    public synchronized void addServer(Server server) {
        if (server == null) {
            throw new IllegalArgumentException(
                "Server cannot be null."
            );
        }

        if (servers.containsKey(server.id)) {
            throw new IllegalArgumentException(
                "Server already exists: " + server.id
            );
        }

        servers.put(server.id, server);

        System.out.println("Added server: " + server.id);
    }

    private Server getServer(String id) {
        Server server = servers.get(id);

        if (server == null) {
            throw new IllegalArgumentException(
                "Unknown server: " + id
            );
        }

        return server;
    }

    public synchronized void removeServer(String id) {
        Server server = getServer(id);

        if (server.activeConnections > 0) {
            server.draining = true;

            System.out.println(
                "Server marked for draining: " + id
            );

            return;
        }

        servers.remove(id);

        System.out.println("Removed server: " + id);
    }

    public synchronized void setHealth(
        String id,
        boolean healthy
    ) {
        Server server = getServer(id);

        server.healthy = healthy;

        System.out.println(
            id + ": " + (healthy ? "HEALTHY" : "UNHEALTHY")
        );
    }

    public synchronized void healthCheckAll() {
        for (Server server : servers.values()) {
            if (server.draining) {
                continue;
            }

            System.out.println(
                "Health check: " + server.id +
                " -> " + (server.healthy ? "PASS" : "FAIL")
            );
        }
    }

    private List<Server> getAvailableServers() {
        List<Server> available = new ArrayList<>();

        for (Server server : servers.values()) {
            if (server.healthy && !server.draining) {
                available.add(server);
            }
        }

        available.sort(Comparator.comparing(Server::getId));

        return available;
    }

    private Server selectRoundRobin(List<Server> available) {
        int index = (int) (
            roundRobinIndex % available.size()
        );

        roundRobinIndex++;

        return available.get(index);
    }

    private Server selectLeastConnections(
        List<Server> available
    ) {
        return available.stream()
            .min(
                Comparator
                    .comparingLong(Server::getActiveConnections)
                    .thenComparingLong(Server::getTotalRequests)
                    .thenComparing(Server::getId)
            )
            .orElseThrow();
    }

    private Server selectWeightedRoundRobin(
        List<Server> available
    ) {
        long totalWeight = 0;

        for (Server server : available) {
            totalWeight = Math.addExact(
                totalWeight,
                server.weight
            );
        }

        long position = weightedIndex % totalWeight;
        weightedIndex++;

        for (Server server : available) {
            if (position < server.weight) {
                return server;
            }

            position -= server.weight;
        }

        throw new IllegalStateException(
            "Weighted selection failed."
        );
    }

    private Server selectServer() {
        List<Server> available = getAvailableServers();

        if (available.isEmpty()) {
            throw new IllegalStateException(
                "No healthy servers available."
            );
        }

        return switch (algorithm) {
            case ROUND_ROBIN ->
                selectRoundRobin(available);

            case LEAST_CONNECTIONS ->
                selectLeastConnections(available);

            case WEIGHTED_ROUND_ROBIN ->
                selectWeightedRoundRobin(available);
        };
    }

    public synchronized String dispatchRequest() {
        Server server = selectServer();

        if (
            server.activeConnections == Long.MAX_VALUE ||
            server.totalRequests == Long.MAX_VALUE
        ) {
            throw new ArithmeticException(
                "Server counter overflow."
            );
        }

        server.activeConnections++;
        server.totalRequests++;

        System.out.println(
            "Request routed to: " + server.id
        );

        return server.id;
    }

    public synchronized void completeRequest(String id) {
        Server server = getServer(id);

        if (server.activeConnections <= 0) {
            throw new IllegalStateException(
                "No active connection on server: " + id
            );
        }

        server.activeConnections--;

        if (
            server.draining &&
            server.activeConnections == 0
        ) {
            servers.remove(id);

            System.out.println(
                "Drained server removed: " + id
            );
        }
    }

    public synchronized void scaleOut(Server server) {
        addServer(server);
    }

    public synchronized void scaleIn(String id) {
        removeServer(id);
    }

    public synchronized void displayStatus() {
        System.out.println("\nLOAD BALANCER STATUS");

        List<Server> sorted = new ArrayList<>(
            servers.values()
        );

        sorted.sort(Comparator.comparing(Server::getId));

        for (Server server : sorted) {
            System.out.printf(
                "ID=%s Address=%s Healthy=%s Connections=%d " +
                "Requests=%d Weight=%d Draining=%s%n",
                server.id,
                server.address,
                server.healthy,
                server.activeConnections,
                server.totalRequests,
                server.weight,
                server.draining
            );
        }
    }

    public static void main(String[] args) {
        try {
            LoadBalancer balancer = new LoadBalancer(
                Algorithm.ROUND_ROBIN
            );

            balancer.addServer(
                new Server("S1", "10.0.0.1:8080", 3)
            );

            balancer.addServer(
                new Server("S2", "10.0.0.2:8080", 2)
            );

            balancer.addServer(
                new Server("S3", "10.0.0.3:8080", 1)
            );

            System.out.println("\nROUND ROBIN");

            List<String> requests = new ArrayList<>();

            for (int i = 0; i < 6; i++) {
                requests.add(balancer.dispatchRequest());
            }

            balancer.displayStatus();

            for (String id : requests) {
                balancer.completeRequest(id);
            }

            System.out.println("\nHEALTH CHECK");

            balancer.setHealth("S2", false);

            System.out.println("\nLEAST CONNECTIONS");

            balancer.setAlgorithm(
                Algorithm.LEAST_CONNECTIONS
            );

            List<String> activeRequests = new ArrayList<>();

            for (int i = 0; i < 5; i++) {
                activeRequests.add(
                    balancer.dispatchRequest()
                );
            }

            balancer.displayStatus();

            System.out.println("\nHORIZONTAL SCALING OUT");

            balancer.scaleOut(
                new Server("S4", "10.0.0.4:8080", 2)
            );

            balancer.setHealth("S2", true);

            System.out.println("\nWEIGHTED ROUND ROBIN");

            balancer.setAlgorithm(
                Algorithm.WEIGHTED_ROUND_ROBIN
            );

            for (int i = 0; i < 6; i++) {
                String id = balancer.dispatchRequest();
                balancer.completeRequest(id);
            }

            System.out.println("\nHORIZONTAL SCALING IN");

            balancer.scaleIn("S4");

            for (String id : activeRequests) {
                balancer.completeRequest(id);
            }

            balancer.displayStatus();

        } catch (IllegalArgumentException |
                 IllegalStateException |
                 ArithmeticException exception) {

            System.err.println(
                "Load balancer error: " +
                exception.getMessage()
            );

            System.exit(1);
        }
    }
}
