import java.util.ArrayList;
import java.util.List;

/**
 * Kubernetes Advanced Configuration Validator and Simulator.
 *
 * Demonstrates ingress, autoscaling, probes, rolling updates,
 * and container resource management.
 *
 * Compatible with Java 17.
 */
public class KubernetesAdvanced {

    record Probe(
        String path,
        int port,
        int initialDelaySeconds,
        int periodSeconds,
        int timeoutSeconds,
        int failureThreshold
    ) {
        List<String> validate(String name) {
            List<String> errors = new ArrayList<>();

            if (path == null || !path.startsWith("/")) {
                errors.add(name + ": path must start with '/'.");
            }

            if (port < 1 || port > 65535) {
                errors.add(name + ": invalid port.");
            }

            if (initialDelaySeconds < 0 ||
                periodSeconds <= 0 ||
                timeoutSeconds <= 0 ||
                failureThreshold <= 0) {
                errors.add(name + ": invalid timing configuration.");
            }

            return errors;
        }
    }

    record Resources(
        int cpuRequestMillicores,
        int cpuLimitMillicores,
        int memoryRequestMiB,
        int memoryLimitMiB
    ) {
        List<String> validate() {
            List<String> errors = new ArrayList<>();

            if (cpuRequestMillicores <= 0 ||
                cpuLimitMillicores <= 0) {
                errors.add("CPU values must be positive.");
            }

            if (cpuLimitMillicores < cpuRequestMillicores) {
                errors.add("CPU limit cannot be below request.");
            }

            if (memoryRequestMiB <= 0 ||
                memoryLimitMiB <= 0) {
                errors.add("Memory values must be positive.");
            }

            if (memoryLimitMiB < memoryRequestMiB) {
                errors.add("Memory limit cannot be below request.");
            }

            return errors;
        }
    }

    record Autoscaling(
        int minReplicas,
        int maxReplicas,
        int targetCpuUtilization,
        int targetMemoryUtilization
    ) {
        List<String> validate() {
            List<String> errors = new ArrayList<>();

            if (minReplicas < 1 || maxReplicas < minReplicas) {
                errors.add("Invalid replica boundaries.");
            }

            if (targetCpuUtilization < 1 ||
                targetCpuUtilization > 100) {
                errors.add("CPU target must be between 1 and 100.");
            }

            if (targetMemoryUtilization < 1 ||
                targetMemoryUtilization > 100) {
                errors.add("Memory target must be between 1 and 100.");
            }

            return errors;
        }

        int calculateReplicas(
            int current,
            double cpu,
            double memory
        ) {
            if (current < minReplicas || current > maxReplicas) {
                throw new IllegalArgumentException(
                    "Current replicas outside configured bounds."
                );
            }

            if (!Double.isFinite(cpu) ||
                !Double.isFinite(memory) ||
                cpu < 0 || memory < 0) {
                throw new IllegalArgumentException(
                    "Utilization must be non-negative."
                );
            }

            int cpuDesired = (int) Math.ceil(
                current * cpu / targetCpuUtilization
            );

            int memoryDesired = (int) Math.ceil(
                current * memory / targetMemoryUtilization
            );

            return Math.max(
                minReplicas,
                Math.min(maxReplicas, Math.max(cpuDesired, memoryDesired))
            );
        }
    }

    record RollingUpdate(
        int maxSurge,
        int maxUnavailable
    ) {
        List<String> validate(int replicas) {
            List<String> errors = new ArrayList<>();

            if (maxSurge < 0 || maxUnavailable < 0) {
                errors.add("Rolling update values cannot be negative.");
            }

            if (replicas < 1) {
                errors.add("Replicas must be positive.");
            } else if (maxUnavailable >= replicas && maxSurge == 0) {
                errors.add(
                    "Rolling update may remove all available replicas."
                );
            }

            return errors;
        }
    }

    record Ingress(
        String host,
        String path,
        String serviceName,
        int servicePort,
        boolean tlsEnabled
    ) {
        List<String> validate() {
            List<String> errors = new ArrayList<>();

            if (host == null || host.isBlank() ||
                host.length() > 253 ||
                host.startsWith(".") ||
                host.endsWith(".")) {
                errors.add("Invalid ingress hostname.");
            }

            if (path == null || !path.startsWith("/")) {
                errors.add("Ingress path must start with '/'.");
            }

            if (serviceName == null || serviceName.isBlank()) {
                errors.add("Service name is required.");
            }

            if (servicePort < 1 || servicePort > 65535) {
                errors.add("Invalid service port.");
            }

            return errors;
        }
    }

