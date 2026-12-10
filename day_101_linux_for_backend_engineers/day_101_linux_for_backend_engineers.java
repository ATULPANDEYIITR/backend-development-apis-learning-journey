import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.attribute.PosixFilePermission;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.TreeMap;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/*
 * Linux for Backend Engineers
 *
 * Enterprise Linux operations and infrastructure governance.
 *
 * Java 17, standard library only.
 */

public class LinuxBackendEnterprise {

    // ---------------------------------------------------------------
    // Enumerations
    // ---------------------------------------------------------------

    enum ServiceState {
        ACTIVE,
        INACTIVE,
        FAILED,
        UNKNOWN
    }

    enum CheckState {
        PASSED,
        FAILED,
        PENDING
    }

    enum Severity {
        INFO,
        WARNING,
        ERROR,
        CRITICAL
    }

    enum PermissionAction {
        READ,
        WRITE,
        EXECUTE
    }

    enum OperationalStatus {
        APPROVED,
        REJECTED,
        PENDING
    }

    // ---------------------------------------------------------------
    // Custom exceptions
    // ---------------------------------------------------------------

    static class OperationalException extends Exception {
        OperationalException(String message) {
            super(message);
        }

        OperationalException(String message, Throwable cause) {
            super(message, cause);
        }
    }

    static class PolicyViolationException extends OperationalException {
        PolicyViolationException(String message) {
            super(message);
        }
    }

    // ---------------------------------------------------------------
    // Immutable domain records
    // ---------------------------------------------------------------

    record ProcessRecord(
        int pid,
        int parentPid,
        String name,
        String state,
        long memoryKb,
        int threadCount
    ) {
        ProcessRecord {
            if (pid <= 1 || parentPid < 0 ||
                name == null || name.isBlank() ||
                name.length() > 256 ||
                memoryKb < 0 ||
                threadCount < 0) {
                throw new IllegalArgumentException(
                    "Invalid process record."
                );
            }
        }
    }

    record ServiceRecord(
        String name,
        ServiceState state,
        boolean enabledAtBoot,
        Set<String> dependencies,
        String description
    ) {
        ServiceRecord {
            validateServiceName(name);

            Objects.requireNonNull(state);
            Objects.requireNonNull(description);

            dependencies = Set.copyOf(dependencies);

            if (dependencies.contains(name)) {
                throw new IllegalArgumentException(
                    "A service cannot depend on itself."
                );
            }
        }
    }

    record LogRecord(
        Instant timestamp,
        String service,
        Severity severity,
        String message
    ) {
        LogRecord {
            Objects.requireNonNull(timestamp);
            Objects.requireNonNull(severity);

            if (service == null || service.isBlank() ||
                message == null || message.isBlank() ||
                message.length() > 8192) {
                throw new IllegalArgumentException(
                    "Invalid log record."
                );
            }
        }
    }

    record NetworkEndpoint(
        String hostname,
        int port,
        boolean dnsResolved,
        boolean reachable,
        double latencyMs
    ) {
        NetworkEndpoint {
            if (hostname == null || hostname.isBlank() ||
                hostname.length() > 253 ||
                port < 1 || port > 65535 ||
                latencyMs < 0) {
                throw new IllegalArgumentException(
                    "Invalid network endpoint."
                );
            }
        }
    }

    record FileSecurity(
        Path path,
        int ownerUid,
        int groupGid,
        Set<PosixFilePermission> permissions
    ) {
        FileSecurity {
            Objects.requireNonNull(path);
            permissions = Set.copyOf(permissions);

            if (ownerUid < 0 || groupGid < 0) {
                throw new IllegalArgumentException(
                    "Invalid file ownership."
                );
            }
        }
    }

    record Principal(
        int uid,
        int primaryGid,
        Set<Integer> supplementaryGroups,
        boolean privileged
    ) {
        Principal {
            if (uid < 0 || primaryGid < 0) {
                throw new IllegalArgumentException(
                    "Invalid principal."
                );
            }

            supplementaryGroups = Set.copyOf(
                supplementaryGroups
            );
        }
    }

