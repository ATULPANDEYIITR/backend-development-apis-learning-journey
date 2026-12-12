# Cloud Fundamentals: Infrastructure Footprint Analyzer

## 1. Project Overview

This project demonstrates five essential cloud computing concepts:

1. Compute
2. Storage
3. Networking
4. Regions
5. Availability Zones

It implements an infrastructure inventory and analysis system using five technologies:

- Python 3
- JavaScript (Node.js)
- C++17
- Java 17
- PostgreSQL

Every implementation solves the same problem independently.

The system analyzes a sample cloud infrastructure distributed across two regions and four availability zones.

## 2. Problem Statement

Cloud infrastructure consists of interconnected computing, storage, and networking resources.

Organizations need to understand:

- How much compute capacity is deployed.
- How much storage is provisioned.
- What networking capacity is available.
- Which geographical regions host resources.
- How resources are distributed across availability zones.
- Which services have compute deployments in multiple availability zones.
- How many network resources are publicly exposed.

The objective is to build a cloud infrastructure analyzer that validates resource placement and generates regional and service-level reports.

## 3. Cloud Computing Fundamentals

### 3.1 Compute

Compute provides processing capabilities for applications and workloads.

Examples:

- Virtual machines
- Cloud instances
- Containers
- Kubernetes nodes
- Serverless functions

In this project, compute capacity is represented in virtual CPUs (vCPU).

### 3.2 Storage

Cloud storage provides persistent data storage.

Common storage categories include:

- Object storage
- Block storage
- File storage
- Archive storage

This project represents storage capacity in gigabytes (GB).

### 3.3 Networking

Cloud networking connects infrastructure resources and external users.

Important networking components include:

- Virtual private clouds
- Subnets
- Routing tables
- Internet gateways
- Load balancers
- Firewalls
- Network interfaces

This project represents network capacity in megabits per second (Mbps).

A public network resource is identified separately to support basic exposure reporting.

### 3.4 Regions

A cloud region represents a geographical area containing cloud infrastructure.

Examples:

- Asia Pacific South
- United States East
- Europe West

Regions support geographical distribution, data residency, latency management, and disaster recovery planning.

### 3.5 Availability Zones

An availability zone is an isolated infrastructure location within a cloud region.

Multiple availability zones help reduce the impact of localized infrastructure failures.

A service with compute instances in at least two availability zones is classified as MULTI-AZ by this project.

This classification measures placement only. It does not establish actual high availability or automatic failover.

## 4. Sample Infrastructure

The demonstration contains two regions.

### Region 1: ap-south-1

Location: Asia Pacific South.

Availability zones:

- ap-south-1a
- ap-south-1b

Resources:

| Resource | Type | Capacity | Availability Zone |
|---|---|---:|---|
| C001 | Compute | 8 vCPU | ap-south-1a |
| C002 | Compute | 8 vCPU | ap-south-1b |
| S001 | Storage | 500 GB | ap-south-1a |
| S002 | Storage | 500 GB | ap-south-1b |
| N001 | Network | 1000 Mbps | ap-south-1a |

### Region 2: us-east-1

Location: United States East.

Availability zones:

- us-east-1a
- us-east-1b

Resources:

| Resource | Type | Capacity | Availability Zone |
|---|---|---:|---|
| C003 | Compute | 16 vCPU | us-east-1a |
| S003 | Storage | 1000 GB | us-east-1a |
| N002 | Network | 500 Mbps | us-east-1a |

Total inventory:

- 8 resources
- 3 compute resources
- 3 storage resources
- 2 network resources
- 2 regions
- 4 availability zones

## 5. Implementation Architecture

Each implementation follows the same logical workflow.

1. Initialize cloud regions.
2. Register availability zones.
3. Register cloud resources.
4. Validate resource identifiers.
5. Validate resource types.
6. Validate capacity values.
7. Validate region and availability-zone relationships.
8. Calculate regional infrastructure capacity.
9. Calculate service-level infrastructure capacity.
10. Identify multi-AZ compute deployments.
11. Identify publicly exposed network resources.
12. Generate reports.

