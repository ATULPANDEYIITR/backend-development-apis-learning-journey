/*
 * Day 110 - Distributed Transactions
 * Java 17 saga compensation and two-phase commit simulation.
 * Compile: javac day_110_distributed_transactions.java
 * Run: java Day110DistributedTransactions
 */
import java.util.*;

class Day110DistributedTransactions {
    record Step(String name, Runnable action, Runnable compensation) {}

    static class Saga {
        private final List<Step> steps;
        Saga(List<Step> steps) { this.steps = List.copyOf(steps); }

        boolean execute(String failAt) {
            List<Step> completed = new ArrayList<>();
            try {
                for (Step step : steps) {
                    System.out.println("EXECUTE " + step.name());
                    if (step.name().equals(failAt)) throw new IllegalStateException("Injected failure");
                    step.action().run();
                    completed.add(step);
                }
                System.out.println("SAGA COMPLETED");
                return true;
            } catch (RuntimeException error) {
                System.out.println("SAGA FAILED: " + error.getMessage());
                Collections.reverse(completed);
                for (Step step : completed) {
                    System.out.println("COMPENSATE " + step.name());
                    step.compensation().run();
                }
                return false;
            }
        }
    }

    static class Participant {
        final String name;
        final boolean canPrepare;
        String state = "NEW";
        Participant(String name, boolean canPrepare) {
            this.name = name;
            this.canPrepare = canPrepare;
        }
        boolean prepare() {
            state = canPrepare ? "PREPARED" : "VOTE_ABORT";
            return canPrepare;
        }
        void commit() {
            if (!state.equals("PREPARED")) throw new IllegalStateException("Not prepared");
            state = "COMMITTED";
        }
        void abort() {
            if (state.equals("PREPARED") || state.equals("VOTE_ABORT")) state = "ABORTED";
        }
    }

    static boolean twoPhaseCommit(List<Participant> participants) {
        // Phase 1: collect all prepare votes.
        boolean unanimous = true;
        for (Participant p : participants) unanimous = p.prepare() && unanimous;
        // Phase 2: publish one global decision.
        for (Participant p : participants) {
            if (unanimous) p.commit(); else p.abort();
        }
        System.out.println("2PC DECISION: " + (unanimous ? "COMMIT" : "ABORT"));
        participants.forEach(p -> System.out.println(p.name + " " + p.state));
        return unanimous;
    }

    public static void main(String[] args) {
        Saga saga = new Saga(List.of(
            new Step("reserve_inventory", () -> {}, () -> System.out.println("  release stock")),
            new Step("authorize_payment", () -> {}, () -> System.out.println("  void authorization")),
            new Step("create_shipment", () -> {}, () -> System.out.println("  cancel shipment"))
        ));
        System.out.println("SAGA FAILURE EXAMPLE");
        saga.execute("create_shipment");

        System.out.println("\n2PC: unanimous prepare");
        twoPhaseCommit(List.of(new Participant("orders-db", true),
                new Participant("inventory-db", true), new Participant("ledger-db", true)));

        System.out.println("\n2PC: negative vote");
        twoPhaseCommit(List.of(new Participant("orders-db", true),
                new Participant("inventory-db", false), new Participant("ledger-db", true)));
    }
}
