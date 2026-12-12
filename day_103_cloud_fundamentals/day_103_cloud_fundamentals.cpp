#include <algorithm>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

/*
 * Cloud Fundamentals: Infrastructure Footprint Analyzer
 * Standard: C++17
 *
 * Analyzes compute, storage, networking, regions and availability zones.
 */

struct AvailabilityZone {
    std::string name;
    std::string region;
};

struct CloudResource {
    std::string id;
    std::string service;
    std::string type;
    std::string region;
    std::string zone;
    double capacity;
    bool isPublic;
};

struct Metrics {
    int resources = 0;
    std::set<std::string> zones;
    double compute = 0.0;
    double storage = 0.0;
    double network = 0.0;
    int publicEndpoints = 0;
};

class CloudInfrastructureAnalyzer {
private:
    std::vector<AvailabilityZone> zones;
    std::vector<CloudResource> resources;

    std::unordered_map<std::string, std::string> zoneLookup;

    static const std::set<std::string>& validTypes() {
        static const std::set<std::string> types = {
            "compute", "storage", "network"
        };
        return types;
    }

    void validate() {
        if (zones.empty() || resources.empty()) {
            throw std::invalid_argument(
                "Zones and resources cannot be empty."
            );
        }

        for (const auto& zone : zones) {
            if (zone.name.empty() || zone.region.empty()) {
                throw std::invalid_argument(
                    "Zone name and region are required."
                );
            }

            if (!zoneLookup.emplace(zone.name, zone.region).second) {
                throw std::invalid_argument(
                    "Duplicate availability zone: " + zone.name
                );
            }
        }

        std::unordered_set<std::string> resourceIds;

        for (const auto& resource : resources) {
            if (resource.id.empty() || resource.service.empty()) {
                throw std::invalid_argument(
                    "Resource ID and service are required."
                );
            }

            if (!resourceIds.insert(resource.id).second) {
                throw std::invalid_argument(
                    "Duplicate resource ID: " + resource.id
                );
            }

            if (validTypes().count(resource.type) == 0) {
                throw std::invalid_argument(
                    "Invalid resource type: " + resource.type
                );
            }

            if (!std::isfinite(resource.capacity) ||
                resource.capacity <= 0.0) {
                throw std::invalid_argument(
                    resource.id + ": capacity must be positive."
                );
            }

            auto it = zoneLookup.find(resource.zone);

            if (it == zoneLookup.end() ||
                it->second != resource.region) {
                throw std::invalid_argument(
                    resource.id + ": invalid region or availability zone."
                );
            }

            if (resource.type != "network" && resource.isPublic) {
                throw std::invalid_argument(
                    resource.id +
                    ": only network resources can be public."
                );
            }
        }
    }

public:
    CloudInfrastructureAnalyzer(
        std::vector<AvailabilityZone> zoneData,
        std::vector<CloudResource> resourceData
    ) : zones(std::move(zoneData)),
        resources(std::move(resourceData)) {
        validate();
    }

    void analyze() const {
        std::map<std::string, Metrics> regions;
        std::map<std::string, Metrics> services;
        std::map<std::string, int> typeCounts;

        for (const auto& resource : resources) {
            Metrics& region = regions[resource.region];
            Metrics& service = services[resource.service];

            region.resources++;
            region.zones.insert(resource.zone);
            service.zones.insert(resource.zone);

            typeCounts[resource.type]++;

            double* regionCapacity = nullptr;
            double* serviceCapacity = nullptr;

            if (resource.type == "compute") {
                regionCapacity = &region.compute;
                serviceCapacity = &service.compute;
            } else if (resource.type == "storage") {
                regionCapacity = &region.storage;
                serviceCapacity = &service.storage;
            } else {
                regionCapacity = &region.network;
                serviceCapacity = &service.network;
            }

            *regionCapacity += resource.capacity;
            *serviceCapacity += resource.capacity;

            if (resource.isPublic) {
                region.publicEndpoints++;
                service.publicEndpoints++;
            }
        }

        std::cout << "\n"
                  << std::string(65, '=') << "\n"
                  << "       CLOUD INFRASTRUCTURE FOOTPRINT REPORT\n"
                  << std::string(65, '=') << "\n";

        std::cout << "\nTotal resources: " << resources.size() << "\n";

        std::cout << "\nRESOURCE DISTRIBUTION\n";

        for (const auto& [type, count] : typeCounts) {
            std::cout << "  " << std::left << std::setw(12)
                      << type << ": " << count << "\n";
        }

        std::cout << "\nREGIONAL INFRASTRUCTURE\n";
        std::cout << std::fixed << std::setprecision(2);

        for (const auto& [name, data] : regions) {
            std::cout << "\nRegion: " << name << "\n"
                      << "  Resources:          " << data.resources << "\n"
                      << "  Availability zones: " << data.zones.size() << "\n"
                      << "  Compute capacity:   " << data.compute
                      << " vCPU\n"
                      << "  Storage capacity:   " << data.storage
                      << " GB\n"
                      << "  Network capacity:   " << data.network
                      << " Mbps\n"
                      << "  Public endpoints:   "
                      << data.publicEndpoints << "\n";
        }

        std::cout << "\nSERVICE AVAILABILITY ANALYSIS\n";

        for (const auto& [name, data] : services) {
            bool multiAZ = data.zones.size() >= 2 &&
                           data.compute > 0.0;

            std::cout << "\nService: " << name << "\n"
                      << "  Availability zones: " << data.zones.size()
                      << "\n"
                      << "  Compute deployment: "
                      << (multiAZ ? "MULTI-AZ" : "NOT MULTI-AZ")
                      << "\n"
                      << "  Compute: " << data.compute << " vCPU\n"
                      << "  Storage: " << data.storage << " GB\n"
                      << "  Network: " << data.network << " Mbps\n"
                      << "  Public endpoints: "
                      << data.publicEndpoints << "\n";
        }

        std::cout << "\n" << std::string(65, '=') << "\n";
    }
};

std::pair<std::vector<AvailabilityZone>,
          std::vector<CloudResource>> createSampleInfrastructure() {

    std::vector<AvailabilityZone> zones = {
        {"ap-south-1a", "ap-south-1"},
        {"ap-south-1b", "ap-south-1"},
        {"us-east-1a", "us-east-1"},
        {"us-east-1b", "us-east-1"}
    };

    std::vector<CloudResource> resources = {
        {"C001", "web-platform", "compute",
         "ap-south-1", "ap-south-1a", 8, false},

        {"C002", "web-platform", "compute",
         "ap-south-1", "ap-south-1b", 8, false},

        {"C003", "analytics", "compute",
         "us-east-1", "us-east-1a", 16, false},

        {"S001", "web-platform", "storage",
         "ap-south-1", "ap-south-1a", 500, false},

        {"S002", "web-platform", "storage",
         "ap-south-1", "ap-south-1b", 500, false},

        {"S003", "analytics", "storage",
         "us-east-1", "us-east-1a", 1000, false},

        {"N001", "web-platform", "network",
         "ap-south-1", "ap-south-1a", 1000, true},

        {"N002", "analytics", "network",
         "us-east-1", "us-east-1a", 500, false}
    };

    return {zones, resources};
}

int main() {
    try {
        auto [zones, resources] = createSampleInfrastructure();

        CloudInfrastructureAnalyzer analyzer(
            std::move(zones),
            std::move(resources)
        );

        analyzer.analyze();
        return 0;

    } catch (const std::exception& error) {
        std::cerr << "ERROR: " << error.what() << "\n";
        return 1;
    }
}
