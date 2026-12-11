import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.LongAdder;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/*
 * Nginx and Reverse Proxy Enterprise Governance
 *
 * Enterprise implementation:
 * - Immutable configuration records
 * - Virtual host management
 * - Route precedence
 * - TLS termination policies
 * - Upstream pools
 * - Load balancing
 * - Health state transitions
 * - Connection draining
 * - Request eligibility
 * - Static file routing
 * - Operational metrics
 * - Validation and custom exceptions
 *
 * Compile:
 * javac ReverseProxyEnterprise.java
 *
 * Run:
 * java ReverseProxyEnterprise
 */

public class ReverseProxyEnterprise {

    enum Protocol {
        HTTP, HTTPS
    }

    enum BackendStatus {
        HEALTHY, UNHEALTHY, DRAINING
    }

    enum BalanceStrategy {
        ROUND_ROBIN, LEAST_CONNECTIONS, WEIGHTED
    }

    enum RouteKind {
        API, STATIC, HEALTH
    }

    enum TLSVersion {
        TLS_1_2, TLS_1_3
    }

    static class ProxyException extends RuntimeException {
        ProxyException(String message) {
            super(message);
        }
    }

    static class ValidationException extends ProxyException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class NoAvailableBackendException extends ProxyException {
        NoAvailableBackendException(String message) {
            super(message);
        }
    }

    record BackendConfig(
        String id,
        String host,
        int port,
        int weight
    ) {
        BackendConfig {
            Objects.requireNonNull(id);
            Objects.requireNonNull(host);

            if (id.isBlank() || host.isBlank()) {
                throw new ValidationException(
                    "Backend identifier and host are required."
                );
            }

            if (port < 1 || port > 65535) {
                throw new ValidationException("Invalid backend port.");
            }

            if (weight < 1 || weight > 100) {
                throw new ValidationException("Weight must be between 1 and 100.");
            }

            if (host.contains("/") || host.contains("@")) {
                throw new ValidationException("Invalid backend hostname.");
            }
        }

        String address() {
            return host + ":" + port;
        }
    }

    record TLSConfiguration(
        boolean enabled,
        String certificatePath,
        String privateKeyPath,
        TLSVersion minimumVersion,
        boolean redirectHttp,
        boolean validateCertificates
    ) {
        TLSConfiguration {
            Objects.requireNonNull(minimumVersion);

            if (enabled) {
                if (certificatePath == null ||
                    privateKeyPath == null ||
                    certificatePath.isBlank() ||
                    privateKeyPath.isBlank()) {
                    throw new ValidationException(
                        "TLS requires certificate and private key paths."
                    );
                }
            }
        }
    }

    record ProxyPolicy(
        int failureThreshold,
        int maximumBodyBytes,
        int requestTimeoutMillis,
        boolean rejectUnknownHosts,
        boolean requireHealthyBackend,
        boolean preserveHostHeader
    ) {
        ProxyPolicy {
            if (failureThreshold < 1 ||
                maximumBodyBytes < 1 ||
                requestTimeoutMillis < 100) {
                throw new ValidationException("Invalid proxy policy.");
            }
        }
    }

    record ProxyRoute(
        String prefix,
        RouteKind kind,
        String destination
    ) {
        ProxyRoute {
            Objects.requireNonNull(prefix);
            Objects.requireNonNull(kind);
            Objects.requireNonNull(destination);

            if (!prefix.startsWith("/") ||
                destination.isBlank()) {
                throw new ValidationException("Invalid proxy route.");
            }
        }
    }

    record Request(
        String host,
        String path,
        String method,
        Protocol protocol,
        int bodyBytes
    ) {
        Request {
            Objects.requireNonNull(host);
            Objects.requireNonNull(path);
            Objects.requireNonNull(method);
            Objects.requireNonNull(protocol);

            if (bodyBytes < 0) {
                throw new ValidationException("Negative request body size.");
            }
        }
    }

    record RoutingDecision(
        boolean accepted,
        int statusCode,
        String destination,
        String reason
    ) {
        static RoutingDecision accept(String destination) {
            return new RoutingDecision(
                true, 200, destination, "Request accepted."
            );
        }

        static RoutingDecision reject(int status, String reason) {
            return new RoutingDecision(
                false, status, "", reason
            );
        }
    }

