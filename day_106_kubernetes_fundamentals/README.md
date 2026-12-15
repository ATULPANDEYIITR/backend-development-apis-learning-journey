# Kubernetes Fundamentals

## 1. Project Overview

This project demonstrates the fundamental concepts of Kubernetes through six independent implementations:

1. Pods
2. Deployments
3. Services
4. Namespaces
5. ConfigMaps
6. Secrets

The implementations use Python, JavaScript, C++17, Java 17 and PostgreSQL.

The project provides a simplified Kubernetes resource management simulator. It demonstrates how resources are created, organized, associated and managed.

The simulators do not communicate with a real Kubernetes cluster. They model important Kubernetes resource relationships in memory or relational database tables.

## 2. Problem Statement

Containerized applications require an orchestration system to manage application instances, maintain availability, organize workloads, provide network access and manage configuration.

Kubernetes addresses these requirements through several resource types.

The objective is to implement a simplified resource management system that can:

- Create and manage namespaces.
- Create standalone pods.
- Create deployments with configurable replica counts.
- Scale deployments up and down.
- Create services that select matching pods.
- Discover service endpoints.
- Store application configuration in ConfigMaps.
- Store sensitive configuration in Secrets.
- Validate resource names and configurations.
- Prevent duplicate resource creation.
- Maintain namespace-level resource isolation.

## 3. Kubernetes Concepts

### 3.1 Pods

A Pod is the smallest deployable unit in Kubernetes.

It represents one or more containers sharing network and storage resources.

Each pod in this project contains:

- Pod name.
- Namespace.
- Container image.
- Labels.
- Runtime status.
- Optional ConfigMap reference.
- Optional Secret reference.

Example:

    kubectl run nginx --image=nginx:1.27

### 3.2 Deployments

A Deployment manages application replicas through ReplicaSets.

It maintains the desired number of application pods and supports scaling and rolling updates.

The simulator supports:

- Deployment creation.
- Replica management.
- Scaling up.
- Scaling down.
- Pod generation.

Example:

    kubectl create deployment web --image=nginx:1.27

Scale to four replicas:

    kubectl scale deployment web --replicas=4

### 3.3 Services

A Service provides a stable network endpoint for accessing selected pods.

The simulator supports three service types:

- ClusterIP: Internal cluster communication.
- NodePort: Access through a node port.
- LoadBalancer: External load-balancer integration.

Service endpoint discovery uses label selectors.

Example:

    kubectl expose deployment web --port=80 --target-port=80

### 3.4 Namespaces

Namespaces logically separate Kubernetes resources inside a cluster.

They support resource organization, access control and administrative separation.

The project initializes:

- default
- production

Resources are identified using namespace/resource-name combinations.

Example:

    kubectl create namespace production

### 3.5 ConfigMaps

ConfigMaps store non-sensitive application configuration.

Typical examples include:

- Application environment.
- Logging configuration.
- Feature flags.
- Application settings.

Example:

    kubectl create configmap app-config \
      --from-literal=APP_ENV=production

ConfigMaps are not designed for confidential information.

### 3.6 Secrets

Kubernetes Secrets store sensitive configuration such as credentials and API keys.

Typical examples include:

- API credentials.
- Database passwords.
- Authentication tokens.
- TLS certificates.

Example:

    kubectl create secret generic app-secret \
      --from-literal=API_KEY=example-value

Kubernetes Secret objects are not automatically secure merely because their data is Base64 encoded.

Production deployments should use encryption at rest, restricted RBAC permissions, secure delivery mechanisms and external secret-management solutions.

## 4. Project Architecture

The project uses the following logical relationships:

Namespace
    |
    +-- Deployment
    |      |
    |      +-- Pod 1
    |      +-- Pod 2
    |      +-- Pod 3
    |      +-- Pod 4
    |
    +-- Service
    |      |
    |      +-- Selects matching pods
    |
    +-- ConfigMap
    |
    +-- Secret

A namespace owns its deployments, pods, services, ConfigMaps and Secrets.

A Deployment maintains its desired replica count.

A Service identifies matching pods through labels and selectors.

ConfigMaps and Secrets provide application configuration.

## 5. Implementation Details

### Python

File: kubernetes_fundamentals.py

Features:

- Dataclasses for resource models.
- Dictionaries for resource storage.
- Namespace validation.
- Deployment scaling.
- Service endpoint discovery.
- JSON summary generation.
- Exception handling.

Run:

    python kubernetes_fundamentals.py

### JavaScript

File: kubernetes_fundamentals.js

