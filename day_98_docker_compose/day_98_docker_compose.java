import java.time.Instant;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Deque;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.stream.Collectors;

/*
 * Enterprise Docker Compose Governance and Deployment Model
 *
 * Java 17
 *
 * Features:
 * - Immutable domain records
 * - Service configuration validation
 * - Dependency management
 * - Deployment profiles
 * - Health-check policies
 * - Environment resolution
 * - Lifecycle state transitions
 * - Deployment evaluation
 * - Failure handling
 * - Audit events
 *
 * Compile:
 * javac ComposeEnterprise.java
 *
 * Run:
 * java ComposeEnterprise
 */

public class ComposeEnterprise {

    enum ServiceState {
        CREATED,
        STARTING,
        RUNNING,
        HEALTHY,
        UNHEALTHY,
        FAILED,
        STOPPING,
        STOPPED
    }

    enum DependencyCondition {
        SERVICE_STARTED,
        SERVICE_HEALTHY,
        SERVICE_COMPLETED_SUCCESSFULLY
    }

    enum RestartPolicy {
        NO,
        ALWAYS,
        ON_FAILURE,
        UNLESS_STOPPED
    }

    enum DeploymentState {
        READY,
        BLOCKED,
        FAILED
    }

    enum EventType {
        VALIDATED,
        STARTING,
        STARTED,
        HEALTHY,
        FAILED,
        RESTART_REQUIRED,
        STOPPING,
        STOPPED,
        DEPLOYMENT_COMPLETED,
        DEPLOYMENT_ROLLED_BACK
    }

    static class DeploymentException extends RuntimeException {
        DeploymentException(String message) {
            super(message);
        }
    }

    static class ConfigurationException extends DeploymentException {
        ConfigurationException(String message) {
            super(message);
        }
    }

    static class DependencyException extends DeploymentException {
        DependencyException(String message) {
            super(message);
        }
    }

    record Dependency(
        String serviceName,
        DependencyCondition condition
    ) {
        Dependency {
            if (serviceName == null || serviceName.isBlank()) {
                throw new ConfigurationException(
                    "Dependency service name is required"
                );
            }

            Objects.requireNonNull(condition);
        }
    }

    record PortMapping(int hostPort, int containerPort) {
        PortMapping {
            validatePort(hostPort);
            validatePort(containerPort);
        }

        private static void validatePort(int port) {
            if (port < 1 || port > 65535) {
                throw new ConfigurationException(
                    "Port must be between 1 and 65535"
                );
            }
        }
    }

    record HealthCheckPolicy(
        String command,
        int intervalSeconds,
        int timeoutSeconds,
        int retries,
        int startPeriodSeconds
    ) {
        HealthCheckPolicy {
            if (command == null || command.isBlank()) {
                throw new ConfigurationException(
                    "Health-check command is required"
                );
            }

            if (intervalSeconds <= 0 ||
                timeoutSeconds <= 0 ||
                retries <= 0 ||
                startPeriodSeconds < 0) {
                throw new ConfigurationException(
                    "Invalid health-check configuration"
                );
            }
        }
    }

    record ServiceConfiguration(
        String name,
        String image,
        List<Dependency> dependencies,
        Map<String, String> environment,
        List<PortMapping> ports,
        Set<String> profiles,
        HealthCheckPolicy healthCheck,
        RestartPolicy restartPolicy,
        String command
    ) {
        ServiceConfiguration {
            if (name == null ||
                !name.matches("[A-Za-z0-9_-]+")) {
                throw new ConfigurationException(
                    "Invalid service name"
                );
            }

            if (image == null || image.isBlank()) {
                throw new ConfigurationException(
                    "Image is required for " + name
                );
            }

            dependencies = List.copyOf(
                dependencies == null ? List.of() : dependencies
            );

            environment = Collections.unmodifiableMap(
                new LinkedHashMap<>(
                    environment == null ? Map.of() : environment
                )
            );

            ports = List.copyOf(
                ports == null ? List.of() : ports
            );

            profiles = Set.copyOf(
                profiles == null ? Set.of() : profiles
            );

            Objects.requireNonNull(restartPolicy);

            for (String key : environment.keySet()) {
                if (!key.matches("[A-Za-z_][A-Za-z0-9_]*")) {
                    throw new ConfigurationException(
                        "Invalid environment variable: " + key
                    );
                }
            }
        }
    }

