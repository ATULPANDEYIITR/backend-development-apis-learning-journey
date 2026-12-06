import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.regex.Pattern;
import java.util.stream.Collectors;

/*
 * Docker Fundamentals: Enterprise container management model.
 *
 * Java 17 implementation covering:
 * - Dockerfile validation and image construction
 * - Immutable image metadata
 * - Container lifecycle management
 * - Persistent named volumes
 * - Network membership
 * - Deployment policies
 * - State transitions and audit events
 * - Operational inventory export
 */

public class DockerEnterprise {

    enum ContainerState {
        CREATED, RUNNING, STOPPED, REMOVED
    }

    enum RestartPolicy {
        NO, ALWAYS, ON_FAILURE
    }

    enum NetworkDriver {
        BRIDGE, HOST, NONE
    }

    static class DockerException extends RuntimeException {
        DockerException(String message) {
            super(message);
        }
    }

    static class ValidationException extends DockerException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class ResourceNotFoundException extends DockerException {
        ResourceNotFoundException(String message) {
            super(message);
        }
    }

    static class InvalidStateException extends DockerException {
        InvalidStateException(String message) {
            super(message);
        }
    }

    record DockerEvent(
        String eventType,
        String resource,
        Instant timestamp
    ) {}

    record DockerInstruction(
        String command,
        String argument
    ) {}

    record Image(
        String id,
        String name,
        String tag,
        String baseImage,
        List<String> layers,
        Instant createdAt
    ) {
        Image {
            layers = List.copyOf(layers);
        }

        String reference() {
            return name + ":" + tag;
        }
    }

    static class DockerfileModel {
        private static final Set<String> SUPPORTED = Set.of(
            "FROM", "WORKDIR", "COPY", "RUN", "ENV",
            "EXPOSE", "CMD", "ENTRYPOINT", "USER"
        );

        private final List<DockerInstruction> instructions;

        DockerfileModel(List<String> lines) {
            if (lines == null || lines.isEmpty()) {
                throw new ValidationException("Dockerfile cannot be empty");
            }

            List<DockerInstruction> parsed = new ArrayList<>();

            for (String line : lines) {
                if (line == null) {
                    throw new ValidationException("Null Dockerfile line");
                }

                String trimmed = line.trim();

                if (trimmed.isEmpty() || trimmed.startsWith("#")) {
                    continue;
                }

                String[] parts = trimmed.split("\\s+", 2);

                if (parts.length < 2 || parts[1].isBlank()) {
                    throw new ValidationException(
                        "Invalid instruction: " + trimmed
                    );
                }

                String command = parts[0].toUpperCase();

                if (!SUPPORTED.contains(command)) {
                    throw new ValidationException(
                        "Unsupported instruction: " + command
                    );
                }

                parsed.add(new DockerInstruction(command, parts[1].trim()));
            }

            if (parsed.stream().noneMatch(i -> i.command().equals("FROM"))) {
                throw new ValidationException("Dockerfile requires FROM");
            }

            this.instructions = List.copyOf(parsed);
        }

        List<String> getLayers() {
            return instructions.stream()
                .map(i -> i.command() + " " + i.argument())
                .toList();
        }

        String getBaseImage() {
            return instructions.stream()
                .filter(i -> i.command().equals("FROM"))
                .findFirst()
                .orElseThrow()
                .argument();
        }
    }

    static class Volume {
        private final String name;
        private final Map<String, String> files = new HashMap<>();
        private final Set<String> containers = new HashSet<>();

        Volume(String name) {
            this.name = name;
        }

        String name() {
            return name;
        }

        Map<String, String> files() {
            return Collections.unmodifiableMap(files);
        }
    }

    static class DockerNetwork {
        private final String name;
        private final NetworkDriver driver;
        private final Set<String> containers = new HashSet<>();

        DockerNetwork(String name, NetworkDriver driver) {
            this.name = name;
            this.driver = driver;
        }

        String name() {
            return name;
        }

        NetworkDriver driver() {
            return driver;
        }
    }

    static class Container {
        private final String id;
        private final String name;
        private final Image image;
        private final Map<String, String> environment;
        private final Set<String> volumes;
        private final Set<String> networks;
        private final RestartPolicy restartPolicy;

        private ContainerState state;
        private Integer exitCode;