Features:

- ES6 classes.
- Map-based resource storage.
- Object-based labels and configuration.
- Deployment replica management.
- Service selector matching.
- Exception handling.
- JSON output.

Run:

    node kubernetes_fundamentals.js

Requirement:

    Node.js 18 or newer.

### C++17

File: kubernetes_fundamentals.cpp

Features:

- Structures for Kubernetes resources.
- STL maps and vectors.
- Regular-expression validation.
- Reference-based resource management.
- Deployment scaling.
- Service endpoint discovery.
- Exception handling.

Compile:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic kubernetes_fundamentals.cpp -o kubernetes_fundamentals

Run:

    ./kubernetes_fundamentals

On Windows:

    kubernetes_fundamentals.exe

### Java 17

File: KubernetesFundamentals.java

Features:

- Java records.
- Object-oriented resource modeling.
- LinkedHashMap resource storage.
- Immutable configuration snapshots.
- Deployment scaling.
- Stream-based label matching.
- Exception handling.

Compile:

    javac KubernetesFundamentals.java

Run:

    java KubernetesFundamentals

Requirement:

    Java 17 or newer.

### PostgreSQL

File: kubernetes_fundamentals.sql

Features:

- Dedicated database schema.
- Relational resource modeling.
- Primary and foreign keys.
- Resource validation constraints.
- JSONB labels and selectors.
- Deployment scaling function.
- Service endpoint view.
- Masked Secret view.
- Database indexes.
- Transactional sample data.

Execute:

    psql -U postgres -d postgres -f kubernetes_fundamentals.sql

The database user must have sufficient permissions to create schemas, tables, functions, indexes and views.

The script uses PostgreSQL's built-in SHA-256 functionality for demonstration data. This is not a production-grade Secret management strategy.

## 6. Sample Execution Workflow

The sample workflow follows these steps:

1. Initialize default and production namespaces.
2. Create a ConfigMap in production.
3. Create a Secret in production.
4. Create a standalone Pod in default.
5. Create a web Deployment with three replicas.
6. Create a ClusterIP Service.
7. Scale the Deployment to four replicas.
8. Discover matching Service endpoints.
9. Display resource information.

Expected logical result:

Namespaces:
    default
    production

Standalone Pod:
    standalone-pod

Deployment:
    web

Desired replicas:
    4

Generated pods:
    web-0
    web-1
    web-2
    web-3

Service:
    web-service

Service endpoints:
    web-0
    web-1
    web-2
    web-3

ConfigMap:
    app-config

Secret:
    app-secret

Secret values are masked in displayed summaries.

## 7. Input Validation

The implementations enforce the following validation rules:

### Resource Names

- Names must contain lowercase alphanumeric characters and hyphens.
- Names must begin and end with an alphanumeric character.
- Maximum name length is 63 characters.

### Deployment Replicas

- Replica count must be an integer.
- Minimum replica count is zero.
- Maximum replica count is 100.

### Service Ports

- Port numbers must be between 1 and 65535.
- Target ports must be between 1 and 65535.

### Resource Relationships

- Resources must reference existing namespaces.
- Pods cannot reference nonexistent ConfigMaps.
- Pods cannot reference nonexistent Secrets.
- Duplicate resource names within the same namespace are rejected.
- Services require non-empty selectors.

## 8. Security Considerations

The project demonstrates basic security-conscious resource management.

Important considerations:

1. Secrets must not be printed in application logs.
2. Kubernetes RBAC should restrict Secret access.
3. Encryption at rest should be enabled.
4. Production workloads should use dedicated service accounts.
5. Container images should be scanned for vulnerabilities.
6. Images should preferably use immutable digests.
7. Network policies should restrict unnecessary communication.
8. Resource quotas should prevent excessive consumption.
9. Admission policies should enforce security requirements.
10. Sensitive configuration should be supplied through secure mechanisms.

The in-memory simulators mask Secret values in their summaries but retain demonstration values in memory.

The PostgreSQL implementation stores SHA-256 digests rather than plaintext Secret values. A plain hash is not a complete solution for managing real credentials.

## 9. Testing and Validation

The following scenarios should be tested:

### Namespace Tests

- Create a valid namespace.
- Reject an invalid namespace name.
- Reject duplicate namespace creation.
- Reject resources referencing nonexistent namespaces.

### Pod Tests

- Create a valid Pod.
- Reject duplicate Pod names.
- Reject an empty container image.
- Reject missing ConfigMaps.
- Reject missing Secrets.

### Deployment Tests

