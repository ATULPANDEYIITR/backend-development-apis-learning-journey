/*
 * Day 114 - Distributed Tracing
 * Java 17 trace IDs, parent-child spans, and context propagation.
 * Compile: javac day_114_distributed_tracing.java
 * Run: java Day114DistributedTracing
 */
import java.util.*;

class Day114DistributedTracing {
    static class Span {
        final String traceId, spanId, name, service, parentSpanId;
        final double startMs;
        Double endMs;
        Span(String traceId, String spanId, String name, String service,
             String parentSpanId, double startMs) {
            this.traceId = traceId; this.spanId = spanId; this.name = name;
            this.service = service; this.parentSpanId = parentSpanId; this.startMs = startMs;
        }
        double duration() {
            if (endMs == null) throw new IllegalStateException("Span has not ended.");
            return endMs - startMs;
        }
    }

    static class Tracer {
        final String traceId = UUID.randomUUID().toString().replace("-", "");
        final List<Span> spans = new ArrayList<>();
        Span start(String name, String service, Span parent, double startMs) {
            Span span = new Span(traceId, UUID.randomUUID().toString().substring(0, 16),
                    name, service, parent == null ? null : parent.spanId, startMs);
            spans.add(span);
            return span;
        }
        void finish(Span span, double endMs) {
            if (endMs < span.startMs || span.endMs != null)
                throw new IllegalArgumentException("Invalid or repeated span completion.");
            span.endMs = endMs;
        }
        String traceparent(Span span) {
            return "00-" + span.traceId + "-" + span.spanId + "-01";
        }
        void print() {
            for (Span span : spans) {
                System.out.printf("%s %s parent=%s duration_ms=%.1f%n",
                        span.service, span.name,
                        span.parentSpanId == null ? "ROOT" : span.parentSpanId,
                        span.duration());
            }
        }
    }

    public static void main(String[] args) {
        Tracer tracer = new Tracer();
        Span root = tracer.start("POST /orders", "api-gateway", null, 0);
        Span auth = tracer.start("validate-token", "identity", root, 2);
        tracer.finish(auth, 8);
        Span inventory = tracer.start("reserve-stock", "inventory", root, 10);
        tracer.finish(inventory, 38);
        Span insert = tracer.start("insert-order", "orders", root, 40);
        tracer.finish(insert, 55);
        tracer.finish(root, 60);
        System.out.println("Trace ID: " + tracer.traceId);
        System.out.println("traceparent: " + tracer.traceparent(root));
        System.out.println("Spans:");
        tracer.print();
    }
}
