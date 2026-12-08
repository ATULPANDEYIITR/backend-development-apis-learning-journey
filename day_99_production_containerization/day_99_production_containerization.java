import java.time.Instant;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.stream.Collectors;

public class ProductionContainerization {

    enum StageType {
        BUILD,
        TEST,
        RUNTIME
    }

    enum DeploymentState {
        CREATED,
        VALIDATED,
        BUILT,
        DEPLOYING,
        RUNNING,
        FAILED,
        STOPPED
    }

    enum HealthStatus {
        STARTING,
        HEALTHY,
        UNHEALTHY
    }

    static class ContainerException extends RuntimeException {
        ContainerException(String message) {
            super(message);
        }
    }

    record BuildStage(
        String name,
        String baseImage,
        StageType type,
        Set<String> packages,
        Set<String> artifacts
    ) {
        BuildStage {
            Objects.requireNonNull(name);
            Objects.requireNonNull(baseImage);
            Objects.requireNonNull(type);

            if (name.isBlank() || baseImage.isBlank()) {
                throw new ContainerException(
                    "Stage name and base image are required."
                );
            }

            packages = Set.copyOf(packages);
            artifacts = Set.copyOf(artifacts);
        }
    }

    record ContainerImage(
        String name,
        String version,
        List<BuildStage> stages,
        String runtimeUser,
        int port,
        double sizeMB,
        String healthPath,
        Map<String, String> labels
    ) {
        ContainerImage {
            Objects.requireNonNull(name);
            Objects.requireNonNull(version);
            Objects.requireNonNull(stages);
            Objects.requireNonNull(runtimeUser);
            Objects.requireNonNull(healthPath);

            stages = List.copyOf(stages);
            labels = Map.copyOf(labels);

            if (name.isBlank() || version.isBlank()) {
                throw new ContainerException(
                    "Image name and version are required."
                );
            }
        }

        String reference() {
            return name + ":" + version;
        }
    }

    record ValidationReport(
        boolean accepted,
        List<String> errors,
        List<String> warnings
    ) {
        ValidationReport {
            errors = List.copyOf(errors);
            warnings = List.copyOf(warnings);
        }
    }

    record HealthResult(
        HealthStatus status,
        int consecutiveFailures,
        double latencyMs,
        Instant checkedAt
    ) {}

    record DeploymentRecord(
        String id,
        String imageReference,
        DeploymentState state,
        Instant createdAt,
        String digest
    ) {}


    interface DeploymentPolicy {
        ValidationReport evaluate(ContainerImage image);
    }


    static final class ProductionPolicy implements DeploymentPolicy {

        private final double maximumSizeMB;
        private final boolean requireNonRoot;
        private final boolean requireMultiStage;

        private final Set<String> forbiddenPackages = Set.of(
            "gcc",
            "g++",
            "make",
            "git"
        );

        ProductionPolicy(
            double maximumSizeMB,
            boolean requireNonRoot,
            boolean requireMultiStage
        ) {
            if (maximumSizeMB <= 0) {
                throw new IllegalArgumentException(
                    "Maximum image size must be positive."
                );
            }

            this.maximumSizeMB = maximumSizeMB;
            this.requireNonRoot = requireNonRoot;
            this.requireMultiStage = requireMultiStage;
        }

        @Override
        public ValidationReport evaluate(ContainerImage image) {
            List<String> errors = new ArrayList<>();
            List<String> warnings = new ArrayList<>();

            if (!image.name().matches(
                "[a-z0-9][a-z0-9._-]*"
            )) {
                errors.add("Invalid image name.");
            }

            if (requireNonRoot &&
                Set.of("root", "0", "").contains(
                    image.runtimeUser()
                )) {
                errors.add("Root execution is prohibited.");
            }

            if (image.port() < 1 || image.port() > 65535) {
                errors.add("Invalid exposed port.");
            }

            if (image.sizeMB() <= 0 ||
                !Double.isFinite(image.sizeMB())) {
                errors.add("Invalid image size.");
            } else if (image.sizeMB() > maximumSizeMB) {
                errors.add("Image exceeds the size limit.");
            }

            if (image.healthPath().isBlank() ||
                !image.healthPath().startsWith("/")) {
                errors.add("Invalid health endpoint.");
            }

            if (requireMultiStage && image.stages().size() < 2) {
                errors.add("Multi-stage build is required.");
            }

            Set<String> stageNames = new HashSet<>();

            boolean buildExists = false;
            boolean runtimeExists = false;

            for (BuildStage stage : image.stages()) {
                if (!stageNames.add(stage.name())) {
                    errors.add(
                        "Duplicate stage: " + stage.name()
                    );
                }

                if (stage.type() == StageType.BUILD) {
                    buildExists = true;
                }

                if (stage.type() == StageType.RUNTIME) {
                    runtimeExists = true;

                    Set<String> forbidden = stage.packages()
                        .stream()
                        .filter(forbiddenPackages::contains)
                        .collect(Collectors.toSet());

                    if (!forbidden.isEmpty()) {
                        errors.add(
                            "Build tools found in runtime: " +
                            forbidden
                        );
                    }
                }
            }

            if (!buildExists) {
                errors.add("Builder stage is missing.");
            }

            if (!runtimeExists) {
                errors.add("Runtime stage is missing.");
            }

            return new ValidationReport(
                errors.isEmpty(),
                errors,
                warnings
            );
        }
    }