    record BackendSnapshot(
        String id,
        String address,
        BackendStatus status,
        int activeConnections,
        long totalRequests,
        long totalFailures
    ) {}

    static final class Backend {
        private final BackendConfig config;

        private BackendStatus status = BackendStatus.HEALTHY;
        private int activeConnections;
        private int consecutiveFailures;

        private final LongAdder totalRequests = new LongAdder();
        private final LongAdder totalFailures = new LongAdder();

        Backend(BackendConfig config) {
            this.config = config;
        }

        synchronized void acquire() {
            if (status != BackendStatus.HEALTHY) {
                throw new NoAvailableBackendException(
                    "Backend is not accepting connections: " + config.id()
                );
            }

            activeConnections++;
            totalRequests.increment();
        }

        synchronized void release(
            boolean success,
            int failureThreshold
        ) {
            activeConnections = Math.max(0, activeConnections - 1);

            if (success) {
                consecutiveFailures = 0;
                status = BackendStatus.HEALTHY;
            } else {
                consecutiveFailures++;
                totalFailures.increment();

                if (consecutiveFailures >= failureThreshold) {
                    status = BackendStatus.UNHEALTHY;
                }
            }
        }

        synchronized void drain() {
            status = BackendStatus.DRAINING;
        }

        synchronized void recover() {
            consecutiveFailures = 0;
            status = BackendStatus.HEALTHY;
        }

        synchronized BackendSnapshot snapshot() {
            return new BackendSnapshot(
                config.id(),
                config.address(),
                status,
                activeConnections,
                totalRequests.sum(),
                totalFailures.sum()
            );
        }

        BackendConfig config() {
            return config;
        }
    }

    static final class UpstreamPool {
        private final List<Backend> backends;
        private final BalanceStrategy strategy;
        private final AtomicInteger cursor = new AtomicInteger();

        UpstreamPool(
            List<BackendConfig> configurations,
            BalanceStrategy strategy
        ) {
            if (configurations.isEmpty()) {
                throw new ValidationException(
                    "An upstream pool cannot be empty."
                );
            }

            Set<String> identifiers = new HashSet<>();

            for (BackendConfig config : configurations) {
                if (!identifiers.add(config.id())) {
                    throw new ValidationException(
                        "Duplicate backend: " + config.id()
                    );
                }
            }

            this.backends = configurations.stream()
                .map(Backend::new)
                .collect(Collectors.toCollection(ArrayList::new));

            this.strategy = Objects.requireNonNull(strategy);
        }

        Backend select() {
            List<Backend> healthy = backends.stream()
                .filter(backend ->
                    backend.snapshot().status() == BackendStatus.HEALTHY
                )
                .toList();

            if (healthy.isEmpty()) {
                throw new NoAvailableBackendException(
                    "No healthy upstream servers."
                );
            }

            Backend selected;

            switch (strategy) {
                case ROUND_ROBIN -> {
                    int index = Math.floorMod(
                        cursor.getAndIncrement(),
                        healthy.size()
                    );

                    selected = healthy.get(index);
                }

                case LEAST_CONNECTIONS -> {
                    selected = healthy.stream()
                        .min(Comparator.comparingInt(
                            backend -> backend.snapshot().activeConnections()
                        ))
                        .orElseThrow();
                }

                case WEIGHTED -> {
                    int totalWeight = healthy.stream()
                        .mapToInt(item -> item.config().weight())
                        .sum();

                    int position = Math.floorMod(
                        cursor.getAndIncrement(),
                        totalWeight
                    );

                    selected = healthy.get(0);

                    for (Backend backend : healthy) {
                        if (position < backend.config().weight()) {
                            selected = backend;
                            break;
                        }

                        position -= backend.config().weight();
                    }
                }

                default -> throw new ValidationException(
                    "Unsupported load balancing strategy."
                );
            }

            selected.acquire();
            return selected;
        }

        void complete(Backend backend, boolean success, int threshold) {
            backend.release(success, threshold);
        }

        void drain(String id) {
            find(id).drain();
        }

        void recover(String id) {
            find(id).recover();
        }