    record AuditEvent(
        long sequence,
        Instant timestamp,
        EventType type,
        String service,
        String message
    ) {}

    record EvaluationResult(
        DeploymentState state,
        List<String> reasons,
        List<String> startupOrder
    ) {
        EvaluationResult {
            reasons = List.copyOf(reasons);
            startupOrder = List.copyOf(startupOrder);
        }
    }

    static class RuntimeService {
        private final ServiceConfiguration configuration;
        private ServiceState state = ServiceState.CREATED;
        private String failureReason;
        private int failureCount;

        RuntimeService(ServiceConfiguration configuration) {
            this.configuration = configuration;
        }

        ServiceConfiguration configuration() {
            return configuration;
        }

        ServiceState state() {
            return state;
        }

        void transition(ServiceState next) {
            boolean allowed = switch (state) {
                case CREATED ->
                    next == ServiceState.STARTING ||
                    next == ServiceState.STOPPED;

                case STARTING ->
                    next == ServiceState.RUNNING ||
                    next == ServiceState.FAILED;

                case RUNNING ->
                    next == ServiceState.HEALTHY ||
                    next == ServiceState.UNHEALTHY ||
                    next == ServiceState.FAILED ||
                    next == ServiceState.STOPPING;

                case HEALTHY ->
                    next == ServiceState.UNHEALTHY ||
                    next == ServiceState.FAILED ||
                    next == ServiceState.STOPPING;

                case UNHEALTHY ->
                    next == ServiceState.HEALTHY ||
                    next == ServiceState.FAILED ||
                    next == ServiceState.STOPPING;

                case FAILED ->
                    next == ServiceState.STARTING ||
                    next == ServiceState.STOPPING ||
                    next == ServiceState.STOPPED;

                case STOPPING ->
                    next == ServiceState.STOPPED;

                case STOPPED ->
                    next == ServiceState.STARTING;
            };

            if (!allowed) {
                throw new DeploymentException(
                    "Invalid transition for " +
                    configuration.name() + ": " +
                    state + " -> " + next
                );
            }

            state = next;
        }

        void fail(String reason) {
            transition(ServiceState.FAILED);
            failureReason = reason;
            failureCount++;
        }

        String failureReason() {
            return failureReason;
        }

        int failureCount() {
            return failureCount;
        }
    }

    interface HealthProbe {
        boolean check(
            ServiceConfiguration configuration
        );
    }

    static class SimulatedHealthProbe implements HealthProbe {
        @Override
        public boolean check(ServiceConfiguration configuration) {
            // A real implementation would execute a health probe
            // inside the container or query the Docker Engine API.
            return configuration.healthCheck() != null;
        }
    }

    static class EnvironmentService {

        private static final java.util.regex.Pattern VARIABLE =
            java.util.regex.Pattern.compile(
                "\\$\\{([A-Za-z_][A-Za-z0-9_]*)(?::([-?])(.*?))?}"
            );

        Map<String, String> resolve(
            Map<String, String> values,
            Map<String, String> external
        ) {
            Map<String, String> available = new HashMap<>(external);
            available.putAll(values);

            Map<String, String> result = new LinkedHashMap<>();

            for (var entry : values.entrySet()) {
                java.util.regex.Matcher matcher =
                    VARIABLE.matcher(entry.getValue());

                StringBuffer output = new StringBuffer();

                while (matcher.find()) {
                    String key = matcher.group(1);
                    String operator = matcher.group(2);
                    String argument = matcher.group(3);

                    String value = available.get(key);

                    if (value != null && !value.isEmpty()) {
                        matcher.appendReplacement(
                            output,
                            java.util.regex.Matcher.quoteReplacement(value)
                        );
                    } else if ("-".equals(operator)) {
                        matcher.appendReplacement(
                            output,
                            java.util.regex.Matcher.quoteReplacement(
                                argument == null ? "" : argument
                            )
                        );
                    } else if ("?".equals(operator)) {
                        throw new ConfigurationException(
                            argument == null
                                ? "Required variable missing: " + key
                                : argument
                        );
                    } else {
                        throw new ConfigurationException(
                            "Undefined environment variable: " + key
                        );
                    }
                }

                matcher.appendTail(output);
                result.put(entry.getKey(), output.toString());
            }

            return Collections.unmodifiableMap(result);
        }
    }