    record OperationalCheck(
        String name,
        CheckState state,
        String details
    ) {}

    record GovernanceResult(
        OperationalStatus status,
        List<OperationalCheck> checks
    ) {
        GovernanceResult {
            checks = List.copyOf(checks);
        }
    }

    // ---------------------------------------------------------------
    // Validation
    // ---------------------------------------------------------------

    private static final Pattern SERVICE_PATTERN =
        Pattern.compile("[A-Za-z0-9_.@:-]{1,128}");

    private static void validateServiceName(String name) {
        if (name == null ||
            !SERVICE_PATTERN.matcher(name).matches()) {
            throw new IllegalArgumentException(
                "Invalid Linux service name."
            );
        }
    }

    // ---------------------------------------------------------------
    // Process repository
    // ---------------------------------------------------------------

    static class ProcessRepository {
        private final Map<Integer, ProcessRecord> processes =
            new TreeMap<>();

        public synchronized void register(ProcessRecord process) {
            processes.put(process.pid(), process);
        }

        public synchronized Optional<ProcessRecord> find(int pid) {
            return Optional.ofNullable(processes.get(pid));
        }

        public synchronized List<ProcessRecord> topMemoryConsumers(
            int limit
        ) {
            if (limit < 1 || limit > 1000) {
                throw new IllegalArgumentException(
                    "Invalid result limit."
                );
            }

            return processes.values()
                .stream()
                .sorted((a, b) ->
                    Long.compare(b.memoryKb(), a.memoryKb()))
                .limit(limit)
                .toList();
        }

        public synchronized long totalMemoryKb() {
            return processes.values()
                .stream()
                .mapToLong(ProcessRecord::memoryKb)
                .reduce(0L, Math::addExact);
        }

        public synchronized int size() {
            return processes.size();
        }
    }

    // ---------------------------------------------------------------
    // Permission evaluation
    // ---------------------------------------------------------------

    static class PermissionService {

        private static final Set<PosixFilePermission> OWNER_READ =
            Set.of(PosixFilePermission.OWNER_READ);

        public boolean allowed(
            Principal principal,
            FileSecurity file,
            PermissionAction action
        ) {
            if (principal.privileged()) {
                return true;
            }

            boolean owner = principal.uid() == file.ownerUid();

            boolean group =
                principal.primaryGid() == file.groupGid() ||
                principal.supplementaryGroups().contains(
                    file.groupGid()
                );

            Set<PosixFilePermission> permissions =
                file.permissions();

            if (owner) {
                return contains(
                    permissions,
                    action,
                    "OWNER"
                );
            }

            if (group) {
                return contains(
                    permissions,
                    action,
                    "GROUP"
                );
            }

            return contains(
                permissions,
                action,
                "OTHERS"
            );
        }

        private boolean contains(
            Set<PosixFilePermission> permissions,
            PermissionAction action,
            String category
        ) {
            String suffix = switch (action) {
                case READ -> "READ";
                case WRITE -> "WRITE";
                case EXECUTE -> "EXECUTE";
            };

            return permissions.contains(
                PosixFilePermission.valueOf(
                    category + "_" + suffix
                )
            );
        }

        public FileSecurity inspect(Path path)
            throws OperationalException {

            try {
                if (Files.isSymbolicLink(path)) {
                    throw new PolicyViolationException(
                        "Symbolic links are not accepted."
                    );
                }

                var owner = Files.getOwner(
                    path,
                    LinkOption.NOFOLLOW_LINKS
                );

                var permissions = Files.getPosixFilePermissions(
                    path,
                    LinkOption.NOFOLLOW_LINKS
                );

                // Numeric ownership requires a Unix principal lookup.
                // This method reports ownership through the file system
                // while the domain record uses numeric identities.
                return new FileSecurity(
                    path.toRealPath(),
                    0,
                    0,
                    permissions
                );

            } catch (IOException | UnsupportedOperationException e) {
                throw new OperationalException(
                    "Permission inspection failed.",
                    e
                );
            }
        }