        private Backend find(String id) {
            return backends.stream()
                .filter(item -> item.config().id().equals(id))
                .findFirst()
                .orElseThrow(() ->
                    new ValidationException("Unknown backend: " + id)
                );
        }

        List<BackendSnapshot> snapshots() {
            return backends.stream()
                .map(Backend::snapshot)
                .toList();
        }
    }

    static final class RoutingService {
        private static final Pattern HOST_PATTERN =
            Pattern.compile(
                "^[a-zA-Z0-9][a-zA-Z0-9.-]{0,251}[a-zA-Z0-9]$|^[a-zA-Z0-9]$"
            );

        private static final Set<String> METHODS = Set.of(
            "GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"
        );

        private final Map<String, List<ProxyRoute>> virtualHosts =
            new ConcurrentHashMap<>();

        private final UpstreamPool pool;
        private final TLSConfiguration tls;
        private final ProxyPolicy policy;

        RoutingService(
            UpstreamPool pool,
            TLSConfiguration tls,
            ProxyPolicy policy
        ) {
            this.pool = pool;
            this.tls = tls;
            this.policy = policy;
        }

        void registerVirtualHost(
            String host,
            List<ProxyRoute> routes
        ) {
            if (!HOST_PATTERN.matcher(host).matches()) {
                throw new ValidationException("Invalid virtual host.");
            }

            if (routes.isEmpty()) {
                throw new ValidationException(
                    "Virtual host requires at least one route."
                );
            }

            List<ProxyRoute> ordered = routes.stream()
                .sorted(
                    Comparator.comparingInt(
                        (ProxyRoute route) -> route.prefix().length()
                    ).reversed()
                )
                .toList();

            if (virtualHosts.putIfAbsent(host, ordered) != null) {
                throw new ValidationException(
                    "Virtual host already registered."
                );
            }
        }

        RoutingDecision evaluate(Request request) {
            if (!HOST_PATTERN.matcher(request.host()).matches()) {
                return RoutingDecision.reject(400, "Invalid host.");
            }

            if (!request.path().startsWith("/") ||
                request.path().contains("\\") ||
                request.path().contains("\r") ||
                request.path().contains("\n") ||
                request.path().contains("\0")) {
                return RoutingDecision.reject(400, "Invalid path.");
            }

            if (request.path().contains("/../") ||
                request.path().endsWith("/..")) {
                return RoutingDecision.reject(
                    403, "Path traversal rejected."
                );
            }

            if (!METHODS.contains(request.method())) {
                return RoutingDecision.reject(405, "Method not allowed.");
            }

            if (request.bodyBytes() > policy.maximumBodyBytes()) {
                return RoutingDecision.reject(
                    413, "Request body too large."
                );
            }

            if (tls.enabled() &&
                tls.redirectHttp() &&
                request.protocol() == Protocol.HTTP) {
                return RoutingDecision.accept("HTTPS_REDIRECT");
            }

            if (request.path().equals("/health")) {
                return RoutingDecision.accept("LOCAL_HEALTH_ENDPOINT");
            }

            List<ProxyRoute> routes = virtualHosts.get(request.host());

            if (routes == null) {
                return RoutingDecision.reject(
                    policy.rejectUnknownHosts() ? 421 : 404,
                    "Unknown virtual host."
                );
            }

            Optional<ProxyRoute> matched = routes.stream()
                .filter(route ->
                    request.path().startsWith(route.prefix())
                )
                .findFirst();

            if (matched.isEmpty()) {
                return RoutingDecision.reject(404, "Route not found.");
            }

            ProxyRoute route = matched.get();

            return switch (route.kind()) {
                case STATIC -> RoutingDecision.accept(
                    "STATIC:" + route.destination()
                );

                case HEALTH -> RoutingDecision.accept(
                    "LOCAL_HEALTH_ENDPOINT"
                );

                case API -> {
                    try {
                        Backend backend = pool.select();
                        yield RoutingDecision.accept(
                            "UPSTREAM:" + backend.config().id()
                        );
                    } catch (NoAvailableBackendException error) {
                        yield RoutingDecision.reject(503, error.getMessage());
                    }
                }
            };
        }

        UpstreamPool pool() {
            return pool;
        }
    }

    static final class ReverseProxyService {
        private final RoutingService routing;
        private final ProxyPolicy policy;
        private final LongAdder acceptedRequests = new LongAdder();
        private final LongAdder rejectedRequests = new LongAdder();