        Container(
            String id,
            String name,
            Image image,
            Map<String, String> environment,
            Set<String> volumes,
            Set<String> networks,
            RestartPolicy restartPolicy
        ) {
            this.id = id;
            this.name = name;
            this.image = image;
            this.environment = Map.copyOf(environment);
            this.volumes = Set.copyOf(volumes);
            this.networks = Set.copyOf(networks);
            this.restartPolicy = restartPolicy;
            this.state = ContainerState.RUNNING;
        }

        String id() {
            return id;
        }

        String name() {
            return name;
        }

        ContainerState state() {
            return state;
        }

        Image image() {
            return image;
        }
    }

    interface DeploymentPolicy {
        void validate(
            Image image,
            Map<String, String> environment,
            Set<String> networks
        );
    }

    static class ProductionPolicy implements DeploymentPolicy {
        @Override
        public void validate(
            Image image,
            Map<String, String> environment,
            Set<String> networks
        ) {
            if (!"production".equals(environment.get("APP_ENV"))) {
                throw new ValidationException(
                    "Production deployment requires APP_ENV=production"
                );
            }

            if (networks.isEmpty()) {
                throw new ValidationException(
                    "Production containers require network membership"
                );
            }

            if (image.tag().equalsIgnoreCase("latest")) {
                throw new ValidationException(
                    "Production images must use explicit version tags"
                );
            }
        }
    }

    static class DockerService {
        private final Map<String, Image> images = new LinkedHashMap<>();
        private final Map<String, Container> containers = new LinkedHashMap<>();
        private final Map<String, Volume> volumes = new LinkedHashMap<>();
        private final Map<String, DockerNetwork> networks = new LinkedHashMap<>();
        private final Map<String, String> containerNames = new HashMap<>();
        private final List<DockerEvent> events = new ArrayList<>();

        private final DeploymentPolicy productionPolicy =
            new ProductionPolicy();

        private static final Pattern RESOURCE_NAME =
            Pattern.compile("[A-Za-z0-9][A-Za-z0-9_.-]{0,62}");

        private static final Pattern ENVIRONMENT_KEY =
            Pattern.compile("[A-Za-z_][A-Za-z0-9_]*");

        private void validateName(String name) {
            if (name == null ||
                !RESOURCE_NAME.matcher(name).matches()) {
                throw new ValidationException("Invalid resource name");
            }
        }

        private void record(String type, String resource) {
            events.add(new DockerEvent(type, resource, Instant.now()));
        }

        private String digest(String value) {
            try {
                MessageDigest digest =
                    MessageDigest.getInstance("SHA-256");

                byte[] bytes = digest.digest(
                    value.getBytes(StandardCharsets.UTF_8)
                );

                StringBuilder result = new StringBuilder();

                for (int i = 0; i < 8; i++) {
                    result.append(String.format("%02x", bytes[i]));
                }

                return result.toString();

            } catch (NoSuchAlgorithmException exception) {
                throw new DockerException("SHA-256 unavailable");
            }
        }

        Image buildImage(
            String name,
            String tag,
            DockerfileModel dockerfile
        ) {
            validateName(name);
            validateName(tag);
            Objects.requireNonNull(dockerfile);

            List<String> layers = dockerfile.getLayers();

            String identity = name + ":" + tag + ":" +
                String.join("|", layers);

            Image image = new Image(
                digest(identity),
                name,
                tag,
                dockerfile.getBaseImage(),
                layers,
                Instant.now()
            );

            images.put(image.id(), image);
            record("IMAGE_BUILT", image.reference());

            return image;
        }

        Volume createVolume(String name) {
            validateName(name);

            if (volumes.containsKey(name)) {
                throw new ValidationException("Volume already exists");
            }

            Volume volume = new Volume(name);
            volumes.put(name, volume);

            record("VOLUME_CREATED", name);
            return volume;
        }

        DockerNetwork createNetwork(
            String name,
            NetworkDriver driver
        ) {
            validateName(name);
            Objects.requireNonNull(driver);

            if (networks.containsKey(name)) {
                throw new ValidationException("Network already exists");
            }

            DockerNetwork network = new DockerNetwork(name, driver);
            networks.put(name, network);

            record("NETWORK_CREATED", name);
            return network;
        }

