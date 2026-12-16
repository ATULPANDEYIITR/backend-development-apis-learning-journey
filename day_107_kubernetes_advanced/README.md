# Kubernetes Advanced: Ingress, Autoscaling, Probes, Rolling Updates and Resource Limits

## 1. Project Overview

This project demonstrates advanced Kubernetes deployment management through five important operational capabilities:

1. Ingress configuration for external HTTP and HTTPS access.
2. Horizontal Pod Autoscaling (HPA) for dynamic replica management.
3. Liveness, readiness, and startup probes for application health management.
4. Rolling updates for controlled application deployment.
5. CPU and memory requests and limits for resource management.

The project provides six independent implementations:

- Python 3
- JavaScript (Node.js)
- C++17
- Java 17
- PostgreSQL
- README documentation

The implementations use the same example configuration and validation rules.

The Python, JavaScript, C++, and Java programs are configuration validators and operational simulators. They do not directly communicate with a Kubernetes cluster.

The PostgreSQL implementation stores configurations, enforces database constraints, and provides functions for calculating scaling recommendations and rolling update capacity.

## 2. Problem Statement

Modern Kubernetes applications require more than a basic Deployment resource.

Applications must be accessible externally, scale according to workload, recover from failures, maintain availability during deployments, and operate within defined resource boundaries.

Without appropriate configuration:

- Applications may become inaccessible through external traffic.
- Pods may receive more traffic before they are ready.
- Failed containers may continue running without recovery.
- Applications may experience unnecessary downtime during deployments.
- Containers may consume excessive CPU or memory.
- Scaling decisions may exceed available cluster capacity.

This project demonstrates how these operational requirements can be represented, validated, and simulated using multiple programming languages.

## 3. Architecture

The example application uses the following configuration:

| Component | Configuration |
|---|---|
| Deployment | advanced-web |
| Namespace | production |
| Initial replicas | 3 |
| Minimum replicas | 2 |
| Maximum replicas | 10 |
| CPU request | 250m |
| CPU limit | 1000m |
| Memory request | 256Mi |
| Memory limit | 512Mi |
| CPU scaling target | 70% |
| Memory scaling target | 75% |
| Maximum surge | 1 |
| Maximum unavailable | 1 |
| Ingress hostname | app.example.com |
| Service port | 8080 |
| TLS | Enabled |

### Architecture flow

External Client → Ingress Controller → Kubernetes Service → Application Pods

The HPA monitors resource utilization and adjusts the number of application replicas.

Kubernetes probes monitor application health and availability.

The Deployment controller manages rolling updates.

Container resource requests and limits define scheduling and resource consumption boundaries.

## 4. Ingress Configuration

Ingress provides HTTP and HTTPS routing to services inside a Kubernetes cluster.

The example configuration uses:

- Hostname: app.example.com
- Path: /
- Backend service: web-service
- Service port: 8080
- TLS: Enabled

Ingress requires an Ingress Controller, such as NGINX Ingress Controller, to implement routing.

The Ingress resource itself does not automatically provide an operational controller.

TLS configuration also requires an appropriate certificate and TLS Secret or certificate-management integration.

Important considerations:

- Use HTTPS for production traffic.
- Validate hostnames and routing paths.
- Restrict administrative endpoints.
- Configure appropriate request size and timeout limits.
- Use network policies where required.

## 5. Horizontal Pod Autoscaling

Horizontal Pod Autoscaling adjusts the number of replicas based on observed workload metrics.

The example configuration uses:

- Minimum replicas: 2
- Maximum replicas: 10
- CPU utilization target: 70%
- Memory utilization target: 75%

The recommended replica count is calculated using:

desired replicas = ceil(current replicas × observed utilization / target utilization)

For multiple metrics, the largest calculated recommendation is selected before applying minimum and maximum replica boundaries.

Example:

Current replicas = 3

CPU utilization = 85%

CPU target = 70%

CPU-based recommendation:

ceil(3 × 85 / 70) = 4

Memory utilization = 60%

Memory target = 75%

Memory-based recommendation:

ceil(3 × 60 / 75) = 3

Final recommendation = 4 replicas.

The calculation is a simplified HPA model. Actual Kubernetes HPA decisions include metric availability, tolerance, stabilization windows, scaling policies, and controller behavior.

For CPU utilization-based scaling, CPU requests must be configured appropriately.

Memory-based autoscaling should be evaluated carefully because memory usage may not decrease when additional replicas are created.