        ReverseProxyService(
            RoutingService routing,
            ProxyPolicy policy
        ) {
            this.routing = routing;
            this.policy = policy;
        }

        RoutingDecision process(Request request) {
            RoutingDecision decision = routing.evaluate(request);

            if (decision.accepted()) {
                acceptedRequests.increment();
            } else {
                rejectedRequests.increment();
            }

            return decision;
        }

        void complete(String backendId, boolean success) {
            Backend backend = routing.pool().snapshots().stream()
                .filter(item -> item.id().equals(backendId))
                .findFirst()
                .map(snapshot -> backendReference(backendId))
                .orElseThrow(() ->
                    new ValidationException("Unknown backend.")
                );

            routing.pool().complete(
                backend,
                success,
                policy.failureThreshold()
            );
        }

        private Backend backendReference(String id) {
            return routing.pool().backends.stream()
                .filter(item -> item.config().id().equals(id))
                .findFirst()
                .orElseThrow();
        }

        void printMetrics() {
            System.out.println("\nREQUEST METRICS");
            System.out.println("Accepted: " + acceptedRequests.sum());
            System.out.println("Rejected: " + rejectedRequests.sum());

            System.out.println("\nBACKEND METRICS");

            routing.pool().snapshots().forEach(System.out::println);
        }
    }

    public static void main(String[] args) {
        try {
            TLSConfiguration tls = new TLSConfiguration(
                true,
                "/etc/nginx/certs/server.crt",
                "/etc/nginx/certs/server.key",
                TLSVersion.TLS_1_2,
                true,
                true
            );

            ProxyPolicy policy = new ProxyPolicy(
                3,
                2 * 1024 * 1024,
                5000,
                true,
                true,
                false
            );

            List<BackendConfig> backends = List.of(
                new BackendConfig("api-1", "10.0.0.11", 8001, 3),
                new BackendConfig("api-2", "10.0.0.12", 8002, 2),
                new BackendConfig("api-3", "10.0.0.13", 8003, 1)
            );

            UpstreamPool pool = new UpstreamPool(
                backends,
                BalanceStrategy.LEAST_CONNECTIONS
            );

            RoutingService routing = new RoutingService(
                pool,
                tls,
                policy
            );

            routing.registerVirtualHost(
                "api.example.com",
                List.of(
                    new ProxyRoute(
                        "/",
                        RouteKind.API,
                        "api-pool"
                    ),
                    new ProxyRoute(
                        "/static/",
                        RouteKind.STATIC,
                        "/srv/www"
                    ),
                    new ProxyRoute(
                        "/health",
                        RouteKind.HEALTH,
                        "local"
                    )
                )
            );

            ReverseProxyService service = new ReverseProxyService(
                routing,
                policy
            );

            List<Request> requests = List.of(
                new Request(
                    "api.example.com",
                    "/api/v1/users",
                    "GET",
                    Protocol.HTTPS,
                    0
                ),
                new Request(
                    "api.example.com",
                    "/static/index.html",
                    "GET",
                    Protocol.HTTPS,
                    0
                ),
                new Request(
                    "api.example.com",
                    "/health",
                    "GET",
                    Protocol.HTTPS,
                    0
                ),
                new Request(
                    "api.example.com",
                    "/api/v1/orders",
                    "POST",
                    Protocol.HTTP,
                    256
                ),
                new Request(
                    "unknown.example.com",
                    "/api/v1/users",
                    "GET",
                    Protocol.HTTPS,
                    0
                )
            );

            for (Request request : requests) {
                RoutingDecision decision = service.process(request);

                System.out.println(
                    request.method() + " " +
                    request.path() + " -> " +
                    decision.statusCode() + " " +
                    decision.destination() + " " +
                    decision.reason()
                );

                if (decision.accepted() &&
                    decision.destination().startsWith("UPSTREAM:")) {
                    String id = decision.destination().substring(9);
                    service.complete(id, true);
                }
            }

            service.printMetrics();

            System.out.println("\nAll Java 17 tests completed.");

        } catch (ProxyException error) {
            System.err.println("Proxy error: " + error.getMessage());
            System.exit(1);
        }
    }
}