    static class ComposeDeploymentService {

        private final String projectName;
        private final Map<String, RuntimeService> services =
            new LinkedHashMap<>();

        private final List<AuditEvent> auditLog = new ArrayList<>();
        private final HealthProbe healthProbe;
        private long sequence;

        ComposeDeploymentService(
            String projectName,
            HealthProbe healthProbe
        ) {
            if (projectName == null || projectName.isBlank()) {
                throw new ConfigurationException(
                    "Project name is required"
                );
            }

            this.projectName = projectName;
            this.healthProbe = Objects.requireNonNull(healthProbe);
        }

        void register(ServiceConfiguration configuration) {
            if (services.containsKey(configuration.name())) {
                throw new ConfigurationException(
                    "Duplicate service: " + configuration.name()
                );
            }

            services.put(
                configuration.name(),
                new RuntimeService(configuration)
            );
        }

        private void audit(
            EventType type,
            String service,
            String message
        ) {
            auditLog.add(new AuditEvent(
                ++sequence,
                Instant.now(),
                type,
                service,
                message
            ));
        }

        void validate() {
            if (services.isEmpty()) {
                throw new ConfigurationException(
                    "Project contains no services"
                );
            }

            Set<Integer> hostPorts = new HashSet<>();

            for (RuntimeService runtime : services.values()) {
                ServiceConfiguration configuration =
                    runtime.configuration();

                for (PortMapping mapping : configuration.ports()) {
                    if (!hostPorts.add(mapping.hostPort())) {
                        throw new ConfigurationException(
                            "Host port collision: " + mapping.hostPort()
                        );
                    }
                }

                for (Dependency dependency :
                    configuration.dependencies()) {

                    if (!services.containsKey(dependency.serviceName())) {
                        throw new DependencyException(
                            configuration.name() +
                            " depends on missing service " +
                            dependency.serviceName()
                        );
                    }

                    if (configuration.name().equals(
                        dependency.serviceName()
                    )) {
                        throw new DependencyException(
                            "Self-dependency is not permitted"
                        );
                    }
                }
            }

            topologicalOrder(Set.of());

            audit(
                EventType.VALIDATED,
                projectName,
                "Project configuration validated"
            );
        }

        List<String> topologicalOrder(Set<String> enabledProfiles) {
            Map<String, Integer> indegree = new LinkedHashMap<>();
            Map<String, List<String>> graph = new HashMap<>();

            for (RuntimeService runtime : services.values()) {
                ServiceConfiguration configuration =
                    runtime.configuration();

                boolean active =
                    configuration.profiles().isEmpty() ||
                    configuration.profiles().stream()
                        .anyMatch(enabledProfiles::contains);

                if (active) {
                    indegree.put(configuration.name(), 0);
                    graph.put(configuration.name(), new ArrayList<>());
                }
            }

            for (String name : indegree.keySet()) {
                ServiceConfiguration configuration =
                    services.get(name).configuration();

                for (Dependency dependency :
                    configuration.dependencies()) {

                    if (!indegree.containsKey(dependency.serviceName())) {
                        throw new DependencyException(
                            name + " requires inactive service " +
                            dependency.serviceName()
                        );
                    }

                    graph.get(dependency.serviceName()).add(name);

                    indegree.put(
                        name,
                        indegree.get(name) + 1
                    );
                }
            }

            Deque<String> queue = new ArrayDeque<>();

            indegree.forEach((name, degree) -> {
                if (degree == 0) {
                    queue.addLast(name);
                }
            });

            List<String> order = new ArrayList<>();

            while (!queue.isEmpty()) {
                String current = queue.removeFirst();
                order.add(current);

                for (String dependent : graph.get(current)) {
                    int next = indegree.get(dependent) - 1;
                    indegree.put(dependent, next);

                    if (next == 0) {
                        queue.addLast(dependent);
                    }
                }
            }

            if (order.size() != indegree.size()) {
                throw new DependencyException(
                    "Circular service dependency detected"
                );
            }

            return order;
        }