        Container runContainer(
            String name,
            String imageId,
            Map<String, String> environment,
            Set<String> volumeNames,
            Set<String> networkNames,
            RestartPolicy restartPolicy,
            boolean production
        ) {
            validateName(name);

            if (containerNames.containsKey(name)) {
                throw new ValidationException("Container name already exists");
            }

            Image image = images.get(imageId);

            if (image == null) {
                throw new ResourceNotFoundException("Image not found");
            }

            Objects.requireNonNull(environment);
            Objects.requireNonNull(volumeNames);
            Objects.requireNonNull(networkNames);
            Objects.requireNonNull(restartPolicy);

            Map<String, String> safeEnvironment =
                new HashMap<>(environment);

            for (var entry : safeEnvironment.entrySet()) {
                if (!ENVIRONMENT_KEY.matcher(entry.getKey()).matches() ||
                    entry.getValue() == null) {
                    throw new ValidationException(
                        "Invalid environment configuration"
                    );
                }
            }

            for (String volume : volumeNames) {
                if (!volumes.containsKey(volume)) {
                    throw new ResourceNotFoundException(
                        "Volume not found: " + volume
                    );
                }
            }

            for (String network : networkNames) {
                if (!networks.containsKey(network)) {
                    throw new ResourceNotFoundException(
                        "Network not found: " + network
                    );
                }
            }

            if (production) {
                productionPolicy.validate(
                    image,
                    safeEnvironment,
                    networkNames
                );
            }

            String id = UUID.randomUUID()
                .toString()
                .replace("-", "")
                .substring(0, 12);

            Container container = new Container(
                id,
                name,
                image,
                safeEnvironment,
                volumeNames,
                networkNames,
                restartPolicy
            );

            // Attach resources after all validations have succeeded.
            containers.put(id, container);
            containerNames.put(name, id);

            for (String volume : volumeNames) {
                volumes.get(volume).containers.add(id);
            }

            for (String network : networkNames) {
                networks.get(network).containers.add(id);
            }

            record("CONTAINER_STARTED", name);
            return container;
        }

        private Container requireContainer(String id) {
            Container container = containers.get(id);

            if (container == null) {
                throw new ResourceNotFoundException(
                    "Container not found: " + id
                );
            }

            return container;
        }

        void stopContainer(String id) {
            Container container = requireContainer(id);

            if (container.state != ContainerState.RUNNING) {
                throw new InvalidStateException(
                    "Container is not running"
                );
            }

            container.state = ContainerState.STOPPED;
            container.exitCode = 0;

            record("CONTAINER_STOPPED", container.name);
        }

        void startContainer(String id) {
            Container container = requireContainer(id);

            if (container.state != ContainerState.STOPPED) {
                throw new InvalidStateException(
                    "Only stopped containers can be started"
                );
            }

            container.state = ContainerState.RUNNING;
            container.exitCode = null;

            record("CONTAINER_STARTED", container.name);
        }

        void restartContainer(String id) {
            Container container = requireContainer(id);

            if (container.state == ContainerState.RUNNING) {
                stopContainer(id);
            }

            startContainer(id);
        }

        void removeContainer(String id) {
            Container container = requireContainer(id);

            if (container.state == ContainerState.RUNNING) {
                throw new InvalidStateException(
                    "Stop container before removal"
                );
            }

            for (String volume : container.volumes) {
                volumes.get(volume).containers.remove(id);
            }

            for (String network : container.networks) {
                networks.get(network).containers.remove(id);
            }

            container.state = ContainerState.REMOVED;
            containerNames.remove(container.name);

            record("CONTAINER_REMOVED", container.name);
        }

        void writeVolume(
            String volumeName,
            String filename,
            String content
        ) {
            Volume volume = volumes.get(volumeName);

            if (volume == null) {
                throw new ResourceNotFoundException("Volume not found");
            }

            if (filename == null ||
                filename.isBlank() ||
                filename.startsWith("/") ||
                filename.contains("..")) {
                throw new ValidationException("Unsafe volume filename");
            }

            volume.files.put(filename, content);
            record("VOLUME_WRITTEN", volumeName);
        }

        String readVolume(String volumeName, String filename) {
            Volume volume = volumes.get(volumeName);

            if (volume == null || !volume.files.containsKey(filename)) {
                throw new ResourceNotFoundException(
                    "Volume or file not found"
                );
            }

            return volume.files.get(filename);
        }

        boolean canCommunicate(String firstId, String secondId) {
            Container first = requireContainer(firstId);
            Container second = requireContainer(secondId);

            if (first.state != ContainerState.RUNNING ||
                second.state != ContainerState.RUNNING) {
                return false;
            }

            return first.networks.stream().anyMatch(
                second.networks::contains
            );
        }

        List<Container> runningContainers() {
            return containers.values().stream()
                .filter(c -> c.state == ContainerState.RUNNING)
                .toList();
        }