    record Configuration(
        String name,
        String namespace,
        int replicas,
        Resources resources,
        Autoscaling autoscaling,
        RollingUpdate rollingUpdate,
        Ingress ingress,
        Probe liveness,
        Probe readiness,
        Probe startup
    ) {

        List<String> validate() {
            List<String> errors = new ArrayList<>();

            if (name == null || !name.matches(
                "[a-z0-9]([-a-z0-9]*[a-z0-9])?"
            ) || name.length() > 63) {
                errors.add("Invalid deployment name.");
            }

            if (namespace == null || !namespace.matches(
                "[a-z0-9]([-a-z0-9]*[a-z0-9])?"
            ) || namespace.length() > 63) {
                errors.add("Invalid namespace.");
            }

            if (replicas < 1) {
                errors.add("Replicas must be positive.");
            }

            if (resources == null ||
                autoscaling == null ||
                rollingUpdate == null ||
                ingress == null ||
                liveness == null ||
                readiness == null ||
                startup == null) {
                errors.add("All configuration sections are required.");
                return errors;
            }

            errors.addAll(resources.validate());
            errors.addAll(autoscaling.validate());
            errors.addAll(rollingUpdate.validate(replicas));
            errors.addAll(ingress.validate());

            errors.addAll(liveness.validate("Liveness probe"));
            errors.addAll(readiness.validate("Readiness probe"));
            errors.addAll(startup.validate("Startup probe"));

            if (replicas < autoscaling.minReplicas() ||
                replicas > autoscaling.maxReplicas()) {
                errors.add(
                    "Initial replicas must be within autoscaling bounds."
                );
            }

            return errors;
        }

        void printReport(List<String> errors) {
            System.out.println("\nKubernetes Advanced Configuration");
            System.out.println("=================================");

            System.out.println("Deployment: " + name);
            System.out.println("Namespace: " + namespace);
            System.out.println("Replicas: " + replicas);

            System.out.println("\nIngress");
            System.out.println("Host: " + ingress.host());
            System.out.println("Path: " + ingress.path());
            System.out.println("Service: " + ingress.serviceName());
            System.out.println("Port: " + ingress.servicePort());
            System.out.println("TLS: " + ingress.tlsEnabled());

            System.out.println("\nResources");
            System.out.println(
                "CPU request: " + resources.cpuRequestMillicores() + "m"
            );
            System.out.println(
                "CPU limit: " + resources.cpuLimitMillicores() + "m"
            );
            System.out.println(
                "Memory request: " + resources.memoryRequestMiB() + "Mi"
            );
            System.out.println(
                "Memory limit: " + resources.memoryLimitMiB() + "Mi"
            );

            System.out.println(
                "\nValidation: " +
                (errors.isEmpty() ? "PASSED" : "FAILED")
            );

            errors.forEach(error -> System.out.println("- " + error));

            if (errors.isEmpty()) {
                System.out.println("\nRolling Update");
                System.out.println(
                    "Maximum replicas: " +
                    (replicas + rollingUpdate.maxSurge())
                );
                System.out.println(
                    "Minimum available: " +
                    (replicas - rollingUpdate.maxUnavailable())
                );
            }
        }
    }

    public static void main(String[] args) {
        try {
            if (args.length != 0) {
                throw new IllegalArgumentException(
                    "Usage: java KubernetesAdvanced"
                );
            }

            Configuration configuration = new Configuration(
                "advanced-web",
                "production",
                3,
                new Resources(250, 1000, 256, 512),
                new Autoscaling(2, 10, 70, 75),
                new RollingUpdate(1, 1),
                new Ingress(
                    "app.example.com",
                    "/",
                    "web-service",
                    8080,
                    true
                ),
                new Probe("/health/live", 8080, 5, 10, 2, 3),
                new Probe("/health/ready", 8080, 5, 10, 2, 3),
                new Probe("/health/startup", 8080, 5, 10, 2, 30)
            );

            List<String> errors = configuration.validate();

            configuration.printReport(errors);

            if (!errors.isEmpty()) {
                System.exit(1);
            }

            int desired = configuration.autoscaling().calculateReplicas(
                configuration.replicas(),
                85,
                60
            );

            System.out.println("\nAutoscaling Simulation");
            System.out.println(
                "Current replicas: " + configuration.replicas()
            );
            System.out.println("Desired replicas: " + desired);

        } catch (IllegalArgumentException exception) {
            System.err.println("Error: " + exception.getMessage());
            System.exit(1);
        }
    }
}
