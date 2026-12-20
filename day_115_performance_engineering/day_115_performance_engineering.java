/*
 * Day 115 - Performance Engineering
 * Java 17 linear versus indexed lookup benchmark.
 * Compile: javac day_115_performance_engineering.java
 * Run: java Day115PerformanceEngineering
 */
import java.util.*;

class Day115PerformanceEngineering {
    static String linearLookup(List<Map.Entry<Integer, String>> records, int target) {
        for (Map.Entry<Integer, String> item : records) {
            if (item.getKey() == target) return item.getValue();
        }
        return null;
    }

    static long benchmark(String label, Runnable operation, int iterations) {
        long start = System.nanoTime();
        for (int i = 0; i < iterations; i++) operation.run();
        long elapsed = System.nanoTime() - start;
        System.out.printf("%s: %.3f ms for %,d iterations%n",
                label, elapsed / 1_000_000.0, iterations);
        return elapsed;
    }

    public static void main(String[] args) {
        List<Map.Entry<Integer, String>> records = new ArrayList<>();
        Map<Integer, String> index = new HashMap<>();
        for (int i = 0; i < 20000; i++) {
            String value = "customer-" + i;
            records.add(Map.entry(i, value));
            index.put(i, value);
        }
        int target = 19999;
        if (!Objects.equals(linearLookup(records, target), index.get(target)))
            throw new IllegalStateException("Lookup implementations disagree.");

        benchmark("Linear scan", () -> linearLookup(records, target), 5000);
        benchmark("HashMap lookup", () -> index.get(target), 5000);
        Runtime runtime = Runtime.getRuntime();
        long usedMemory = runtime.totalMemory() - runtime.freeMemory();
        System.out.println("Approximate used heap: " + usedMemory + " bytes");
        System.out.println("Complexity: linear scan O(n); average HashMap lookup O(1).");
        System.out.println("Run multiple times and use a proper harness such as JMH for rigorous tests.");
    }
}