        public String format(FileSecurity file) {
            StringBuilder mode = new StringBuilder();

            PosixFilePermission[] values =
                PosixFilePermission.values();

            for (int i = 0; i < values.length; i += 3) {
                mode.append(
                    file.permissions().contains(values[i]) ? 'r' : '-'
                );
                mode.append(
                    file.permissions().contains(values[i + 1]) ? 'w' : '-'
                );
                mode.append(
                    file.permissions().contains(values[i + 2]) ? 'x' : '-'
                );
            }

            return mode.toString();
        }
    }

    // ---------------------------------------------------------------
    // Service registry and lifecycle
    // ---------------------------------------------------------------

    static class ServiceRegistry {
        private final Map<String, ServiceRecord> services =
            new HashMap<>();

        public synchronized void register(ServiceRecord service) {
            if (services.containsKey(service.name())) {
                throw new IllegalArgumentException(
                    "Duplicate service registration."
                );
            }

            services.put(service.name(), service);
        }

        public synchronized Optional<ServiceRecord> find(
            String name
        ) {
            return Optional.ofNullable(services.get(name));
        }

        public synchronized List<ServiceRecord> all() {
            return services.values()
                .stream()
                .sorted((a, b) -> a.name().compareTo(b.name()))
                .toList();
        }

        public synchronized void transition(
            String name,
            ServiceState target
        ) throws OperationalException {

            ServiceRecord current = services.get(name);

            if (current == null) {
                throw new OperationalException(
                    "Service does not exist: " + name
                );
            }

            if (target == ServiceState.ACTIVE) {
                for (String dependency : current.dependencies()) {
                    ServiceRecord required = services.get(dependency);

                    if (required == null ||
                        required.state() != ServiceState.ACTIVE) {
                        throw new PolicyViolationException(
                            "Dependency is unavailable: " + dependency
                        );
                    }
                }
            }

            services.put(
                name,
                new ServiceRecord(
                    current.name(),
                    target,
                    current.enabledAtBoot(),
                    current.dependencies(),
                    current.description()
                )
            );
        }

        public synchronized boolean allHealthy() {
            return services.values().stream().allMatch(
                service ->
                    service.state() == ServiceState.ACTIVE &&
                    service.dependencies().stream().allMatch(
                        dependency -> {
                            ServiceRecord required =
                                services.get(dependency);

                            return required != null &&
                                   required.state() == ServiceState.ACTIVE;
                        }
                    )
            );
        }
    }

    // ---------------------------------------------------------------
    // Log analytics
    // ---------------------------------------------------------------

    static class LogRepository {
        private final List<LogRecord> records =
            new ArrayList<>();

        public synchronized void append(LogRecord record) {
            records.add(record);
        }

        public synchronized Map<String, Long> countByService() {
            return records.stream().collect(
                Collectors.groupingBy(
                    LogRecord::service,
                    TreeMap::new,
                    Collectors.counting()
                )
            );
        }

        public synchronized long countCritical() {
            return records.stream()
                .filter(record ->
                    record.severity() == Severity.CRITICAL)
                .count();
        }

        public synchronized List<LogRecord> recentFailures(
            int limit
        ) {
            if (limit < 1 || limit > 10000) {
                throw new IllegalArgumentException(
                    "Invalid log limit."
                );
            }

            return records.stream()
                .filter(record ->
                    record.severity() == Severity.ERROR ||
                    record.severity() == Severity.CRITICAL
                )
                .sorted((a, b) ->
                    b.timestamp().compareTo(a.timestamp()))
                .limit(limit)
                .toList();
        }
    }

    // ---------------------------------------------------------------
    // Network monitoring
    // ---------------------------------------------------------------