    static final class ImageOptimizer {

        static double estimate(
            double baseSizeMB,
            Map<String, Double> dependencies,
            Set<String> removable
        ) {
            if (!Double.isFinite(baseSizeMB) ||
                baseSizeMB <= 0) {
                throw new IllegalArgumentException(
                    "Invalid base image size."
                );
            }

            double result = baseSizeMB;

            for (var dependency : dependencies.entrySet()) {
                double size = dependency.getValue();

                if (!Double.isFinite(size) || size < 0) {
                    throw new IllegalArgumentException(
                        "Invalid package size."
                    );
                }

                if (!removable.contains(dependency.getKey())) {
                    result += size;
                }
            }

            return Math.max(0.1, result);
        }
    }


    static final class HealthMonitor {

        private final int failureThreshold;
        private final double timeoutMs;
        private final AtomicInteger failures =
            new AtomicInteger(0);

        HealthMonitor(int failureThreshold, double timeoutMs) {
            if (failureThreshold < 1 || timeoutMs <= 0) {
                throw new IllegalArgumentException(
                    "Invalid health monitor configuration."
                );
            }

            this.failureThreshold = failureThreshold;
            this.timeoutMs = timeoutMs;
        }

        HealthResult check(
            boolean available,
            double latencyMs
        ) {
            if (!Double.isFinite(latencyMs) ||
                latencyMs < 0) {
                throw new IllegalArgumentException(
                    "Invalid response latency."
                );
            }

            HealthStatus status;

            if (available && latencyMs <= timeoutMs) {
                failures.set(0);
                status = HealthStatus.HEALTHY;
            } else {
                int count = failures.incrementAndGet();

                status = count >= failureThreshold
                    ? HealthStatus.UNHEALTHY
                    : HealthStatus.STARTING;
            }

            return new HealthResult(
                status,
                failures.get(),
                latencyMs,
                Instant.now()
            );
        }
    }


    static final class DeploymentService {

        private final DeploymentPolicy policy;

        private final ConcurrentHashMap<String, DeploymentRecord>
            deployments = new ConcurrentHashMap<>();

        private final ConcurrentHashMap<String, Object>
            deploymentLocks = new ConcurrentHashMap<>();

        DeploymentService(DeploymentPolicy policy) {
            this.policy = Objects.requireNonNull(policy);
        }

        private DeploymentRecord transition(
            DeploymentRecord current,
            DeploymentState next
        ) {
            boolean allowed = switch (current.state()) {
                case CREATED ->
                    next == DeploymentState.VALIDATED ||
                    next == DeploymentState.FAILED;

                case VALIDATED ->
                    next == DeploymentState.BUILT ||
                    next == DeploymentState.FAILED;

                case BUILT ->
                    next == DeploymentState.DEPLOYING ||
                    next == DeploymentState.FAILED;

                case DEPLOYING ->
                    next == DeploymentState.RUNNING ||
                    next == DeploymentState.FAILED;

                case RUNNING ->
                    next == DeploymentState.STOPPED ||
                    next == DeploymentState.FAILED;

                case FAILED ->
                    next == DeploymentState.STOPPED;

                case STOPPED -> false;
            };

            if (!allowed) {
                throw new ContainerException(
                    "Invalid deployment state transition: " +
                    current.state() + " -> " + next
                );
            }

            DeploymentRecord updated = new DeploymentRecord(
                current.id(),
                current.imageReference(),
                next,
                current.createdAt(),
                current.digest()
            );

            deployments.put(current.id(), updated);

            return updated;
        }

        private String calculateDigest(ContainerImage image) {
            try {
                var digest = java.security.MessageDigest
                    .getInstance("SHA-256");

                byte[] bytes = digest.digest(
                    (image.reference() + "|" +
                     image.runtimeUser() + "|" +
                     image.sizeMB() + "|" +
                     image.stages())
                        .getBytes(
                            java.nio.charset.StandardCharsets.UTF_8
                        )
                );

                return java.util.HexFormat.of().formatHex(bytes);

            } catch (java.security.NoSuchAlgorithmException ex) {
                throw new ContainerException(
                    "SHA-256 is unavailable."
                );
            }
        }

