import java.util.*;

/**
 * Cloud Fundamentals: Infrastructure Footprint Analyzer
 *
 * Java version: 17
 *
 * Analyzes compute, storage, networking, regions and availability zones.
 */
public class CloudInfrastructureAnalyzer {

    private static final Set<String> VALID_TYPES =
            Set.of("compute", "storage", "network");

    record AvailabilityZone(String name, String region) {}

    record CloudResource(
            String id,
            String service,
            String type,
            String region,
            String zone,
            double capacity,
            boolean isPublic
    ) {}

    static class Metrics {
        int resources = 0;
        Set<String> zones = new HashSet<>();
        double compute = 0;
        double storage = 0;
        double network = 0;
        int publicEndpoints = 0;
    }

    private final List<AvailabilityZone> zones;
    private final List<CloudResource> resources;

    private final Map<String, String> zoneLookup = new HashMap<>();

    public CloudInfrastructureAnalyzer(
            List<AvailabilityZone> zones,
            List<CloudResource> resources
    ) {
        this.zones = List.copyOf(zones);
        this.resources = List.copyOf(resources);
        validate();
    }

    private void validate() {
        if (zones.isEmpty() || resources.isEmpty()) {
            throw new IllegalArgumentException(
                    "Zones and resources cannot be empty."
            );
        }

        for (AvailabilityZone zone : zones) {
            if (zone.name() == null || zone.name().isBlank()
                    || zone.region() == null || zone.region().isBlank()) {
                throw new IllegalArgumentException(
                        "Zone name and region are required."
                );
            }

            if (zoneLookup.putIfAbsent(zone.name(), zone.region()) != null) {
                throw new IllegalArgumentException(
                        "Duplicate availability zone: " + zone.name()
                );
            }
        }

        Set<String> resourceIds = new HashSet<>();

        for (CloudResource resource : resources) {
            if (resource.id() == null || resource.id().isBlank()
                    || resource.service() == null
                    || resource.service().isBlank()) {
                throw new IllegalArgumentException(
                        "Resource ID and service are required."
                );
            }

            if (!resourceIds.add(resource.id())) {
                throw new IllegalArgumentException(
                        "Duplicate resource ID: " + resource.id()
                );
            }

            if (!VALID_TYPES.contains(resource.type())) {
                throw new IllegalArgumentException(
                        "Invalid resource type: " + resource.type()
                );
            }

            if (!Double.isFinite(resource.capacity())
                    || resource.capacity() <= 0) {
                throw new IllegalArgumentException(
                        resource.id() + ": capacity must be positive."
                );
            }

            if (!Objects.equals(
                    zoneLookup.get(resource.zone()),
                    resource.region()
            )) {
                throw new IllegalArgumentException(
                        resource.id() + ": invalid region or availability zone."
                );
            }

            if (!resource.type().equals("network") && resource.isPublic()) {
                throw new IllegalArgumentException(
                        resource.id()
                                + ": only network resources can be public."
                );
            }
        }
    }

    public void analyze() {
        Map<String, Metrics> regions = new TreeMap<>();
        Map<String, Metrics> services = new TreeMap<>();
        Map<String, Integer> typeCounts = new TreeMap<>();

        for (CloudResource resource : resources) {
            Metrics region = regions.computeIfAbsent(
                    resource.region(), key -> new Metrics()
            );

            Metrics service = services.computeIfAbsent(
                    resource.service(), key -> new Metrics()
            );

            region.resources++;
            region.zones.add(resource.zone());
            service.zones.add(resource.zone());

            typeCounts.merge(resource.type(), 1, Integer::sum);

            switch (resource.type()) {
                case "compute" -> {
                    region.compute += resource.capacity();
                    service.compute += resource.capacity();
                }
                case "storage" -> {
                    region.storage += resource.capacity();
                    service.storage += resource.capacity();
                }
                case "network" -> {
                    region.network += resource.capacity();
                    service.network += resource.capacity();
                }
                default -> throw new IllegalStateException(
                        "Unexpected resource type."
                );
            }

            if (resource.isPublic()) {
                region.publicEndpoints++;
                service.publicEndpoints++;
            }
        }

        printReport(regions, services, typeCounts);
    }