        private boolean dependencySatisfied(Dependency dependency) {
            RuntimeService parent =
                services.get(dependency.serviceName());

            return switch (dependency.condition()) {
                case SERVICE_STARTED ->
                    parent.state() == ServiceState.STARTING ||
                    parent.state() == ServiceState.RUNNING ||
                    parent.state() == ServiceState.HEALTHY;

                case SERVICE_HEALTHY ->
                    parent.state() == ServiceState.HEALTHY;

                case SERVICE_COMPLETED_SUCCESSFULLY ->
                    parent.state() == ServiceState.STOPPED;
            };
        }

        EvaluationResult evaluate(Set<String> profiles) {
            try {
                validate();

                List<String> order = topologicalOrder(profiles);
                List<String> reasons = new ArrayList<>();

                for (String name : order) {
                    ServiceState state = services.get(name).state();

                    if (state == ServiceState.FAILED ||
                        state == ServiceState.UNHEALTHY) {
                        reasons.add(name + " is not ready");
                    }
                }

                return new EvaluationResult(
                    reasons.isEmpty()
                        ? DeploymentState.READY
                        : DeploymentState.BLOCKED,
                    reasons,
                    order
                );

            } catch (DeploymentException error) {
                return new EvaluationResult(
                    DeploymentState.FAILED,
                    List.of(error.getMessage()),
                    List.of()
                );
            }
        }

        void deploy(Set<String> profiles) {
            validate();

            List<String> order = topologicalOrder(profiles);
            List<String> started = new ArrayList<>();

            System.out.println(
                "\nDeploying enterprise project: " + projectName
            );

            try {
                for (String name : order) {
                    RuntimeService runtime = services.get(name);
                    ServiceConfiguration configuration =
                        runtime.configuration();

                    for (Dependency dependency :
                        configuration.dependencies()) {

                        if (!dependencySatisfied(dependency)) {
                            throw new DependencyException(
                                name + " dependency not satisfied: " +
                                dependency.serviceName()
                            );
                        }
                    }

                    runtime.transition(ServiceState.STARTING);

                    audit(
                        EventType.STARTING,
                        name,
                        configuration.image()
                    );

                    System.out.println(
                        "STARTING " + name + " " +
                        configuration.image()
                    );

                    runtime.transition(ServiceState.RUNNING);
                    started.add(name);

                    audit(
                        EventType.STARTED,
                        name,
                        "Container process started"
                    );

                    if (configuration.healthCheck() != null) {
                        if (!healthProbe.check(configuration)) {
                            runtime.transition(ServiceState.UNHEALTHY);

                            throw new DeploymentException(
                                "Health check failed: " + name
                            );
                        }

                        runtime.transition(ServiceState.HEALTHY);

                        audit(
                            EventType.HEALTHY,
                            name,
                            "Health check passed"
                        );
                    }
                }

                audit(
                    EventType.DEPLOYMENT_COMPLETED,
                    projectName,
                    "All selected services deployed"
                );

            } catch (RuntimeException error) {
                Collections.reverse(started);

                for (String name : started) {
                    RuntimeService runtime = services.get(name);

                    if (runtime.state() == ServiceState.RUNNING ||
                        runtime.state() == ServiceState.HEALTHY) {
                        runtime.transition(ServiceState.STOPPING);
                        runtime.transition(ServiceState.STOPPED);
                    }
                }

                audit(
                    EventType.DEPLOYMENT_ROLLED_BACK,
                    projectName,
                    error.getMessage()
                );

                throw error;
            }
        }