- Create a Deployment with three replicas.
- Scale from three to four replicas.
- Scale from four to one replica.
- Scale to zero replicas.
- Reject negative replica counts.
- Reject replica counts above 100.

### Service Tests

- Create a ClusterIP Service.
- Match pods using labels.
- Verify that pods from other namespaces are excluded.
- Verify that non-running pods are excluded.
- Reject invalid port numbers.
- Reject unsupported Service types.

### ConfigMap Tests

- Create a ConfigMap.
- Reject empty configuration data.
- Reject duplicate ConfigMaps.
- Verify namespace isolation.

### Secret Tests

- Create a Secret.
- Verify that displayed values are masked.
- Reject empty Secret data.
- Verify namespace isolation.

## 10. Complexity Analysis

Let:

- N = number of namespaces.
- P = number of pods.
- D = number of deployments.
- S = number of services.
- R = desired deployment replica count.
- L = number of labels in a selector.

| Operation | Expected complexity |
|---|---|
| Namespace lookup | O(1) average in hash maps |
| Pod creation | O(1) average in hash maps |
| ConfigMap creation | O(1) average in hash maps |
| Secret creation | O(1) average in hash maps |
| Deployment lookup | O(1) average in hash maps |
| Deployment scaling | O(R) for generated or removed replicas |
| Service endpoint discovery | O(P × L) |
| Cluster summary | O(N + P + D + S) plus endpoint discovery |

The Python and JavaScript implementations use hash-based collections.

The Java implementation uses LinkedHashMap, providing predictable insertion-order iteration with expected constant-time lookup.

The C++ implementation uses std::map, which provides logarithmic lookup and insertion.

The PostgreSQL implementation uses relational indexes and JSONB indexing to support resource retrieval and selector matching.

Actual PostgreSQL query performance depends on table size, indexing, query planning and database configuration.

## 11. Technical Limitations

This project is an educational simulator, not a replacement for Kubernetes.

It does not implement:

- Actual container execution.
- Kubernetes API server communication.
- Container runtime management.
- Scheduling across worker nodes.
- ReplicaSet controllers.
- Automatic health checks.
- Liveness and readiness probes.
- Rolling updates.
- Persistent volumes.
- Ingress controllers.
- Network plugins.
- Horizontal Pod Autoscaling.
- Kubernetes RBAC enforcement.
- Actual service networking.
- Kubernetes reconciliation loops.

Deployment scaling directly creates or removes simulated Pod records.

Real Kubernetes uses controllers and reconciliation loops to continuously compare desired and actual states.

## 12. Running Against a Real Kubernetes Cluster

To inspect an existing cluster:

    kubectl cluster-info

List nodes:

    kubectl get nodes

List namespaces:

    kubectl get namespaces

Create a namespace:

    kubectl create namespace production

Create a deployment:

    kubectl create deployment web --image=nginx:1.27 --replicas=3

Expose the deployment:

    kubectl expose deployment web --port=80 --target-port=80 --type=ClusterIP

List pods:

    kubectl get pods -n production

List deployments:

    kubectl get deployments -n production

List services:

    kubectl get services -n production

Create a ConfigMap:

    kubectl create configmap app-config \
      --from-literal=APP_ENV=production \
      -n production

Create a Secret:

    kubectl create secret generic app-secret \
      --from-literal=API_KEY=example-value \
      -n production

Inspect resources:

    kubectl get all -n production

Delete the demonstration resources:

    kubectl delete deployment web -n production

    kubectl delete service web -n production

    kubectl delete configmap app-config -n production

    kubectl delete secret app-secret -n production

    kubectl delete namespace production

The final namespace deletion removes its remaining namespaced resources.

## 13. Learning Outcomes

After completing this project, learners should understand:

- How Kubernetes organizes application workloads.
- The difference between Pods and Deployments.
- How Deployments maintain replica counts.
- How Services discover application instances.
- Why namespaces are important.
- How ConfigMaps separate configuration from application code.
- How Secrets handle sensitive configuration.
- How resource relationships can be represented programmatically.
- How PostgreSQL can model orchestration metadata.
- How Kubernetes concepts translate into different programming languages.

## 14. Conclusion

Kubernetes Fundamentals provides a practical foundation for understanding container orchestration.

The five programming implementations demonstrate resource management using different programming paradigms, while the PostgreSQL implementation demonstrates relational modeling and database constraints.

The project establishes a foundation for subsequent work involving ReplicaSets, rolling updates, health probes, persistent storage, ingress, RBAC, autoscaling and Kubernetes API integration.