### 5.1 Python

Implementation features:

- Dataclasses for structured infrastructure records.
- Dictionaries for regional aggregation.
- Sets for availability-zone tracking.
- Type annotations.
- Exception-based validation.
- Standard-library-only dependencies.

Execution:

    python cloud_analyzer.py

### 5.2 JavaScript

Implementation features:

- ES6 classes.
- JavaScript Map and Set collections.
- Object-based infrastructure records.
- Strict mode.
- Input validation.
- Structured exception handling.

Requirements:

- Node.js 18 or later.

Execution:

    node cloud_analyzer.js

### 5.3 C++17

Implementation features:

- Structures for infrastructure records.
- STL maps and sets.
- Unordered containers for efficient lookup.
- Const-correct analysis methods.
- Exception handling.
- Smart use of references and standard containers.

Compile:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic cloud_analyzer.cpp -o cloud_analyzer

Run:

    ./cloud_analyzer

On Windows:

    cloud_analyzer.exe

### 5.4 Java 17

Implementation features:

- Java records.
- Encapsulation.
- HashMap and TreeMap collections.
- HashSet-based uniqueness validation.
- Immutable inventory lists.
- Switch expressions.
- Exception handling.

Save the Java implementation as:

    CloudInfrastructureAnalyzer.java

Compile:

    javac CloudInfrastructureAnalyzer.java

Run:

    java CloudInfrastructureAnalyzer

### 5.5 PostgreSQL

The SQL implementation creates:

- cloud_regions
- availability_zones
- cloud_resources

It also creates three reporting views:

- resource_distribution_report
- regional_infrastructure_report
- service_availability_report

Database features:

- Primary keys.
- Foreign keys.
- Unique constraints.
- Check constraints.
- Referential integrity.
- Indexes.
- Filtered aggregate functions.
- Transaction management.
- Reusable reporting views.

Execution:

    psql -U postgres -d cloud_database -f cloud_analyzer.sql

The database must exist before running the script.

## 6. Expected Analysis Results

### 6.1 Resource Distribution

| Resource Type | Count |
|---|---:|
| Compute | 3 |
| Storage | 3 |
| Network | 2 |
| Total | 8 |

### 6.2 Regional Capacity

| Metric | ap-south-1 | us-east-1 |
|---|---:|---:|
| Compute | 16 vCPU | 16 vCPU |
| Storage | 1000 GB | 1000 GB |
| Network | 1000 Mbps | 500 Mbps |
| Resources | 5 | 3 |
| Public endpoints | 1 | 0 |

### 6.3 Service Availability

| Service | Availability Zones | Compute Capacity | Status |
|---|---:|---:|---|
| web-platform | 2 | 16 vCPU | MULTI-AZ |
| analytics | 1 | 16 vCPU | NOT MULTI-AZ |

The analytics service has resources in only one availability zone despite its region having two registered zones.

## 7. Input Validation and Security

The implementations enforce the following validation rules:

### Resource Identification

- Resource IDs cannot be empty.
- Resource IDs must be unique.
- Service names cannot be empty.

### Resource Types

Only these resource types are accepted:

- compute
- storage
- network

### Capacity Validation

- Capacity must be greater than zero.
- Non-finite numeric values are rejected where supported.
- Negative capacity values are rejected.

### Regional Validation

- Every resource must reference a registered region.
- Every resource must reference an existing availability zone.
- The selected availability zone must belong to the specified region.

### Network Exposure

- Public exposure is tracked only for network resources.
- Non-network resources cannot be marked as publicly exposed.

### Database Security

The PostgreSQL implementation uses:

- Referential integrity.
- Database constraints.
- Typed columns.
- Restricted deletion of referenced regions and zones.
- Explicit transactions.

For production deployment, database credentials should be stored in environment variables or a secrets manager.

Additional controls should include least-privilege database roles, network segmentation, encryption, access logging, and firewall policies.

