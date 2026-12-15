import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.regex.Pattern;

/**
 * Kubernetes Fundamentals Simulator.
 *
 * Demonstrates:
 * Pods, Deployments, Services, Namespaces,
 * ConfigMaps and Secrets.
 *
 * Requirements: Java 17+
 */
public class KubernetesFundamentals {

    private static final Pattern DNS_LABEL =
            Pattern.compile("^[a-z0-9](?:[-a-z0-9]*[a-z0-9])?$");

    record Namespace(String name, Map<String, String> labels) {}

    record ConfigMap(
            String name,
            String namespace,
            Map<String, String> data
    ) {}

    record Secret(
            String name,
            String namespace,
            Map<String, String> data
    ) {}

    static final class Pod {
        final String name;
        final String namespace;
        final String image;
        final Map<String, String> labels;
        final String configMap;
        final String secret;
        String status;

        Pod(
                String name,
                String namespace,
                String image,
                Map<String, String> labels,
                String configMap,
                String secret
        ) {
            this.name = name;
            this.namespace = namespace;
            this.image = image;
            this.labels = Map.copyOf(labels);
            this.configMap = configMap;
            this.secret = secret;
            this.status = "Running";
        }
    }

    static final class Deployment {
        final String name;
        final String namespace;
        final String image;
        final Map<String, String> selector;
        final List<String> pods = new ArrayList<>();
        int replicas;

        Deployment(
                String name,
                String namespace,
                String image,
                Map<String, String> selector
        ) {
            this.name = name;
            this.namespace = namespace;
            this.image = image;
            this.selector = Map.copyOf(selector);
        }
    }

    record Service(
            String name,
            String namespace,
            Map<String, String> selector,
            int port,
            int targetPort,
            String type
    ) {}

    static final class KubernetesSimulator {

        private final Map<String, Namespace> namespaces =
                new LinkedHashMap<>();

        private final Map<String, Pod> pods =
                new LinkedHashMap<>();

        private final Map<String, Deployment> deployments =
                new LinkedHashMap<>();

        private final Map<String, Service> services =
                new LinkedHashMap<>();

        private final Map<String, ConfigMap> configMaps =
                new LinkedHashMap<>();

        private final Map<String, Secret> secrets =
                new LinkedHashMap<>();

        KubernetesSimulator() {
            createNamespace("default");
            createNamespace("production");
        }

        private static String key(String namespace, String name) {
            return namespace + "/" + name;
        }

        private static void validateName(String name) {
            if (
                    name == null ||
                    name.length() > 63 ||
                    !DNS_LABEL.matcher(name).matches()
            ) {
                throw new IllegalArgumentException(
                        "Invalid Kubernetes resource name: " + name
                );
            }
        }

        private static void validateData(
                Map<String, String> data,
                String resource
        ) {
            if (data == null || data.isEmpty()) {
                throw new IllegalArgumentException(
                        resource + " data cannot be empty."
                );
            }

            data.forEach((k, v) -> {
                if (k == null || v == null) {
                    throw new IllegalArgumentException(
                            resource + " keys and values cannot be null."
                    );
                }
            });
        }

        private void requireNamespace(String namespace) {
            if (!namespaces.containsKey(namespace)) {
                throw new IllegalArgumentException(
                        "Namespace does not exist: " + namespace
                );
            }
        }

        void createNamespace(String name) {
            validateName(name);

            if (namespaces.containsKey(name)) {
                throw new IllegalArgumentException(
                        "Namespace already exists."
                );
            }

            namespaces.put(
                    name,
                    new Namespace(name, Map.of())
            );
        }

        void createConfigMap(
                String name,
                String namespace,
                Map<String, String> data
        ) {
            validateName(name);
            requireNamespace(namespace);
            validateData(data, "ConfigMap");

            String key = key(namespace, name);

            if (configMaps.containsKey(key)) {
                throw new IllegalArgumentException(
                        "ConfigMap already exists."
                );
            }

            configMaps.put(
                    key,
                    new ConfigMap(
                            name,
                            namespace,
                            Map.copyOf(data)
                    )
            );
        }