    static class NetworkService {
        private final Map<String, NetworkEndpoint> endpoints =
            new HashMap<>();

        private String key(String host, int port) {
            return host.toLowerCase() + ":" + port;
        }

        public synchronized void record(
            NetworkEndpoint endpoint
        ) {
            endpoints.put(
                key(endpoint.hostname(), endpoint.port()),
                endpoint
            );
        }

        public synchronized boolean isAvailable(
            String host,
            int port
        ) {
            NetworkEndpoint endpoint =
                endpoints.get(key(host, port));

            return endpoint != null &&
                   endpoint.dnsResolved() &&
                   endpoint.reachable();
        }

        public synchronized List<NetworkEndpoint> all() {
            return List.copyOf(endpoints.values());
        }

        public CompletableFuture<Boolean> checkTcp(
            String host,
            int port,
            int timeoutMs
        ) {
            validateServiceName("network-check");

            if (port < 1 || port > 65535 ||
                timeoutMs < 100 || timeoutMs > 30000) {
                throw new IllegalArgumentException(
                    "Invalid connection parameters."
                );
            }

            return CompletableFuture.supplyAsync(() -> {
                try (var socket = new java.net.Socket()) {
                    socket.connect(
                        new java.net.InetSocketAddress(host, port),
                        timeoutMs
                    );
                    return true;
                } catch (IOException e) {
                    return false;
                }
            });
        }
    }

    // ---------------------------------------------------------------
    // Linux command service
    // ---------------------------------------------------------------

    static class LinuxCommandService {

        private static final Set<String> ALLOWED = Set.of(
            "ps", "uname", "uptime", "df",
            "free", "ss", "systemctl",
            "journalctl", "ip", "id"
        );

        public String execute(
            String command,
            List<String> arguments,
            int timeoutSeconds
        ) throws OperationalException {

            if (!ALLOWED.contains(command)) {
                throw new PolicyViolationException(
                    "Command is not permitted: " + command
                );
            }

            if (timeoutSeconds < 1 || timeoutSeconds > 120) {
                throw new IllegalArgumentException(
                    "Invalid command timeout."
                );
            }

            List<String> invocation = new ArrayList<>();
            invocation.add(command);
            invocation.addAll(arguments);

            ProcessBuilder builder = new ProcessBuilder(invocation);
            builder.redirectErrorStream(true);

            try {
                Process process = builder.start();

                boolean completed = process.waitFor(
                    timeoutSeconds,
                    TimeUnit.SECONDS
                );

                if (!completed) {
                    process.destroyForcibly();

                    throw new OperationalException(
                        "Command timed out."
                    );
                }

                String output = new String(
                    process.getInputStream().readAllBytes(),
                    StandardCharsets.UTF_8
                );

                if (process.exitValue() != 0) {
                    throw new OperationalException(
                        "Command failed: " + output
                    );
                }

                return output;

            } catch (IOException e) {
                throw new OperationalException(
                    "Command execution failed.",
                    e
                );
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();

                throw new OperationalException(
                    "Command execution interrupted.",
                    e
                );
            }
        }
    }

    // ---------------------------------------------------------------
    // Shell automation policy
    // ---------------------------------------------------------------

    static class ShellAutomationService {
        private static final String SCRIPT = """
            #!/usr/bin/env bash
            set -Eeuo pipefail

            SERVICE="${1:-nginx}"

            log() {
                printf '[%s] %s\\n' "$(date -Is)" "$*"
            }

            if ! command -v systemctl >/dev/null 2>&1; then
                log "ERROR: systemctl unavailable"
                exit 2
            fi

            if systemctl is-active --quiet "$SERVICE"; then
                log "Service $SERVICE is active"
            else
                log "ERROR: Service $SERVICE is inactive"
                exit 1
            fi

            df -h /
            log "Health check completed"
            """;