## 8. Complexity Analysis

Let:

- R = number of cloud resources.
- Z = number of availability zones.
- S = number of services.
- G = number of regions.

### Validation

Building zone and resource lookup structures requires:

- Time: O(Z + R) expected.
- Space: O(Z + R).

### Infrastructure Aggregation

Each resource is processed once.

- Time: O(R) expected with hash-based aggregation.
- Space: O(G + S + Z).

The C++ implementation uses ordered maps and sets for deterministic reporting, resulting in O(R log R) worst-case aggregation overhead.

The JavaScript and Python implementations use hash-based collections for expected O(R) aggregation.

The PostgreSQL implementation uses relational aggregation. Its execution cost depends on table size, available indexes, and query-planner decisions.

## 9. Important Technical Considerations

### Multi-AZ Does Not Guarantee High Availability

The project checks whether compute resources exist in multiple availability zones.

Actual high availability also requires:

- Load balancing.
- Health checks.
- Automatic failover.
- Application redundancy.
- Replicated data.
- Fault-tolerant networking.
- Monitoring and alerting.

### Storage Distribution Does Not Prove Replication

Two storage resources in separate availability zones do not necessarily contain identical data.

Production systems must separately verify storage replication, consistency, backup policies, and recovery objectives.

### Public Exposure Does Not Prove Vulnerability

A public network endpoint is not automatically insecure.

Its security depends on firewall rules, authentication, encryption, access controls, and exposed services.

### Regional Redundancy

Deploying resources across multiple regions can improve disaster recovery capabilities.

A complete disaster recovery solution requires data replication, recovery procedures, tested failover, and defined recovery time and recovery point objectives.

### Capacity Units

The demonstration uses:

- vCPU for compute.
- GB for storage.
- Mbps for networking.

These are inventory measurements, not actual utilization measurements or guaranteed cloud-provider performance.

## 10. Testing Scenarios

The following scenarios can be used to extend or test the implementations:

| Test | Expected Result |
|---|---|
| Duplicate resource ID | Validation failure |
| Unknown availability zone | Validation failure |
| Incorrect region-zone mapping | Validation failure |
| Zero compute capacity | Validation failure |
| Negative storage capacity | Validation failure |
| Invalid resource type | Validation failure |
| Public compute resource | Validation failure |
| Compute in two availability zones | MULTI-AZ |
| Compute in one availability zone | NOT MULTI-AZ |
| Public network endpoint | Included in exposure count |
| Multiple services in one region | Separate service reports |

## 11. Learning Outcomes

After completing this project, learners should understand:

1. Fundamental cloud infrastructure components.
2. The difference between compute, storage, and networking.
3. The geographical organization of cloud regions.
4. Availability-zone-based deployment.
5. Basic multi-AZ architecture analysis.
6. Resource inventory management.
7. Infrastructure validation.
8. Relational database modeling.
9. Aggregation and reporting.
10. Implementation of identical business logic across five technologies.

## 12. Future Extensions

Possible improvements include:

- AWS, Microsoft Azure, and Google Cloud inventory integration.
- Real-time cloud resource discovery.
- Kubernetes cluster inventory.
- Virtual machine utilization monitoring.
- Object storage and block storage classification.
- VPC and subnet analysis.
- Public IP and security group auditing.
- Cross-region disaster recovery analysis.
- Cloud cost estimation.
- Reserved instance utilization.
- Infrastructure-as-Code integration.
- Terraform state analysis.
- Cloud security posture management.
- Interactive infrastructure dashboards.
- Automated availability and compliance reporting.

## 13. Project Conclusion

This project provides a practical introduction to cloud fundamentals through a working infrastructure analysis system.

It demonstrates how compute, storage, networking, regions, and availability zones can be represented, validated, aggregated, and analyzed using Python, JavaScript, C++17, Java 17, and PostgreSQL.

All five implementations use the same sample infrastructure and business rules while following their respective language and database conventions.
