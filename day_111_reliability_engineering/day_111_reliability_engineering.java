/*
 * Day 111 - Reliability Engineering
 * Java 17 retry, circuit breaker, bulkhead, and fallback simulation.
 * Compile: javac day_111_reliability_engineering.java
 * Run: java Day111ReliabilityEngineering
 */
import java.util.*;

class Day111ReliabilityEngineering {
    record RetryPolicy(int maxAttempts, double baseDelay, double maxDelay) {
        RetryPolicy {
            if (maxAttempts < 1 || baseDelay < 0 || maxDelay < 0)
                throw new IllegalArgumentException("Invalid retry policy.");
        }
        List<Double> delays(long seed) {
            Random random = new Random(seed);
            List<Double> result = new ArrayList<>();
            for (int i = 0; i < maxAttempts - 1; i++) {
                double cap = Math.min(maxDelay, baseDelay * Math.pow(2, i));
                result.add(Math.round(random.nextDouble() * cap * 1000.0) / 1000.0);
            }
            return result;
        }
    }

    static class CircuitBreaker {
        private final int threshold;
        private final double resetTimeout;
        private int failures = 0;
        private double openedAt = 0;
        private String state = "CLOSED";
        CircuitBreaker(int threshold, double resetTimeout) {
            if (threshold < 1 || resetTimeout <= 0) throw new IllegalArgumentException("Invalid settings.");
            this.threshold = threshold;
            this.resetTimeout = resetTimeout;
        }
        boolean allow(double now) {
            if (state.equals("OPEN")) {
                if (now - openedAt >= resetTimeout) { state = "HALF_OPEN"; return true; }
                return false;
            }
            return !state.equals("HALF_OPEN");
        }
        void success() { failures = 0; state = "CLOSED"; openedAt = 0; }
        void failure(double now) {
            failures++;
            if (state.equals("HALF_OPEN") || failures >= threshold) {
                state = "OPEN";
                openedAt = now;
            }
        }
        String state() { return state; }
    }

    static class Bulkhead {
        private final int capacity;
        private int inFlight = 0;
        Bulkhead(int capacity) {
            if (capacity < 1) throw new IllegalArgumentException("Capacity must be positive.");
            this.capacity = capacity;
        }
        boolean acquire() {
            if (inFlight >= capacity) return false;
            inFlight++;
            return true;
        }
        void release() {
            if (inFlight == 0) throw new IllegalStateException("No slot is held.");
            inFlight--;
        }
    }

    public static void main(String[] args) {
        System.out.println("Retry delays: " + new RetryPolicy(4, 0.5, 4.0).delays(7));
        CircuitBreaker breaker = new CircuitBreaker(2, 5);
        for (double now : List.of(1.0, 2.0)) {
            if (breaker.allow(now)) breaker.failure(now);
            System.out.println("time " + now + " state " + breaker.state());
        }
        System.out.println("time 3 allowed: " + breaker.allow(3));
        System.out.println("time 7.1 allowed: " + breaker.allow(7.1) + " state " + breaker.state());
        breaker.success();
        System.out.println("after successful trial: " + breaker.state());

        Bulkhead bulkhead = new Bulkhead(2);
        System.out.println("Bulkhead slots: " + bulkhead.acquire() + " "
                + bulkhead.acquire() + " " + bulkhead.acquire());
        bulkhead.release();
        System.out.println("After release: " + bulkhead.acquire());
        System.out.println("Graceful fallback response: cached response");
    }
}
