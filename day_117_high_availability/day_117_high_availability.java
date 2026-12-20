/*
 * Day 117 - High Availability
 * Java 17 primary/standby selection and failover simulation.
 * Compile: javac day_117_high_availability.java
 * Run: java Day117HighAvailability
 */
import java.util.*;

class Day117HighAvailability {
    static class Node {
        final String name;
        String role;
        final boolean available;
        final double replicationLagSeconds;
        Node(String name, String role, boolean available, double lag) {
            this.name = name; this.role = role; this.available = available;
            this.replicationLagSeconds = lag;
        }
    }
    record FailoverResult(String promotedNode, double rpoSeconds, double rtoSeconds) {}

    static class Cluster {
        final List<Node> nodes;
        Node primary;
        Cluster(List<Node> nodes) {
            if (nodes.stream().filter(n -> n.role.equals("PRIMARY")).count() != 1)
                throw new IllegalArgumentException("Exactly one primary is required.");
            this.nodes = new ArrayList<>(nodes);
            this.primary = nodes.stream().filter(n -> n.role.equals("PRIMARY")).findFirst().orElseThrow();
        }
        FailoverResult failover(double maxLag, double detectionSeconds) {
            if (primary.available) throw new IllegalStateException("Primary is healthy.");
            Node candidate = nodes.stream()
                    .filter(n -> n.available && n.role.equals("STANDBY")
                            && n.replicationLagSeconds <= maxLag)
                    .min(Comparator.comparingDouble(n -> n.replicationLagSeconds))
                    .orElseThrow(() -> new IllegalStateException("No eligible standby."));
            candidate.role = "PRIMARY";
            primary = candidate;
            return new FailoverResult(candidate.name, candidate.replicationLagSeconds, detectionSeconds);
        }
        void show() {
            nodes.forEach(n -> System.out.printf("%s %s available=%s lag=%.1fs%n",
                    n.name, n.role, n.available, n.replicationLagSeconds));
        }
    }

    public static void main(String[] args) {
        Cluster cluster = new Cluster(List.of(
            new Node("db-primary", "PRIMARY", false, 0),
            new Node("db-standby-a", "STANDBY", true, 2.0),
            new Node("db-standby-b", "STANDBY", true, 0.5)
        ));
        System.out.println("Before failover:");
        cluster.show();
        FailoverResult result = cluster.failover(5, 12);
        System.out.println("\nFailover result: " + result);
        System.out.println("After failover:");
        cluster.show();
        System.out.println("Production failover requires fencing and a tested recovery plan.");
    }
}