        void recordFailure(String serviceName, String reason) {
            RuntimeService runtime = services.get(serviceName);

            if (runtime == null) {
                throw new ConfigurationException(
                    "Unknown service: " + serviceName
                );
            }

            runtime.fail(reason);

            audit(EventType.FAILED, serviceName, reason);

            RestartPolicy policy =
                runtime.configuration().restartPolicy();

            boolean restart = switch (policy) {
                case NO -> false;
                case ALWAYS, ON_FAILURE, UNLESS_STOPPED -> true;
            };

            if (restart) {
                audit(
                    EventType.RESTART_REQUIRED,
                    serviceName,
                    "Restart policy: " + policy
                );
            }

            System.out.println(
                "Failure recorded for " + serviceName +
                "; restart required: " + restart
            );
        }

        void shutdown(Set<String> profiles) {
            List<String> order = topologicalOrder(profiles);
            Collections.reverse(order);

            for (String name : order) {
                RuntimeService runtime = services.get(name);

                if (runtime.state() == ServiceState.RUNNING ||
                    runtime.state() == ServiceState.HEALTHY ||
                    runtime.state() == ServiceState.UNHEALTHY ||
                    runtime.state() == ServiceState.FAILED) {

                    runtime.transition(ServiceState.STOPPING);

                    audit(
                        EventType.STOPPING,
                        name,
                        "Graceful shutdown initiated"
                    );

                    runtime.transition(ServiceState.STOPPED);

                    audit(
                        EventType.STOPPED,
                        name,
                        "Service stopped"
                    );
                }
            }
        }

        void report() {
            System.out.println("\n========== SERVICE REPORT ==========");

            for (RuntimeService runtime : services.values()) {
                ServiceConfiguration configuration =
                    runtime.configuration();

                System.out.println(
                    configuration.name() +
                    " | image=" + configuration.image() +
                    " | state=" + runtime.state() +
                    " | restart=" + configuration.restartPolicy()
                );

                if (runtime.failureReason() != null) {
                    System.out.println(
                        "Failure: " + runtime.failureReason()
                    );
                }
            }

            System.out.println("\n========== AUDIT EVENTS ==========");

            for (AuditEvent event : auditLog) {
                System.out.println(
                    event.sequence() + " | " +
                    event.timestamp() + " | " +
                    event.type() + " | " +
                    event.service() + " | " +
                    event.message()
                );
            }
        }
    }

    static ServiceConfiguration service(
        String name,
        String image,
        List<Dependency> dependencies,
        List<PortMapping> ports,
        HealthCheckPolicy healthCheck,
        RestartPolicy restart,
        Set<String> profiles
    ) {
        return new ServiceConfiguration(
            name,
            image,
            dependencies,
            Map.of(),
            ports,
            profiles,
            healthCheck,
            restart,
            null
        );
    }

    static void runTests() {
        HealthCheckPolicy health = new HealthCheckPolicy(
            "pg_isready",
            5,
            3,
            5,
            10
        );

        ComposeDeploymentService test =
            new ComposeDeploymentService(
                "test-project",
                new SimulatedHealthProbe()
            );

        test.register(service(
            "database",
            "postgres:18",
            List.of(),
            List.of(),
            health,
            RestartPolicy.UNLESS_STOPPED,
            Set.of()
        ));

        test.register(service(
            "api",
            "application-api:1.0",
            List.of(
                new Dependency(
                    "database",
                    DependencyCondition.SERVICE_HEALTHY
                )
            ),
            List.of(),
            null,
            RestartPolicy.ON_FAILURE,
            Set.of()
        ));

        List<String> order = test.topologicalOrder(Set.of());

        if (!order.equals(List.of("database", "api"))) {
            throw new AssertionError("Dependency ordering failed");
        }

        EnvironmentService environment = new EnvironmentService();

        Map<String, String> resolved = environment.resolve(
            Map.of("APP_ENV", "${MISSING:-development}"),
            Map.of()
        );

        if (!"development".equals(resolved.get("APP_ENV"))) {
            throw new AssertionError("Environment test failed");
        }

        boolean cycleDetected = false;

        try {
            ComposeDeploymentService cyclic =
                new ComposeDeploymentService(
                    "cycle",
                    new SimulatedHealthProbe()
                );

            cyclic.register(service(
                "a", "image-a",
                List.of(new Dependency(
                    "b", DependencyCondition.SERVICE_STARTED
                )),
                List.of(), null, RestartPolicy.NO, Set.of()
            ));

            cyclic.register(service(
                "b", "image-b",
                List.of(new Dependency(
                    "a", DependencyCondition.SERVICE_STARTED
                )),
                List.of(), null, RestartPolicy.NO, Set.of()
            ));

            cyclic.validate();

        } catch (DependencyException error) {
            cycleDetected = true;
        }

        if (!cycleDetected) {
            throw new AssertionError("Cycle detection failed");
        }

        System.out.println("All Java assertions passed.");
    }