        DeploymentRecord deploy(
            ContainerImage image,
            boolean applicationAvailable,
            double latencyMs
        ) {
            String id = UUID.randomUUID().toString();

            DeploymentRecord record = new DeploymentRecord(
                id,
                image.reference(),
                DeploymentState.CREATED,
                Instant.now(),
                ""
            );

            deployments.put(id, record);
            deploymentLocks.put(id, new Object());

            synchronized (deploymentLocks.get(id)) {
                try {
                    ValidationReport validation =
                        policy.evaluate(image);

                    if (!validation.accepted()) {
                        throw new ContainerException(
                            String.join("; ", validation.errors())
                        );
                    }

                    record = transition(
                        record,
                        DeploymentState.VALIDATED
                    );

                    String digest = calculateDigest(image);

                    record = new DeploymentRecord(
                        record.id(),
                        record.imageReference(),
                        record.state(),
                        record.createdAt(),
                        digest
                    );

                    deployments.put(id, record);

                    record = transition(
                        record,
                        DeploymentState.BUILT
                    );

                    record = transition(
                        record,
                        DeploymentState.DEPLOYING
                    );

                    HealthMonitor monitor =
                        new HealthMonitor(3, 1000);

                    HealthResult health = monitor.check(
                        applicationAvailable,
                        latencyMs
                    );

                    if (health.status() != HealthStatus.HEALTHY) {
                        throw new ContainerException(
                            "Initial health check failed: " +
                            health.status()
                        );
                    }

                    record = transition(
                        record,
                        DeploymentState.RUNNING
                    );

                    System.out.println(
                        "Deployment accepted: " + id
                    );

                    return record;

                } catch (RuntimeException exception) {
                    DeploymentRecord current =
                        deployments.get(id);

                    if (current.state() != DeploymentState.FAILED &&
                        current.state() != DeploymentState.STOPPED) {
                        transition(
                            current,
                            DeploymentState.FAILED
                        );
                    }

                    throw exception;
                }
            }
        }

        DeploymentRecord find(String id) {
            DeploymentRecord record = deployments.get(id);

            if (record == null) {
                throw new ContainerException(
                    "Deployment does not exist."
                );
            }

            return record;
        }

        DeploymentRecord stop(String id) {
            Object lock = deploymentLocks.get(id);

            if (lock == null) {
                throw new ContainerException(
                    "Deployment does not exist."
                );
            }

            synchronized (lock) {
                return transition(
                    find(id),
                    DeploymentState.STOPPED
                );
            }
        }
    }


    static ContainerImage sampleImage() {
        BuildStage builder = new BuildStage(
            "builder",
            "maven:3.9-eclipse-temurin-17",
            StageType.BUILD,
            Set.of("maven", "jdk", "gcc"),
            Set.of("application.jar")
        );

        BuildStage runtime = new BuildStage(
            "runtime",
            "eclipse-temurin:17-jre",
            StageType.RUNTIME,
            Set.of("jre", "ca-certificates"),
            Set.of("application.jar")
        );

        return new ContainerImage(
            "customer-service",
            "1.0.0",
            List.of(builder, runtime),
            "10001",
            8080,
            135,
            "/health",
            Map.of(
                "environment", "production",
                "team", "platform"
            )
        );
    }


    static void runTests() {
        ContainerImage image = sampleImage();

        ProductionPolicy policy = new ProductionPolicy(
            200,
            true,
            true
        );

        if (!policy.evaluate(image).accepted()) {
            throw new AssertionError(
                "Valid image was rejected."
            );
        }

        double optimized = ImageOptimizer.estimate(
            100,
            Map.of(
                "runtime", 20.0,
                "compiler", 40.0,
                "git", 10.0
            ),
            Set.of("compiler", "git")
        );

        if (optimized != 120.0) {
            throw new AssertionError(
                "Image optimization failed."
            );
        }

        HealthMonitor monitor = new HealthMonitor(2, 1000);

        if (monitor.check(true, 100).status() !=
            HealthStatus.HEALTHY) {
            throw new AssertionError("Health test failed.");
        }

        monitor.check(false, 1500);

        if (monitor.check(false, 1500).status() !=
            HealthStatus.UNHEALTHY) {
            throw new AssertionError("Failure threshold failed.");
        }

        ContainerImage insecure = new ContainerImage(
            image.name(),
            image.version(),
            image.stages(),
            "root",
            image.port(),
            image.sizeMB(),
            image.healthPath(),
            image.labels()
        );

        if (policy.evaluate(insecure).accepted()) {
            throw new AssertionError(
                "Root execution was incorrectly accepted."
            );
        }

        System.out.println("All tests passed.");
    }


    public static void main(String[] args) {
        try {
            runTests();

            ContainerImage image = sampleImage();

            DeploymentPolicy policy = new ProductionPolicy(
                200,
                true,
                true
            );

            DeploymentService service =
                new DeploymentService(policy);

            System.out.println("\nIMAGE CONFIGURATION");
            System.out.println("Reference: " + image.reference());
            System.out.println("Size: " + image.sizeMB() + " MB");
            System.out.println("Runtime user: " + image.runtimeUser());

            System.out.println("\nBUILD STAGES");

            image.stages().forEach(stage ->
                System.out.println(
                    stage.name() + " | " +
                    stage.type() + " | " +
                    stage.baseImage()
                )
            );

            System.out.println("\nDEPLOYMENT");

            DeploymentRecord deployment = service.deploy(
                image,
                true,
                120
            );

            System.out.println(deployment);

            System.out.println("\nDEPLOYMENT STATUS");
            System.out.println(service.find(deployment.id()).state());

        } catch (Exception exception) {
            System.err.println(
                "Application failed: " + exception.getMessage()
            );

            System.exit(1);
        }
    }
}