        void createSecret(
                String name,
                String namespace,
                Map<String, String> data
        ) {
            validateName(name);
            requireNamespace(namespace);
            validateData(data, "Secret");

            String key = key(namespace, name);

            if (secrets.containsKey(key)) {
                throw new IllegalArgumentException(
                        "Secret already exists."
                );
            }

            secrets.put(
                    key,
                    new Secret(
                            name,
                            namespace,
                            Map.copyOf(data)
                    )
            );
        }

        void createPod(
                String name,
                String namespace,
                String image,
                Map<String, String> labels,
                String configMap,
                String secret
        ) {
            validateName(name);
            requireNamespace(namespace);

            if (image == null || image.isBlank()) {
                throw new IllegalArgumentException(
                        "Container image is required."
                );
            }

            Objects.requireNonNull(labels, "Pod labels cannot be null.");

            String key = key(namespace, name);

            if (pods.containsKey(key)) {
                throw new IllegalArgumentException(
                        "Pod already exists."
                );
            }

            if (
                    configMap != null &&
                    !configMaps.containsKey(key(namespace, configMap))
            ) {
                throw new IllegalArgumentException(
                        "Referenced ConfigMap does not exist."
                );
            }

            if (
                    secret != null &&
                    !secrets.containsKey(key(namespace, secret))
            ) {
                throw new IllegalArgumentException(
                        "Referenced Secret does not exist."
                );
            }

            pods.put(
                    key,
                    new Pod(
                            name,
                            namespace,
                            image,
                            labels,
                            configMap,
                            secret
                    )
            );
        }

        void createDeployment(
                String name,
                String namespace,
                String image,
                int replicas,
                Map<String, String> selector
        ) {
            validateName(name);
            requireNamespace(namespace);

            validateReplicas(replicas);

            if (image == null || image.isBlank()) {
                throw new IllegalArgumentException(
                        "Container image is required."
                );
            }

            if (selector == null || selector.isEmpty()) {
                throw new IllegalArgumentException(
                        "Deployment selector is required."
                );
            }

            String key = key(namespace, name);

            if (deployments.containsKey(key)) {
                throw new IllegalArgumentException(
                        "Deployment already exists."
                );
            }

            Deployment deployment = new Deployment(
                    name,
                    namespace,
                    image,
                    selector
            );

            deployments.put(key, deployment);
            scaleDeployment(name, namespace, replicas);
        }

        private static void validateReplicas(int replicas) {
            if (replicas < 0 || replicas > 100) {
                throw new IllegalArgumentException(
                        "Replicas must be between 0 and 100."
                );
            }
        }

        void scaleDeployment(
                String name,
                String namespace,
                int replicas
        ) {
            validateReplicas(replicas);

            String key = key(namespace, name);
            Deployment deployment = deployments.get(key);

            if (deployment == null) {
                throw new IllegalArgumentException(
                        "Deployment does not exist."
                );
            }

            while (deployment.pods.size() > replicas) {
                String podName = deployment.pods.remove(
                        deployment.pods.size() - 1
                );

                pods.remove(key(namespace, podName));
            }

            while (deployment.pods.size() < replicas) {
                String podName =
                        name + "-" + deployment.pods.size();

                createPod(
                        podName,
                        namespace,
                        deployment.image,
                        deployment.selector,
                        null,
                        null
                );

                deployment.pods.add(podName);
            }

            deployment.replicas = replicas;
        }