        public void create(Path destination)
            throws OperationalException {

            if (!destination.getFileName()
                    .toString().endsWith(".sh")) {
                throw new PolicyViolationException(
                    "Shell script must have .sh extension."
                );
            }

            try {
                Files.writeString(
                    destination,
                    SCRIPT,
                    StandardCharsets.UTF_8,
                    java.nio.file.StandardOpenOption.CREATE_NEW,
                    java.nio.file.StandardOpenOption.WRITE
                );

                Files.setPosixFilePermissions(
                    destination,
                    EnumSet.of(
                        PosixFilePermission.OWNER_READ,
                        PosixFilePermission.OWNER_WRITE,
                        PosixFilePermission.OWNER_EXECUTE
                    )
                );

            } catch (IOException | UnsupportedOperationException e) {
                throw new OperationalException(
                    "Shell script creation failed.",
                    e
                );
            }
        }
    }

    // ---------------------------------------------------------------
    // Governance policy
    // ---------------------------------------------------------------

    record GovernancePolicy(
        boolean requireHealthyServices,
        boolean requireNetwork,
        boolean requireNoCriticalLogs,
        long maximumMemoryKb
    ) {
        GovernancePolicy {
            if (maximumMemoryKb <= 0) {
                throw new IllegalArgumentException(
                    "Memory limit must be positive."
                );
            }
        }
    }

    static class GovernanceService {

        public GovernanceResult evaluate(
            ProcessRepository processes,
            ServiceRegistry services,
            NetworkService network,
            LogRepository logs,
            GovernancePolicy policy,
            String host,
            int port
        ) {
            List<OperationalCheck> checks =
                new ArrayList<>();

            add(
                checks,
                "service_health",
                !policy.requireHealthyServices() ||
                    services.allHealthy(),
                "Service and dependency states."
            );

            long memory = processes.totalMemoryKb();

            add(
                checks,
                "process_memory",
                memory <= policy.maximumMemoryKb(),
                "Observed memory: " + memory + " kB."
            );

            add(
                checks,
                "network_connectivity",
                !policy.requireNetwork() ||
                    network.isAvailable(host, port),
                "Required network endpoint."
            );

            long critical = logs.countCritical();

            add(
                checks,
                "critical_logs",
                !policy.requireNoCriticalLogs() || critical == 0,
                "Critical events: " + critical
            );

            boolean passed = checks.stream().allMatch(
                check -> check.state() == CheckState.PASSED
            );

            return new GovernanceResult(
                passed
                    ? OperationalStatus.APPROVED
                    : OperationalStatus.REJECTED,
                checks
            );
        }

        private void add(
            List<OperationalCheck> checks,
            String name,
            boolean passed,
            String details
        ) {
            checks.add(new OperationalCheck(
                name,
                passed ? CheckState.PASSED : CheckState.FAILED,
                details
            ));
        }
    }

    // ---------------------------------------------------------------
    // Demonstration
    // ---------------------------------------------------------------

