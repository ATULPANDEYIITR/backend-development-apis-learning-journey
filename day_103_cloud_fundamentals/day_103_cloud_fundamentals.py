#!/usr/bin/env python3
"""
Cloud Fundamentals: Infrastructure Footprint Analyzer

Analyzes compute, storage, networking, regions, and availability zones.
Python 3 compatible. Uses only the standard library.
"""

from dataclasses import dataclass
from collections import defaultdict
from typing import Dict, List, Set


@dataclass(frozen=True)
class AvailabilityZone:
    name: str
    region: str


@dataclass(frozen=True)
class CloudResource:
    resource_id: str
    service: str
    resource_type: str
    region: str
    availability_zone: str
    capacity: float
    public: bool = False


class CloudInfrastructureAnalyzer:
    VALID_TYPES = {"compute", "storage", "network"}

    def __init__(self, zones: List[AvailabilityZone],
                 resources: List[CloudResource]):
        self.zones = zones
        self.resources = resources
        self.errors: List[str] = []
        self._validate()

    def _validate(self) -> None:
        zone_lookup: Dict[str, str] = {}
        resource_ids: Set[str] = set()

        for zone in self.zones:
            if not zone.name.strip() or not zone.region.strip():
                self.errors.append("Availability zone names and regions are required.")
                continue

            if zone.name in zone_lookup:
                self.errors.append(f"Duplicate availability zone: {zone.name}")
            else:
                zone_lookup[zone.name] = zone.region

        for resource in self.resources:
            if not resource.resource_id.strip():
                self.errors.append("Resource ID cannot be empty.")
                continue

            if resource.resource_id in resource_ids:
                self.errors.append(
                    f"Duplicate resource ID: {resource.resource_id}"
                )
            resource_ids.add(resource.resource_id)

            if resource.resource_type not in self.VALID_TYPES:
                self.errors.append(
                    f"{resource.resource_id}: invalid resource type."
                )

            if not resource.service.strip():
                self.errors.append(
                    f"{resource.resource_id}: service name is required."
                )

            if resource.region not in {
                zone.region for zone in self.zones
            }:
                self.errors.append(
                    f"{resource.resource_id}: unknown region."
                )

            if zone_lookup.get(resource.availability_zone) != resource.region:
                self.errors.append(
                    f"{resource.resource_id}: availability zone does not "
                    f"belong to region {resource.region}."
                )

            if resource.capacity <= 0:
                self.errors.append(
                    f"{resource.resource_id}: capacity must be positive."
                )

            if resource.resource_type != "network" and resource.public:
                self.errors.append(
                    f"{resource.resource_id}: only network resources "
                    "can be publicly exposed."
                )

    def analyze(self) -> Dict:
        if self.errors:
            raise ValueError("\n".join(self.errors))

        report = {
            "total_resources": len(self.resources),
            "regions": {},
            "resource_types": defaultdict(int),
            "services": defaultdict(lambda: {
                "compute_vcpu": 0.0,
                "storage_gb": 0.0,
                "network_mbps": 0.0,
                "availability_zones": set(),
                "public_endpoints": 0
            })
        }

        for resource in self.resources:
            report["resource_types"][resource.resource_type] += 1

            region = report["regions"].setdefault(
                resource.region,
                {
                    "availability_zones": set(),
                    "compute_vcpu": 0.0,
                    "storage_gb": 0.0,
                    "network_mbps": 0.0,
                    "public_endpoints": 0,
                    "resources": 0
                }
            )

            region["availability_zones"].add(
                resource.availability_zone
            )
            region["resources"] += 1

            service = report["services"][resource.service]
            service["availability_zones"].add(
                resource.availability_zone
            )

            if resource.resource_type == "compute":
                region["compute_vcpu"] += resource.capacity
                service["compute_vcpu"] += resource.capacity

            elif resource.resource_type == "storage":
                region["storage_gb"] += resource.capacity
                service["storage_gb"] += resource.capacity

            elif resource.resource_type == "network":
                region["network_mbps"] += resource.capacity
                service["network_mbps"] += resource.capacity

            if resource.public:
                region["public_endpoints"] += 1
                service["public_endpoints"] += 1

        return report

    @staticmethod
    def print_report(report: Dict) -> None:
        print("\n" + "=" * 65)
        print("          CLOUD INFRASTRUCTURE FOOTPRINT REPORT")
        print("=" * 65)

        print(f"\nTotal resources: {report['total_resources']}")

        print("\nRESOURCE DISTRIBUTION")
        for kind, count in sorted(report["resource_types"].items()):
            print(f"  {kind.title():12}: {count}")

        print("\nREGIONAL INFRASTRUCTURE")

        for region_name, data in sorted(report["regions"].items()):
            print(f"\nRegion: {region_name}")
            print(f"  Resources:          {data['resources']}")
            print(f"  Availability zones: {len(data['availability_zones'])}")
            print(f"  Compute capacity:   {data['compute_vcpu']:.2f} vCPU")
            print(f"  Storage capacity:   {data['storage_gb']:.2f} GB")
            print(f"  Network capacity:   {data['network_mbps']:.2f} Mbps")
            print(f"  Public endpoints:   {data['public_endpoints']}")

        print("\nSERVICE AVAILABILITY ANALYSIS")

        for service_name, data in sorted(report["services"].items()):
            zone_count = len(data["availability_zones"])
            resilient = zone_count >= 2 and data["compute_vcpu"] > 0

            print(f"\nService: {service_name}")
            print(f"  Availability zones: {zone_count}")
            print(
                "  Compute deployment: "
                + ("MULTI-AZ" if resilient else "NOT MULTI-AZ")
            )
            print(f"  Compute: {data['compute_vcpu']:.2f} vCPU")
            print(f"  Storage: {data['storage_gb']:.2f} GB")
            print(f"  Network: {data['network_mbps']:.2f} Mbps")
            print(f"  Public endpoints: {data['public_endpoints']}")

        print("\n" + "=" * 65)


def create_sample_infrastructure():
    zones = [
        AvailabilityZone("ap-south-1a", "ap-south-1"),
        AvailabilityZone("ap-south-1b", "ap-south-1"),
        AvailabilityZone("us-east-1a", "us-east-1"),
        AvailabilityZone("us-east-1b", "us-east-1"),
    ]

    resources = [
        CloudResource("C001", "web-platform", "compute",
                      "ap-south-1", "ap-south-1a", 8),
        CloudResource("C002", "web-platform", "compute",
                      "ap-south-1", "ap-south-1b", 8),
        CloudResource("C003", "analytics", "compute",
                      "us-east-1", "us-east-1a", 16),
        CloudResource("S001", "web-platform", "storage",
                      "ap-south-1", "ap-south-1a", 500),
        CloudResource("S002", "web-platform", "storage",
                      "ap-south-1", "ap-south-1b", 500),
        CloudResource("S003", "analytics", "storage",
                      "us-east-1", "us-east-1a", 1000),
        CloudResource("N001", "web-platform", "network",
                      "ap-south-1", "ap-south-1a", 1000, True),
        CloudResource("N002", "analytics", "network",
                      "us-east-1", "us-east-1a", 500, False),
    ]

    return zones, resources


def main():
    try:
        zones, resources = create_sample_infrastructure()
        analyzer = CloudInfrastructureAnalyzer(zones, resources)
        report = analyzer.analyze()
        analyzer.print_report(report)

    except (ValueError, TypeError, AttributeError) as exc:
        print(f"ERROR: {exc}")
        raise SystemExit(1)


if __name__ == "__main__":
    main()