    public static void main(String[] args) {
        try {
            runTests();

            HealthCheckPolicy postgresHealth =
                new HealthCheckPolicy(
                    "pg_isready",
                    5,
                    3,
                    5,
                    10
                );

            HealthCheckPolicy redisHealth =
                new HealthCheckPolicy(
                    "redis-cli ping",
                    5,
                    2,
                    3,
                    5
                );

            HealthCheckPolicy apiHealth =
                new HealthCheckPolicy(
                    "HTTP GET /health",
                    10,
                    5,
                    3,
                    15
                );

            ComposeDeploymentService deployment =
                new ComposeDeploymentService(
                    "enterprise-platform",
                    new SimulatedHealthProbe()
                );

            deployment.register(service(
                "database",
                "postgres:18",
                List.of(),
                List.of(new PortMapping(5432, 5432)),
                postgresHealth,
                RestartPolicy.UNLESS_STOPPED,
                Set.of()
            ));

            deployment.register(service(
                "cache",
                "redis:8",
                List.of(),
                List.of(),
                redisHealth,
                RestartPolicy.ALWAYS,
                Set.of()
            ));

            deployment.register(service(
                "api",
                "enterprise-api:1.0",
                List.of(
                    new Dependency(
                        "database",
                        DependencyCondition.SERVICE_HEALTHY
                    ),
                    new Dependency(
                        "cache",
                        DependencyCondition.SERVICE_HEALTHY
                    )
                ),
                List.of(new PortMapping(8000, 8000)),
                apiHealth,
                RestartPolicy.ON_FAILURE,
                Set.of()
            ));

            deployment.register(service(
                "web",
                "nginx:alpine",
                List.of(
                    new Dependency(
                        "api",
                        DependencyCondition.SERVICE_HEALTHY
                    )
                ),
                List.of(new PortMapping(8080, 80)),
                null,
                RestartPolicy.UNLESS_STOPPED,
                Set.of()
            ));

            deployment.register(service(
                "worker",
                "enterprise-worker:1.0",
                List.of(
                    new Dependency(
                        "database",
                        DependencyCondition.SERVICE_HEALTHY
                    ),
                    new Dependency(
                        "cache",
                        DependencyCondition.SERVICE_HEALTHY
                    )
                ),
                List.of(),
                null,
                RestartPolicy.ON_FAILURE,
                Set.of("background")
            ));

            Set<String> profiles = Set.of("background");

            EvaluationResult evaluation =
                deployment.evaluate(profiles);

            System.out.println(
                "\nDeployment evaluation: " + evaluation.state()
            );

            evaluation.reasons().forEach(System.out::println);

            if (evaluation.state() != DeploymentState.READY) {
                throw new DeploymentException(
                    "Deployment is not eligible"
                );
            }

            deployment.deploy(profiles);

            deployment.recordFailure(
                "api",
                "Simulated application process failure"
            );

            deployment.report();
            deployment.shutdown(profiles);

            System.out.println("\nEnterprise deployment simulation completed.");

        } catch (DeploymentException error) {
            System.err.println(
                "DEPLOYMENT ERROR: " + error.getMessage()
            );

            System.exitCode = 1;
        } catch (AssertionError error) {
            System.err.println("TEST ERROR: " + error.getMessage());
            System.exitCode = 1;
        }
    }
}