    static void runDemo() throws Exception {
        ProcessRepository processes = new ProcessRepository();

        processes.register(new ProcessRecord(
            101, 1, "nginx", "S", 85000, 12
        ));

        processes.register(new ProcessRecord(
            202, 1, "postgres", "S", 320000, 32
        ));

        processes.register(new ProcessRecord(
            303, 202, "postgres-worker", "R", 95000, 8
        ));

        ServiceRegistry services = new ServiceRegistry();

        services.register(new ServiceRecord(
            "postgresql",
            ServiceState.ACTIVE,
            true,
            Set.of(),
            "PostgreSQL database"
        ));

        services.register(new ServiceRecord(
            "nginx",
            ServiceState.ACTIVE,
            true,
            Set.of(),
            "Reverse proxy"
        ));

        services.register(new ServiceRecord(
            "backend-api",
            ServiceState.ACTIVE,
            true,
            Set.of("postgresql", "nginx"),
            "Backend API"
        ));

        NetworkService network = new NetworkService();

        network.record(new NetworkEndpoint(
            "database.internal",
            5432,
            true,
            true,
            2.45
        ));

        LogRepository logs = new LogRepository();

        logs.append(new LogRecord(
            Instant.now(),
            "backend-api",
            Severity.INFO,
            "Application started."
        ));

        logs.append(new LogRecord(
            Instant.now(),
            "backend-api",
            Severity.CRITICAL,
            "Database connection pool exhausted."
        ));

        GovernancePolicy policy = new GovernancePolicy(
            true,
            true,
            true,
            2_000_000
        );

        GovernanceResult result =
            new GovernanceService().evaluate(
                processes,
                services,
                network,
                logs,
                policy,
                "database.internal",
                5432
            );

        System.out.println("Linux Enterprise Operations");
        System.out.println("Process count: " + processes.size());
        System.out.println(
            "Total memory: " + processes.totalMemoryKb() + " kB"
        );

        System.out.println("\nTop memory consumers:");

        processes.topMemoryConsumers(3).forEach(
            process -> System.out.printf(
                "%d %-20s %d kB%n",
                process.pid(),
                process.name(),
                process.memoryKb()
            )
        );

        System.out.println("\nService states:");

        services.all().forEach(
            service -> System.out.println(
                service.name() + ": " + service.state()
            )
        );

        System.out.println("\nLog counts:");

        logs.countByService().forEach(
            (name, count) ->
                System.out.println(name + ": " + count)
        );

        System.out.println(
            "\nGovernance status: " + result.status()
        );

        result.checks().forEach(
            check -> System.out.println(
                check.name() + ": " +
                check.state() + " - " +
                check.details()
            )
        );
    }

    // ---------------------------------------------------------------
    // Tests
    // ---------------------------------------------------------------

    static void runTests() throws Exception {
        ProcessRepository processes = new ProcessRepository();

        processes.register(new ProcessRecord(
            100, 1, "test", "S", 1000, 2
        ));

        if (processes.totalMemoryKb() != 1000) {
            throw new AssertionError("Memory test failed.");
        }

        if (processes.find(100).isEmpty()) {
            throw new AssertionError("Process lookup failed.");
        }

        ServiceRegistry services = new ServiceRegistry();

        services.register(new ServiceRecord(
            "database",
            ServiceState.ACTIVE,
            true,
            Set.of(),
            "Database"
        ));

        services.register(new ServiceRecord(
            "api",
            ServiceState.INACTIVE,
            true,
            Set.of("database"),
            "API"
        ));

        services.transition("api", ServiceState.ACTIVE);

        if (services.find("api").orElseThrow().state()
                != ServiceState.ACTIVE) {
            throw new AssertionError("Service transition failed.");
        }

        PermissionSetTest();

        System.out.println("All Java 17 tests passed.");
    }

    static void PermissionSetTest() {
        Set<PosixFilePermission> permissions = EnumSet.of(
            PosixFilePermission.OWNER_READ,
            PosixFilePermission.OWNER_WRITE
        );

        FileSecurity file = new FileSecurity(
            Paths.get("/tmp/example"),
            1000,
            1000,
            permissions
        );

        Principal owner = new Principal(
            1000,
            1000,
            Set.of(),
            false
        );

        if (!new PermissionService().allowed(
                owner,
                file,
                PermissionAction.WRITE
        )) {
            throw new AssertionError("Permission test failed.");
        }
    }

    // ---------------------------------------------------------------
    // Entry point
    // ---------------------------------------------------------------

    public static void main(String[] args) {
        if (!System.getProperty("os.name").toLowerCase()
                .contains("linux")) {
            System.err.println("This program requires Linux.");
            System.exit(2);
        }

        try {
            if (args.length > 0 && args[0].equals("test")) {
                runTests();
            } else {
                runDemo();
            }
        } catch (Exception e) {
            System.err.println(
                "Operational failure: " + e.getMessage()
            );

            System.exit(1);
        }
    }
}
