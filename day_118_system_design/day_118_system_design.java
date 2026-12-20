/*
 * Day 118 - System Design
 * Java 17 URL shortener model and capacity estimation.
 * Compile: javac day_118_system_design.java
 * Run: java Day118SystemDesign
 */
import java.util.*;

class Day118SystemDesign {
    static final String ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";

    static String encodeBase62(long number) {
        if (number < 0) throw new IllegalArgumentException("Identifier cannot be negative.");
        if (number == 0) return "0";
        StringBuilder result = new StringBuilder();
        while (number > 0) {
            result.append(ALPHABET.charAt((int) (number % 62)));
            number /= 62;
        }
        return result.reverse().toString();
    }

    record CapacityPlan(double readsPerSecond, double writesPerSecond,
                        double recordBytes, double retentionDays, double peakFactor) {
        void print() {
            if (readsPerSecond <= 0 || writesPerSecond <= 0 || recordBytes <= 0 || retentionDays <= 0)
                throw new IllegalArgumentException("Capacity inputs must be positive.");
            double dailyWrites = writesPerSecond * 86400;
            double rawGb = dailyWrites * retentionDays * recordBytes / (1024.0 * 1024 * 1024);
            System.out.println("daily_writes=" + dailyWrites);
            System.out.println("peak_read_rps=" + Math.ceil(readsPerSecond * peakFactor));
            System.out.println("peak_write_rps=" + Math.ceil(writesPerSecond * peakFactor));
            System.out.println("raw_storage_gb=" + rawGb);
        }
    }

    static class ShortUrlService {
        private final String domain;
        private long nextId = 1000;
        private final Map<String, String> byCode = new HashMap<>();
        private final Map<String, String> byUrl = new HashMap<>();
        ShortUrlService(String domain) {
            if (domain == null || !domain.startsWith("https://"))
                throw new IllegalArgumentException("Use an HTTPS public domain.");
            this.domain = domain.replaceAll("/$", "");
        }
        String create(String longUrl) {
            if (!(longUrl.startsWith("https://") || longUrl.startsWith("http://")))
                throw new IllegalArgumentException("Long URL must be absolute HTTP(S).");
            if (byUrl.containsKey(longUrl)) return domain + "/" + byUrl.get(longUrl);
            String code = encodeBase62(nextId++);
            byCode.put(code, longUrl);
            byUrl.put(longUrl, code);
            return domain + "/" + code;
        }
        String redirectTarget(String code) {
            if (!byCode.containsKey(code)) throw new NoSuchElementException("Short code does not exist.");
            return byCode.get(code);
        }
    }

    public static void main(String[] args) {
        ShortUrlService service = new ShortUrlService("https://s.example");
        String longUrl = "https://example.com/articles/backend-design";
        String shortUrl = service.create(longUrl);
        System.out.println("Created: " + shortUrl);
        System.out.println("Idempotent repeat: " + service.create(longUrl));
        System.out.println("Redirect target: " + service.redirectTarget(shortUrl.substring(shortUrl.lastIndexOf('/') + 1)));
        System.out.println("\nCapacity estimate:");
        new CapacityPlan(5000, 100, 500, 365, 3).print();
    }
}
