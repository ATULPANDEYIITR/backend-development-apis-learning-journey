/*
 * Day 113 - Monitoring
 * Java 17 latency, throughput, error-rate, saturation, and alert calculation.
 * Compile: javac day_113_monitoring.java
 * Run: java Day113Monitoring
 */
import java.util.*;

class Day113Monitoring {
    record Sample(double latencyMs, int statusCode, int activeRequests, int capacity) {}
    record Report(int requests, double throughputRps, double p50, double p95,
                  double errorRatePercent, double saturationPercent) {}

    static double percentile(List<Double> values, double p) {
        if (values.isEmpty() || p <= 0 || p > 100) throw new IllegalArgumentException("Invalid percentile.");
        List<Double> sorted = new ArrayList<>(values);
        Collections.sort(sorted);
        int index = Math.max(0, (int) Math.ceil(p / 100.0 * sorted.size()) - 1);
        return sorted.get(index);
    }

    static Report summarize(List<Sample> samples, double windowSeconds) {
        if (samples.isEmpty() || windowSeconds <= 0) throw new IllegalArgumentException("Invalid window.");
        List<Double> latencies = new ArrayList<>();
        int errors = 0;
        double saturation = 0;
        for (Sample sample : samples) {
            if (sample.latencyMs() < 0 || sample.capacity() <= 0 || sample.activeRequests() < 0)
                throw new IllegalArgumentException("Invalid metric sample.");
            latencies.add(sample.latencyMs());
            if (sample.statusCode() >= 500) errors++;
            saturation = Math.max(saturation, 100.0 * sample.activeRequests() / sample.capacity());
        }
        return new Report(samples.size(), samples.size() / windowSeconds,
                percentile(latencies, 50), percentile(latencies, 95),
                100.0 * errors / samples.size(), saturation);
    }

    public static void main(String[] args) {
        List<Sample> samples = List.of(
            new Sample(80, 200, 30, 100), new Sample(120, 200, 45, 100),
            new Sample(640, 503, 92, 100), new Sample(510, 200, 88, 100),
            new Sample(95, 201, 70, 100), new Sample(720, 500, 96, 100)
        );
        Report r = summarize(samples, 10);
        System.out.println(r);
        if (r.p95() > 500) System.out.println("ALERT HIGH_P95_LATENCY");
        if (r.errorRatePercent() > 2) System.out.println("ALERT ERROR_BUDGET_BURN");
        if (r.saturationPercent() > 85) System.out.println("ALERT HIGH_RESOURCE_SATURATION");
        System.out.println("SLI is measured behavior; SLO is the target for that behavior.");
    }
}