        Map<String, Long> statistics() {
            Map<String, Long> result = new LinkedHashMap<>();

            result.put("images", (long) images.size());
            result.put("containers", (long) containers.size());
            result.put("running", (long) runningContainers().size());
            result.put("volumes", (long) volumes.size());
            result.put("networks", (long) networks.size());
            result.put("events", (long) events.size());

            return result;
        }

        void exportInventory(Path path) throws Exception {
            List<String> lines = new ArrayList<>();

            lines.add("DOCKER ENTERPRISE INVENTORY");
            lines.add("Generated: " + Instant.now());
            lines.add("");

            for (Image image : images.values()) {
                lines.add(
                    "IMAGE|" + image.id() + "|" +
                    image.reference() + "|" + image.baseImage()
                );
            }

            for (Container container : containers.values()) {
                lines.add(
                    "CONTAINER|" + container.id + "|" +
                    container.name + "|" + container.state
                );
            }

            for (Volume volume : volumes.values()) {
                lines.add(
                    "VOLUME|" + volume.name() + "|" +
                    volume.files.size() + "|files"
                );
            }

            for (DockerNetwork network : networks.values()) {
                lines.add(
                    "NETWORK|" + network.name() + "|" +
                    network.driver()
                );
            }

            statistics().forEach((key, value) ->
                lines.add("STAT|" + key + "|" + value)
            );

            Path absolute = path.toAbsolutePath();
            Path parent = absolute.getParent();

            if (parent != null) {
                Files.createDirectories(parent);
            }

            Files.write(
                absolute,
                lines,
                StandardCharsets.UTF_8
            );
        }
    }

    public static void main(String[] args) {
        try {
            DockerService service = new DockerService();

            DockerfileModel dockerfile = new DockerfileModel(List.of(
                "FROM eclipse-temurin:17-jre",
                "WORKDIR /app",
                "COPY application.jar /app/application.jar",
                "ENV APP_ENV=production",
                "EXPOSE 8080",
                "CMD java -jar /app/application.jar"
            ));

            Image image = service.buildImage(
                "enterprise-inventory",
                "2.1.0",
                dockerfile
            );

            service.createVolume("inventory-storage");
            service.createNetwork("enterprise-backend", NetworkDriver.BRIDGE);

            Container database = service.runContainer(
                "inventory-database",
                image.id(),
                Map.of("APP_ENV", "production"),
                Set.of("inventory-storage"),
                Set.of("enterprise-backend"),
                RestartPolicy.ALWAYS,
                true
            );

            Container application = service.runContainer(
                "inventory-application",
                image.id(),
                Map.of("APP_ENV", "production"),
                Set.of(),
                Set.of("enterprise-backend"),
                RestartPolicy.ON_FAILURE,
                true
            );

            service.writeVolume(
                "inventory-storage",
                "inventory.json",
                "{\"records\":250,\"active\":true}"
            );

            System.out.println("IMAGE");
            System.out.println(image.reference());
            System.out.println("Base image: " + image.baseImage());
            System.out.println("Layers: " + image.layers().size());

            System.out.println("\nNETWORK");
            System.out.println(
                "Application to database: " +
                service.canCommunicate(
                    application.id(),
                    database.id()
                )
            );

            service.stopContainer(application.id());

            System.out.println(
                "Connectivity after stop: " +
                service.canCommunicate(
                    application.id(),
                    database.id()
                )
            );

            service.startContainer(application.id());

            System.out.println(
                "Connectivity after restart: " +
                service.canCommunicate(
                    application.id(),
                    database.id()
                )
            );

            service.stopContainer(application.id());
            service.removeContainer(application.id());

            System.out.println(
                "\nPersistent data: " +
                service.readVolume(
                    "inventory-storage",
                    "inventory.json"
                )
            );

            service.stopContainer(database.id());
            service.removeContainer(database.id());

            System.out.println(
                "Data after container removal: " +
                service.readVolume(
                    "inventory-storage",
                    "inventory.json"
                )
            );

            System.out.println("\nSTATISTICS");
            service.statistics().forEach(
                (key, value) ->
                    System.out.println(key + ": " + value)
            );

            service.exportInventory(Path.of("docker_enterprise_inventory.txt"));

            System.out.println("\nInventory exported successfully.");

        } catch (Exception exception) {
            System.err.println(
                "Docker enterprise operation failed: " +
                exception.getMessage()
            );

            System.exit(1);
        }
    }
}