## 6. Kubernetes Health Probes

Kubernetes provides three major health probes.

### Liveness probe

Determines whether an application should be restarted.

Example endpoint:

/health/live

A failed liveness probe can cause Kubernetes to restart the container.

### Readiness probe

Determines whether an application can receive traffic.

Example endpoint:

/health/ready

A failed readiness probe removes the Pod from the set of ready service endpoints without necessarily restarting the container.

### Startup probe

Determines whether an application has completed its startup process.

Example endpoint:

/health/startup

Startup probes are particularly useful for applications with long initialization periods.

While a startup probe has not succeeded, Kubernetes does not execute the configured liveness and readiness probes.

Example configuration:

- Initial delay: 5 seconds
- Period: 10 seconds
- Timeout: 2 seconds
- Failure threshold: 30

Probe thresholds must reflect actual application startup and recovery behavior.

## 7. Rolling Updates

Rolling updates replace application Pods gradually.

The example uses:

- Desired replicas: 3
- Maximum surge: 1
- Maximum unavailable: 1

Maximum replicas during the update:

3 + 1 = 4

Minimum available replicas:

3 - 1 = 2

This configuration permits one additional Pod during the update while allowing one desired replica to be unavailable.

Important deployment considerations:

- Use readiness probes.
- Maintain sufficient cluster capacity.
- Configure a suitable termination grace period.
- Use PodDisruptionBudgets for applicable voluntary disruptions.
- Monitor deployment progress.
- Define an appropriate rollback strategy.

A PodDisruptionBudget does not replace Deployment rolling update settings.

The actual number of available Pods also depends on scheduling, readiness, and cluster conditions.

## 8. Resource Requests and Limits

Kubernetes uses resource requests and limits to control container resource allocation.

### CPU requests

CPU requests represent the amount of CPU resources requested for scheduling.

Example:

250m = 0.25 CPU cores.

### CPU limits

CPU limits establish the maximum CPU consumption allowed by the configured container limit.

Example:

1000m = 1 CPU core.

Containers exceeding their CPU quota may experience throttling.

### Memory requests

Memory requests influence Pod scheduling.

Example:

256Mi.

### Memory limits

Memory limits constrain container memory consumption.

Example:

512Mi.

A container exceeding its memory limit may be terminated with an out-of-memory condition.

Production workloads should use measured application requirements rather than arbitrary resource values.

## 9. Implementation Details

### Python

The Python implementation uses dataclasses to represent Kubernetes configuration components.

Main components:

- Probe
- ContainerResources
- Autoscaling
- RollingUpdate
- Ingress
- KubernetesConfiguration

The program supports loading configuration from a JSON file.

It performs validation and produces a structured JSON report.

It uses Python's standard library and does not require external dependencies.

### JavaScript

The JavaScript implementation uses ES6 classes, functions, strict mode, and Node.js filesystem support.

It validates configuration objects and supports JSON configuration files.

The implementation uses exceptions for invalid input and produces a JSON report.

### C++17

The C++ implementation uses:

- Structures
- Standard containers
- Lambda functions
- Exception handling
- Standard mathematical functions

It provides configuration validation and autoscaling calculations.

### Java 17

The Java implementation uses records to represent immutable configuration objects.

It provides independent validation methods for each Kubernetes component.

The implementation uses standard Java collections and exception handling.

### PostgreSQL

The SQL implementation creates a dedicated schema named kubernetes_lab.

It contains the following tables:

- deployments
- resources
- autoscaling
- probes
- ingress
- rolling_updates

It also provides:

- Database constraints
- Deployment validation trigger
- Replica calculation function
- Rolling update capacity function
- Deployment report view
- Example configuration records
- Demonstration queries

The schema uses foreign keys to maintain relationships between deployment configurations.

## 10. Execution Instructions

### Python 3

Save the Python implementation as:

kubernetes_advanced.py

Execute:

python kubernetes_advanced.py

To load a JSON configuration:

python kubernetes_advanced.py config.json

No external packages are required.

### JavaScript

Save the JavaScript implementation as:

kubernetes_advanced.js

Execute:

node kubernetes_advanced.js

The application uses Node.js built-in modules.

### C++17

Save the C++ implementation as:

kubernetes_advanced.cpp

Compile:

g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes_advanced.cpp -o kubernetes_advanced

Execute:

./kubernetes_advanced

On Windows PowerShell:

.\kubernetes_advanced.exe

### Java 17

Save the Java implementation as:

KubernetesAdvanced.java