    private void printReport(
            Map<String, Metrics> regions,
            Map<String, Metrics> services,
            Map<String, Integer> typeCounts
    ) {
        System.out.println("\n" + "=".repeat(65));
        System.out.println("       CLOUD INFRASTRUCTURE FOOTPRINT REPORT");
        System.out.println("=".repeat(65));

        System.out.println("\nTotal resources: " + resources.size());

        System.out.println("\nRESOURCE DISTRIBUTION");

        typeCounts.forEach((type, count) ->
                System.out.printf("  %-12s: %d%n", type, count)
        );

        System.out.println("\nREGIONAL INFRASTRUCTURE");

        regions.forEach((name, data) -> {
            System.out.println("\nRegion: " + name);
            System.out.println("  Resources:          " + data.resources);
            System.out.println("  Availability zones: " + data.zones.size());
            System.out.printf("  Compute capacity:   %.2f vCPU%n",
                    data.compute);
            System.out.printf("  Storage capacity:   %.2f GB%n",
                    data.storage);
            System.out.printf("  Network capacity:   %.2f Mbps%n",
                    data.network);
            System.out.println("  Public endpoints:   "
                    + data.publicEndpoints);
        });

        System.out.println("\nSERVICE AVAILABILITY ANALYSIS");

        services.forEach((name, data) -> {
            boolean multiAZ = data.zones.size() >= 2
                    && data.compute > 0;

            System.out.println("\nService: " + name);
            System.out.println("  Availability zones: " + data.zones.size());
            System.out.println("  Compute deployment: "
                    + (multiAZ ? "MULTI-AZ" : "NOT MULTI-AZ"));

            System.out.printf("  Compute: %.2f vCPU%n", data.compute);
            System.out.printf("  Storage: %.2f GB%n", data.storage);
            System.out.printf("  Network: %.2f Mbps%n", data.network);

            System.out.println("  Public endpoints: "
                    + data.publicEndpoints);
        });

        System.out.println("\n" + "=".repeat(65));
    }

    private static List<AvailabilityZone> createZones() {
        return List.of(
                new AvailabilityZone("ap-south-1a", "ap-south-1"),
                new AvailabilityZone("ap-south-1b", "ap-south-1"),
                new AvailabilityZone("us-east-1a", "us-east-1"),
                new AvailabilityZone("us-east-1b", "us-east-1")
        );
    }

    private static List<CloudResource> createResources() {
        return List.of(
                new CloudResource("C001", "web-platform", "compute",
                        "ap-south-1", "ap-south-1a", 8, false),

                new CloudResource("C002", "web-platform", "compute",
                        "ap-south-1", "ap-south-1b", 8, false),

                new CloudResource("C003", "analytics", "compute",
                        "us-east-1", "us-east-1a", 16, false),

                new CloudResource("S001", "web-platform", "storage",
                        "ap-south-1", "ap-south-1a", 500, false),

                new CloudResource("S002", "web-platform", "storage",
                        "ap-south-1", "ap-south-1b", 500, false),

                new CloudResource("S003", "analytics", "storage",
                        "us-east-1", "us-east-1a", 1000, false),

                new CloudResource("N001", "web-platform", "network",
                        "ap-south-1", "ap-south-1a", 1000, true),

                new CloudResource("N002", "analytics", "network",
                        "us-east-1", "us-east-1a", 500, false)
        );
    }

    public static void main(String[] args) {
        try {
            CloudInfrastructureAnalyzer analyzer =
                    new CloudInfrastructureAnalyzer(
                            createZones(),
                            createResources()
                    );

            analyzer.analyze();

        } catch (IllegalArgumentException
                 | IllegalStateException error) {
            System.err.println("ERROR: " + error.getMessage());
            System.exit(1);
        }
    }
}
