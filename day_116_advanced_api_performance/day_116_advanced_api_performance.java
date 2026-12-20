/*
 * Day 116 - Advanced API Performance
 * Java 17 TTL cache, connection pool, batching, and bounded parallel calls.
 * Compile: javac day_116_advanced_api_performance.java
 * Run: java Day116AdvancedApiPerformance
 */
import java.util.*;
import java.util.concurrent.*;

class Day116AdvancedApiPerformance {
    record CacheEntry(String value, long expiresAt) {}
    static class TtlLruCache {
        private final int capacity;
        private final long ttlMs;
        private final LinkedHashMap<String, CacheEntry> entries =
                new LinkedHashMap<>(16, 0.75f, true);
        TtlLruCache(int capacity, long ttlMs) {
            if (capacity < 1 || ttlMs <= 0) throw new IllegalArgumentException("Invalid cache settings.");
            this.capacity = capacity; this.ttlMs = ttlMs;
        }
        String get(String key, long now) {
            CacheEntry entry = entries.get(key);
            if (entry == null) return null;
            if (now >= entry.expiresAt()) { entries.remove(key); return null; }
            return entry.value();
        }
        void put(String key, String value, long now) {
            entries.put(key, new CacheEntry(value, now + ttlMs));
            while (entries.size() > capacity) {
                entries.remove(entries.keySet().iterator().next());
            }
        }
        Set<String> keys() { return new LinkedHashSet<>(entries.keySet()); }
    }

    static class ConnectionPool {
        private final boolean[] inUse;
        ConnectionPool(int size) {
            if (size < 1) throw new IllegalArgumentException("Pool size must be positive.");
            inUse = new boolean[size];
        }
        synchronized int acquire() {
            for (int i = 0; i < inUse.length; i++) {
                if (!inUse[i]) { inUse[i] = true; return i + 1; }
            }
            return -1;
        }
        synchronized void release(int id) {
            if (id < 1 || id > inUse.length || !inUse[id - 1])
                throw new IllegalStateException("Connection is unknown or not leased.");
            inUse[id - 1] = false;
        }
    }

    static List<List<Integer>> batches(List<Integer> values, int size) {
        if (size < 1) throw new IllegalArgumentException("Batch size must be positive.");
        List<List<Integer>> result = new ArrayList<>();
        for (int i = 0; i < values.size(); i += size)
            result.add(List.copyOf(values.subList(i, Math.min(values.size(), i + size))));
        return result;
    }

    public static void main(String[] args) throws Exception {
        TtlLruCache cache = new TtlLruCache(2, 10000);
        cache.put("product:1", "Keyboard", 100);
        System.out.println("Cache hit: " + cache.get("product:1", 105));
        System.out.println("Expired: " + cache.get("product:1", 10101));
        cache.put("product:2", "Mouse", 10200);
        cache.put("product:3", "Monitor", 10200);
        cache.put("product:4", "Dock", 10200);
        System.out.println("LRU keys: " + cache.keys());

        ConnectionPool pool = new ConnectionPool(2);
        int first = pool.acquire(), second = pool.acquire();
        System.out.println("Pool leases: " + first + ", " + second);
        System.out.println("Third acquisition while full: " + pool.acquire());
        pool.release(first);
        System.out.println("After release: " + pool.acquire());

        ExecutorService executor = Executors.newFixedThreadPool(2);
        try {
            List<Future<String>> futures = new ArrayList<>();
            for (int id : List.of(1, 2, 3, 4, 5)) {
                final int itemId = id;
                futures.add(executor.submit(() -> "item-" + itemId));
            }
            List<String> results = new ArrayList<>();
            for (Future<String> future : futures) results.add(future.get());
            System.out.println("Bounded worker results: " + results);
        } finally {
            executor.shutdown();
        }
        System.out.println("Batches: " + batches(List.of(1, 2, 3, 4, 5), 2));
    }
}