Compile:

javac KubernetesAdvanced.java

Execute:

java KubernetesAdvanced

### PostgreSQL

Create a database:

createdb -U postgres kubernetes_lab

Execute the SQL script:

psql -U postgres -d kubernetes_lab -f kubernetes_advanced.sql

Inspect the deployment configuration:

SELECT * FROM kubernetes_lab.deployment_report;

Inspect the probes:

SELECT * FROM kubernetes_lab.probes;

Calculate the replica recommendation:

SELECT kubernetes_lab.calculate_replicas(
    3, 85, 60, 70, 75, 2, 10
);

Calculate rolling update capacity:

SELECT * FROM kubernetes_lab.calculate_rolling_capacity(
    3, 1, 1
);

## 11. Validation and Error Handling

The implementations validate the following conditions:

| Validation | Expected behavior |
|---|---|
| Invalid deployment name | Reject |
| Invalid namespace | Reject |
| Zero or negative replicas | Reject |
| CPU request above CPU limit | Reject |
| Memory request above memory limit | Reject |
| Invalid autoscaling boundaries | Reject |
| Utilization target outside 1–100% | Reject |
| Invalid ingress hostname | Reject |
| Invalid service port | Reject |
| Invalid probe path | Reject |
| Negative probe timing | Reject |
| Invalid rolling update settings | Reject |
| Negative resource utilization | Reject |

Additional considerations include:

- Missing configuration fields.
- Invalid JSON input.
- Invalid numeric values.
- Autoscaling boundary violations.
- Invalid rolling update combinations.
- Database referential integrity.

## 12. Complexity Analysis

Let:

- P = number of configured probes.
- C = number of configuration components.
- R = number of database records.

| Operation | Time complexity |
|---|---|
| Resource validation | O(1) |
| Probe validation | O(P) |
| Ingress validation | O(1) |
| Autoscaling calculation | O(1) |
| Rolling update calculation | O(1) |
| Complete configuration validation | O(C + P) |
| Deployment report retrieval | Depends on indexed database joins |

The in-memory configuration validation uses constant-time checks for individual fields.

The PostgreSQL report uses indexed primary and foreign keys for relational joins.

For large deployments, database indexing and query planning should be evaluated using actual workload measurements.

## 13. Production Kubernetes Considerations

The project demonstrates configuration management and validation, not a complete Kubernetes deployment.

A production implementation should include the following Kubernetes resources:

- Deployment
- Service
- Ingress
- HorizontalPodAutoscaler
- ConfigMap
- Secret
- PodDisruptionBudget
- NetworkPolicy
- ResourceQuota
- LimitRange

Additional production requirements include:

- An operational Ingress Controller.
- A configured Metrics Server or compatible metrics API.
- Appropriate RBAC permissions.
- TLS certificate management.
- Image vulnerability scanning.
- Container security contexts.
- Non-root container execution.
- Immutable container image tags.
- Deployment monitoring and alerting.
- Centralized application logging.
- Backup and disaster recovery procedures.

The Kubernetes API server and controllers remain responsible for applying and maintaining actual cluster resources.

## 14. Testing Recommendations

Test the implementations using the following scenarios:

1. Valid deployment with three replicas.
2. CPU utilization above the configured threshold.
3. Memory utilization above the configured threshold.
4. Replica count at the maximum boundary.
5. Replica count at the minimum boundary.
6. CPU request greater than CPU limit.
7. Memory request greater than memory limit.
8. Invalid probe endpoint.
9. Invalid ingress service port.
10. Rolling update with zero surge and all replicas unavailable.
11. Startup probe with a long failure threshold.
12. Invalid JSON configuration.
13. Missing PostgreSQL configuration records.
14. Duplicate ingress hostname and path.

For actual cluster-level testing, use a local Kubernetes environment such as Minikube or kind.

Validate deployed resources with:

kubectl get deployments

kubectl get pods

kubectl get services

kubectl get ingress

kubectl get hpa

kubectl describe deployment advanced-web -n production

kubectl rollout status deployment/advanced-web -n production

kubectl rollout history deployment/advanced-web -n production

## 15. Technical Conclusion

Advanced Kubernetes management requires coordinated configuration of network routing, workload scaling, application health, deployment availability, and container resources.

This project demonstrates these capabilities through five independent programming and database implementations.

The implementations provide a foundation for learning Kubernetes operational concepts, validating deployment parameters, understanding autoscaling decisions, and designing reliable application deployment configurations.
