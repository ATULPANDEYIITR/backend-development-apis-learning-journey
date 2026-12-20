/*
 * Day 120 - Extreme Backend Engineering
 * Java 17 production-readiness gates, weighted score, and failure drills.
 * Compile: javac day_120_extreme_backend_engineering.java
 * Run: java Day120ExtremeBackendEngineering
 */
import java.util.*;

class Day120ExtremeBackendEngineering {
    record Control(String name, String category, int weight, boolean passed, boolean critical) {}
    record FailureDrill(String scenario, String expected, String observed) {
        boolean passed() { return expected.equals(observed); }
    }

    static class Assessment {
        final List<Control> controls;
        final List<FailureDrill> drills;
        Assessment(List<Control> controls, List<FailureDrill> drills) {
            if (controls.stream().anyMatch(control -> control.weight() <= 0))
                throw new IllegalArgumentException("Control weights must be positive.");
            this.controls = controls;
            this.drills = drills;
        }
        void report() {
            int totalWeight = 0, earned = 0, passedControls = 0, passedDrills = 0;
            boolean blocker = false;
            for (Control control : controls) {
                totalWeight += control.weight();
                if (control.passed()) { earned += control.weight(); passedControls++; }
                if (control.critical() && !control.passed()) blocker = true;
                System.out.printf("[%s] %-16s %s%n",
                        control.passed() ? "PASS" : "FAIL", control.category(), control.name());
            }
            for (FailureDrill drill : drills) {
                if (drill.passed()) passedDrills++; else blocker = true;
                System.out.printf("[%s] DRILL %s%n", drill.passed() ? "PASS" : "FAIL", drill.scenario());
            }
            double score = totalWeight == 0 ? 0 : 100.0 * earned / totalWeight;
            String decision = blocker ? "NO-GO" :
                    score >= 90 ? "GO - subject to owner approval" : "CONDITIONAL - remediation required";
            System.out.println("\nREADINESS SUMMARY");
            System.out.printf("score_percent: %.1f%n", score);
            System.out.println("passed_controls: " + passedControls + "/" + controls.size());
            System.out.println("passed_drills: " + passedDrills + "/" + drills.size());
            System.out.println("decision: " + decision);
        }
    }

    public static void main(String[] args) {
        List<Control> controls = new ArrayList<>(List.of(
            new Control("Token validation and resource authorization", "security", 10, true, true),
            new Control("TLS and managed secret rotation", "security", 10, true, true),
            new Control("Input validation and rate limits", "security", 8, true, false),
            new Control("Capacity test at 3x expected peak", "scalability", 8, true, false),
            new Control("Database query and connection-pool limits", "performance", 7, true, false),
            new Control("Timeouts, retries, breaker, and bulkheads", "resilience", 8, true, true),
            new Control("Logs, metrics, and distributed traces", "observability", 7, true, true),
            new Control("Backup restore test and measured recovery objective", "recovery", 10, false, true),
            new Control("Dependency and container vulnerability review", "security", 7, true, false),
            new Control("Rollback and deployment rehearsal", "operations", 7, true, false)
        ));
        List<FailureDrill> drills = new ArrayList<>(List.of(
            new FailureDrill("API instance termination", "traffic moved to healthy replica", "traffic moved to healthy replica"),
            new FailureDrill("Database primary loss", "fenced standby promoted", "standby promoted without fencing"),
            new FailureDrill("Message broker outage", "outbox retained and replayed", "outbox retained and replayed")
        ));

        System.out.println("INITIAL PRODUCTION READINESS REVIEW");
        new Assessment(controls, drills).report();

        System.out.println("\nREMEDIATION: restore test completed and fencing drill repeated.");
        Control previous = controls.get(7);
        controls.set(7, new Control(previous.name(), previous.category(), previous.weight(), true, true));
        FailureDrill oldDrill = drills.get(1);
        drills.set(1, new FailureDrill(oldDrill.scenario(), oldDrill.expected(), "fenced standby promoted"));
        System.out.println("\nUPDATED ASSESSMENT");
        new Assessment(controls, drills).report();
    }
}
