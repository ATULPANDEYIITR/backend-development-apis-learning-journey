/*
 * Day 109 - Distributed Systems
 * Java 17 replication, quorum, and partition simulation.
 * Compile: javac day_109_distributed_systems.java
 * Run: java Day109DistributedSystems
 */
import java.util.*;

class Day109DistributedSystems {
    record ReadResult(String value, int version) {}
    static class Replica {
        final String name;
        boolean available = true;
        String value = "initial";
        int version = 0;
        Replica(String name) { this.name = name; }
    }

    static class ReplicatedStore {
        private final List<Replica> replicas = new ArrayList<>();
        ReplicatedStore(List<String> names) {
            if (names.size() < 3 || new HashSet<>(names).size() != names.size())
                throw new IllegalArgumentException("At least three unique replicas are required.");
            names.forEach(name -> replicas.add(new Replica(name)));
        }
        void setAvailable(String name, boolean available) {
            Replica replica = replicas.stream().filter(r -> r.name.equals(name))
                    .findFirst().orElseThrow(() -> new NoSuchElementException(name));
            replica.available = available;
        }
        int write(String value, int quorum) {
            if (quorum < 1 || quorum > replicas.size()) throw new IllegalArgumentException("Invalid quorum.");
            List<Replica> reachable = replicas.stream().filter(r -> r.available).toList();
            if (reachable.size() < quorum) throw new IllegalStateException("Write quorum unavailable.");
            int version = replicas.stream().mapToInt(r -> r.version).max().orElse(0) + 1;
            for (Replica replica : reachable) {
                replica.value = value;
                replica.version = version;
            }
            return version;
        }
        ReadResult read(boolean quorumMode, int quorum) {
            List<Replica> reachable = replicas.stream().filter(r -> r.available).toList();
            if (reachable.isEmpty()) throw new IllegalStateException("No replica is reachable.");
            if (quorumMode && reachable.size() < quorum)
                throw new IllegalStateException("Read quorum unavailable.");
            Replica selected = quorumMode
                    ? reachable.stream().max(Comparator.comparingInt(r -> r.version)).orElseThrow()
                    : reachable.get(0);
            return new ReadResult(selected.value, selected.version);
        }
        void show() {
            replicas.forEach(r -> System.out.printf("%s %s value=%s version=%d%n",
                    r.name, r.available ? "UP" : "PARTITIONED", r.value, r.version));
        }
    }

    public static void main(String[] args) {
        ReplicatedStore store = new ReplicatedStore(List.of("replica-a", "replica-b", "replica-c"));
        store.write("profile-v1", 2);
        store.setAvailable("replica-c", false);
        store.write("profile-v2", 2);
        System.out.println("Quorum read: " + store.read(true, 2));
        System.out.println("Local read: " + store.read(false, 1));
        store.show();
        store.setAvailable("replica-a", false);
        try {
            store.write("profile-v3", 2);
        } catch (IllegalStateException error) {
            System.out.println("Consistency-oriented write rejected: " + error.getMessage());
        }
        System.out.println("Local read: " + store.read(false, 1));
        System.out.println("A production system needs consensus, durable logs, and");
        System.out.println("well-defined quorum intersection and failure assumptions.");
    }
}