        void createService(
                String name,
                String namespace,
                Map<String, String> selector,
                int port,
                int targetPort,
                String type
        ) {
            validateName(name);
            requireNamespace(namespace);

            if (selector == null || selector.isEmpty()) {
                throw new IllegalArgumentException(
                        "Service selector is required."
                );
            }

            if (
                    port < 1 || port > 65535 ||
                    targetPort < 1 || targetPort > 65535
            ) {
                throw new IllegalArgumentException(
                        "Service ports must be between 1 and 65535."
                );
            }

            if (!List.of(
                    "ClusterIP",
                    "NodePort",
                    "LoadBalancer"
            ).contains(type)) {
                throw new IllegalArgumentException(
                        "Unsupported Service type."
                );
            }

            String key = key(namespace, name);

            if (services.containsKey(key)) {
                throw new IllegalArgumentException(
                        "Service already exists."
                );
            }

            services.put(
                    key,
                    new Service(
                            name,
                            namespace,
                            Map.copyOf(selector),
                            port,
                            targetPort,
                            type
                    )
            );
        }

        List<String> getEndpoints(
                String name,
                String namespace
        ) {
            Service service = services.get(key(namespace, name));

            if (service == null) {
                throw new IllegalArgumentException(
                        "Service does not exist."
                );
            }

            List<String> endpoints = new ArrayList<>();

            for (Pod pod : pods.values()) {
                if (
                        !pod.namespace.equals(namespace) ||
                        !pod.status.equals("Running")
                ) {
                    continue;
                }

                boolean matches = service.selector.entrySet()
                        .stream()
                        .allMatch(entry ->
                                entry.getValue().equals(
                                        pod.labels.get(entry.getKey())
                                )
                        );

                if (matches) {
                    endpoints.add(pod.name);
                }
            }

            return endpoints;
        }

        void printSummary() {
            System.out.println("\n=== KUBERNETES CLUSTER ===");

            System.out.println("\nNamespaces:");
            namespaces.keySet().forEach(
                    name -> System.out.println("  " + name)
            );

            System.out.println("\nPods:");
            pods.values().forEach(pod ->
                    System.out.printf(
                            "  %s/%s | %s | %s%n",
                            pod.namespace,
                            pod.name,
                            pod.image,
                            pod.status
                    )
            );

            System.out.println("\nDeployments:");
            deployments.values().forEach(deployment ->
                    System.out.printf(
                            "  %s/%s | Replicas: %d | Pods: %d%n",
                            deployment.namespace,
                            deployment.name,
                            deployment.replicas,
                            deployment.pods.size()
                    )
            );

            System.out.println("\nServices:");
            services.values().forEach(service ->
                    System.out.printf(
                            "  %s/%s | Type: %s | Port: %d | Endpoints: %s%n",
                            service.namespace,
                            service.name,
                            service.type,
                            service.port,
                            getEndpoints(service.name, service.namespace)
                    )
            );

            System.out.println("\nConfigMaps:");
            configMaps.keySet().forEach(
                    name -> System.out.println("  " + name)
            );

            System.out.println("\nSecrets:");
            secrets.keySet().forEach(
                    name -> System.out.println("  " + name + " | ********")
            );
        }
    }

    public static void main(String[] args) {
        try {
            KubernetesSimulator cluster =
                    new KubernetesSimulator();

            cluster.createConfigMap(
                    "app-config",
                    "production",
                    Map.of(
                            "APP_ENV", "production",
                            "LOG_LEVEL", "info"
                    )
            );

            cluster.createSecret(
                    "app-secret",
                    "production",
                    Map.of(
                            "API_KEY", "example-sensitive-value"
                    )
            );

            cluster.createPod(
                    "standalone-pod",
                    "default",
                    "nginx:1.27",
                    Map.of("app", "standalone"),
                    null,
                    null
            );

            cluster.createDeployment(
                    "web",
                    "production",
                    "nginx:1.27",
                    3,
                    Map.of("app", "web")
            );

            cluster.createService(
                    "web-service",
                    "production",
                    Map.of("app", "web"),
                    80,
                    80,
                    "ClusterIP"
            );

            cluster.scaleDeployment(
                    "web",
                    "production",
                    4
            );

            cluster.printSummary();

        } catch (IllegalArgumentException exception) {
            System.err.println("Error: " + exception.getMessage());
            System.exit(1);
        }
    }
}
