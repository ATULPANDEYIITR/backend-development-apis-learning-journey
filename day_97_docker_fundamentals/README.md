# Docker Fundamentals: Images, Containers, Dockerfiles, Volumes, and Networks

## 1. Technical Scope

Docker provides an application packaging and execution model based on operating-system-level isolation. It allows applications and their dependencies to be distributed as images and executed as containers.

This project models five central Docker concepts:

- Images: reusable, immutable application templates.
- Containers: running or stopped instances of images.
- Dockerfiles: declarative instructions for constructing images.
- Volumes: persistent storage independent of container lifecycle.
- Networks: communication mechanisms connecting containers and other endpoints.

The implementations use five different engineering perspectives:

| Implementation | Engineering perspective |
|---|---|
| Python | Resource simulation and repository-style inventory management |
| JavaScript | Asynchronous events and container lifecycle orchestration |
| C++17 | Resource ownership, state transitions, and connectivity evaluation |
| Java 17 | Enterprise deployment policies and domain modeling |
| PostgreSQL | Relational infrastructure inventory and lifecycle auditing |

The examples represent an inventory application consisting of an application service, a database service, and a web-facing component.

## 2. Docker Architecture

Docker separates image construction, container execution, and resource management.

The principal architecture contains:

- Docker Client: accepts commands from users or automation.
- Docker Engine: manages images, containers, networks, and volumes.
- Docker daemon: performs container and resource operations.
- Container runtime: manages container execution and isolation.
- Image registry: stores and distributes images.
- Container filesystem: provides a writable layer above the image layers.

A simplified workflow is:

    Dockerfile
        |
        v
    Image Build
        |
        v
    Image Layers
        |
        v
    Image Registry
        |
        v
    Docker Engine
        |
        v
    Container Creation
        |
        +------> Volume Mounts
        |
        +------> Network Connections
        |
        v
    Application Execution
        |
        v
    Monitoring and Lifecycle Management

Docker images and containers are different resource types. An image is a reusable template. A container is an instance created from that template.

## 3. Docker Images

A Docker image is a read-only template used to create containers.

Images contain application files, dependencies, metadata, and filesystem layers. Images are commonly identified using a repository name and tag.

Example image reference:

`nginx:1.27-alpine`

This reference contains:

| Component | Meaning |
|---|---|
| `nginx` | Image repository |
| `1.27-alpine` | Image tag |
| Registry | Source from which the image is retrieved |

An image can be identified more precisely using its cryptographic digest.

### 3.1 Image layers

Docker images generally use a layered filesystem.

Each applicable Dockerfile instruction contributes to the image construction process. The resulting layers can be reused when the build cache is valid.

For example:

    Base Image
        |
        v
    Application Dependencies
        |
        v
    Application Files
        |
        v
    Final Image

Layer caching reduces unnecessary rebuilding.

A change to an early instruction may invalidate subsequent cached layers. Placing relatively stable dependency instructions before frequently changing application files can improve build efficiency.

### 3.2 Image tags and digests

Tags provide human-readable image references.

Examples:

- `inventory-api:1.0`
- `inventory-api:2.1.0`
- `nginx:1.27-alpine`

Tags are not inherently immutable. A registry administrator or publishing process can update the image associated with a tag.

Digests identify specific image content. Digest-based references are useful when reproducible deployment and supply-chain verification are important.

The implementations store image names, tags, identifiers, and base-image information.

### 3.3 Image security

Image security involves:

- Using trusted base images.
- Selecting maintained image versions.
- Scanning for known vulnerabilities.
- Avoiding unnecessary packages.
- Verifying image signatures where supported.
- Using non-root users where practical.
- Avoiding embedded credentials.
- Restricting image distribution permissions.

The PostgreSQL model includes signature and deprecation fields for operational policy evaluation.

## 4. Dockerfiles

A Dockerfile is a text file containing instructions used to construct an image.

The implementations support these common instructions:

| Instruction | Purpose |
|---|---|
| `FROM` | Selects the base image |
| `WORKDIR` | Sets the working directory |
| `COPY` | Copies files into the image |
| `RUN` | Executes a command during image construction |
| `ENV` | Defines environment variables |
| `EXPOSE` | Documents an application listening port |
| `CMD` | Defines the default container command |
| `ENTRYPOINT` | Defines the primary executable |
| `USER` | Selects the execution identity |

### 4.1 Dockerfile example

    FROM python:3.13-slim
    WORKDIR /app
    COPY requirements.txt .
    RUN python -m pip install --no-cache-dir flask
    COPY . .
    ENV APP_ENV=production
    EXPOSE 8000
    CMD ["python", "app.py"]

This example:

1. Selects a Python base image.
2. Creates an application working directory.
3. Copies dependency information.
4. Installs the application dependency.
5. Copies application files.
6. Sets an environment variable.
7. Documents the application port.
8. Defines the default execution command.

The `EXPOSE` instruction does not publish a port automatically. Port publishing is configured when a container is created or through an orchestration configuration.

### 4.2 Build context

The build context is the set of files made available to the Docker build process.

A large build context increases transfer and processing overhead.

A `.dockerignore` file can exclude unnecessary content such as:

- `.git`
- Local virtual environments.
- Temporary files.
- Build outputs.
- Local secrets.
- Dependency caches.

Sensitive information should not be copied into image layers. Build secrets should use supported build-secret mechanisms rather than ordinary build arguments or permanent environment variables.

### 4.3 Dockerfile validation

The Python and JavaScript implementations validate supported instructions and require a `FROM` instruction.

These validators demonstrate instruction parsing and build-layer representation. They do not implement the complete Dockerfile grammar or perform an actual image build.

A real Docker build also requires a Docker Engine or compatible build service, a valid build context, dependency availability, and appropriate permissions.

## 5. Containers

A container is an isolated execution instance created from an image.

Containers have their own lifecycle and writable filesystem layer.

The model uses these principal states:

| State | Meaning |
|---|---|
| Created | Container resource has been created |
| Running | Container is executing |
| Stopped | Container execution has ended |
| Paused | Container processes are suspended |
| Restarting | Container is undergoing a restart operation |
| Removed | Container resource has been deleted |

### 5.1 Container lifecycle

A typical lifecycle is:

    Image
      |
      v
    Create Container
      |
      v
    Start
      |
      v
    Running
      |
      +------> Stop
      |           |
      |           v
      |         Stopped
      |           |
      |           +------> Start
      |           |
      |           +------> Remove
      |
      +------> Restart

A removed container cannot be started again.

Creating another container from the same image produces a new container instance.

### 5.2 Container isolation

Containers share the host operating-system kernel while maintaining separate process and resource environments.

Linux container isolation commonly relies on:

- Namespaces for process, network, mount, and other isolation.
- Control groups for resource accounting and limits.
- Linux capabilities for restricting privileged operations.
- Seccomp for restricting system calls.
- Filesystem isolation for container-specific filesystem views.

Containers are not equivalent to virtual machines. Virtual machines generally run a separate guest operating system, whereas ordinary Linux containers share the host kernel.

### 5.3 Environment variables

Environment variables configure application behavior without requiring separate application images for every configuration.

Examples include:

- `APP_ENV=production`
- `APP_PORT=8000`
- `DATABASE_NAME=inventory`

Environment variables are not a secure secret-storage mechanism by themselves. Database passwords, access tokens, and private keys should be managed using appropriate secret-management facilities.

### 5.4 Restart policies

Docker supports restart policies that determine how containers are handled after termination.

| Policy | Behavior |
|---|---|
| `no` | No automatic restart |
| `always` | Restart regardless of exit status |
| `on-failure` | Restart after an unsuccessful exit |
| `unless-stopped` | Restart unless explicitly stopped |

Restart policies do not replace application health monitoring or service orchestration.

The Python, JavaScript, C++, and Java implementations retain restart-policy metadata. They do not implement a production Docker daemon's automatic restart supervisor.

## 6. Docker Volumes

Containers have writable filesystem layers, but this layer is associated with the container lifecycle.

A named volume provides storage that exists independently of an individual container.

Example relationship:

    Container A
        |
        v
    Named Volume
        ^
        |
    Container B

Both containers can access the same volume when appropriately mounted.

### 6.1 Volume characteristics

Volumes are useful for:

- Database files.
- Persistent application data.
- Shared application files.
- Service state.
- Data that must survive container replacement.

A container can be stopped or removed while its named volume remains available.

The Python, JavaScript, and C++ implementations demonstrate this behavior by storing application data in named volumes and then removing the associated containers.

The Java implementation applies the same separation through independent volume and container domain objects.

### 6.2 Named volumes and bind mounts

| Feature | Named volume | Bind mount |
|---|---|---|
| Storage location | Managed by Docker | Explicit host path |
| Lifecycle | Independent of container | Independent of container |
| Host path management | Docker-managed | User-managed |
| Common usage | Persistent application data | Development and host-file access |

A volume is not automatically a backup.

Production storage operations should include:

- Backup scheduling.
- Restore testing.
- Access control.
- Capacity monitoring.
- Storage performance monitoring.
- Encryption where required.

### 6.3 Volume security

The implementations validate relative file names to reduce path traversal risks in their simulated storage operations.

Actual Docker volume security also requires appropriate host filesystem permissions, mount configuration, container user permissions, and access restrictions.

Read-only mounts are useful when an application only needs to consume data.

## 7. Docker Networks

Docker networks allow containers to communicate with one another and, depending on configuration, with external systems.

A container can belong to multiple networks.

Example architecture:

    Internet
       |
       v
    Frontend Network
       |
       v
    Web Container
       |
       v
    Backend Network
       |
       +--------> API Container
       |
       +--------> Database Container

The example uses separate application and database services.

### 7.1 Network drivers

| Driver | Function |
|---|---|
| Bridge | Connects containers through a virtual bridge |
| Host | Uses the host network namespace |
| None | Disables ordinary network connectivity |
| Overlay | Connects containers across Docker hosts |
| Macvlan | Assigns containers addresses on a physical network |

The examples primarily use bridge networks.

The Python, JavaScript, C++, and Java implementations represent network membership using sets. Two running containers are considered able to communicate in the simulation when they share a network.

This is a simplified connectivity model. Actual communication also depends on IP configuration, DNS, firewall rules, listening ports, routing, network policies, and application-level authentication.

### 7.2 Network segmentation

Separating frontend and backend networks reduces unnecessary communication paths.

For example:

- The web container belongs to the frontend network.
- The API container belongs to both frontend and backend networks.
- The database container belongs only to the backend network.

This arrangement limits direct access to the database from the frontend network.

Network segmentation is a useful security control, but it must be combined with application authentication, authorization, and firewall enforcement.

## 8. Python Implementation

The Python script provides a self-contained Docker resource simulator.

### 8.1 Domain classes

| Class | Responsibility |
|---|---|
| `Dockerfile` | Validates build instructions and generates layer descriptions |
| `Image` | Stores image metadata |
| `Container` | Tracks container identity, configuration, and lifecycle |
| `Volume` | Stores persistent application data |
| `Network` | Tracks connected containers |
| `DockerEngine` | Coordinates resource creation and lifecycle operations |

Dataclasses provide structured resource representations.

Enums prevent arbitrary lifecycle and restart-policy values from being used.

Dictionaries provide constant-time average resource lookup by identifier or name.

Sets prevent duplicate network and volume membership.

### 8.2 Execution workflow

The demonstration:

1. Defines a Dockerfile.
2. Validates its instructions.
3. Builds an image representation.
4. Creates a named volume.
5. Creates a bridge network.
6. Starts a database container.
7. Starts an application container.
8. Writes application data to persistent storage.
9. Verifies network connectivity.
10. Stops and restarts the application container.
11. Exports the resource inventory.
12. Removes a container and verifies volume persistence.

The exported `docker_inventory.json` file contains resource metadata, attachments, events, and statistics.

The simulator uses SHA-256 for deterministic image identifiers within the same input configuration. These identifiers are not Docker image digests.

## 9. JavaScript Implementation

The JavaScript implementation uses an event-driven resource-management design.

### 9.1 Main mechanisms

- `Map` stores images, containers, volumes, and networks.
- `Set` represents network and volume membership.
- `EventEmitter` publishes lifecycle events.
- Promises and asynchronous functions represent image-building and inventory-export operations.
- `Object.freeze()` protects selected image metadata.
- `crypto` supplies identifiers and SHA-256 hashes.

The engine publishes events such as:

- `image:built`
- `container:started`
- `container:stopped`
- `container:removed`
- `volume:written`

The event history provides an operational record of simulated resource changes.

### 9.2 Asynchronous behavior

Image building uses asynchronous processing to represent layer construction.

Inventory export uses the Node.js filesystem API.

The asynchronous design separates resource operations from event consumers, allowing monitoring or reporting components to subscribe to engine events.

The implementation is an in-memory simulation, not a replacement for the Docker Engine API.

## 10. C++17 Implementation

The C++17 program models Docker infrastructure through strongly typed domain structures and a central resource-management class.

### 10.1 Domain structures

- `Dockerfile` validates build instructions.
- `Image` represents an image and its layers.
- `Container` represents an execution instance.
- `Volume` stores persistent files.
- `Network` tracks container attachments.
- `DockerEngine` manages resource transitions.

Enums represent lifecycle states and restart policies.

STL maps provide resource indexing, while sets maintain unique network and volume memberships.

### 10.2 Engineering decisions

The engine validates image identifiers, resource names, environment variables, volumes, and networks before creating container attachments.

The `std::set_intersection` algorithm evaluates whether two running containers share a network.

Resource lookup uses ordered maps, providing logarithmic lookup complexity.

The engine separates persistent volume state from container state.

The example also tests the rule that running containers must be stopped before removal.

The C++ implementation uses synthetic resource identifiers and does not communicate with a real Docker daemon.

## 11. Java 17 Implementation

The Java implementation introduces an enterprise-oriented deployment model.

### 11.1 Domain types

| Type | Responsibility |
|---|---|
| `Image` record | Immutable image metadata |
| `DockerInstruction` record | Parsed Dockerfile instruction |
| `DockerEvent` record | Timestamped operational event |
| `Container` | Container configuration and state |
| `Volume` | Persistent storage metadata |
| `DockerNetwork` | Network configuration |
| `DeploymentPolicy` | Deployment validation contract |
| `ProductionPolicy` | Production-specific deployment restrictions |
| `DockerService` | Resource and lifecycle coordination |

Records provide immutable metadata structures.

Interfaces separate deployment policy from resource management.

Collections provide resource indexing and membership management.

Streams support filtering and reporting.

### 11.2 Production deployment policy

The production policy enforces three conditions:

- `APP_ENV` must be set to `production`.
- A production container must belong to at least one network.
- An image must use an explicit version tag rather than `latest`.

These are project-specific governance rules rather than universal Docker requirements.

The service validates the deployment configuration before registering the container and attaching its resources.

### 11.3 Enterprise inventory

The Java implementation exports a text inventory containing:

- Image references.
- Image identifiers.
- Base images.
- Container identifiers.
- Container states.
- Volume information.
- Network information.
- Resource statistics.

This separates operational reporting from resource lifecycle management.

## 12. PostgreSQL Implementation

The PostgreSQL implementation provides a relational inventory and operational tracking system.

It models Docker infrastructure as related entities rather than storing the entire environment in a single table.

### 12.1 Relational architecture

    Registries
        |
        v
    Images
        |
        +------> Image Layers
        |
        +------> Dockerfiles
        |
        v
    Containers
        |
        +------> Hosts
        |
        +------> Environment Variables
        |
        +------> Volume Mounts ------> Volumes
        |
        +------> Network Membership -> Networks
        |
        +------> Lifecycle Events
        |
        +------> Health Checks

### 12.2 Main tables

| Table | Purpose |
|---|---|
| `registries` | Image registry information |
| `images` | Image metadata and digests |
| `dockerfiles` | Build instructions and build status |
| `image_layers` | Image layer metadata |
| `hosts` | Docker host resources |
| `containers` | Container identity and lifecycle |
| `container_environment` | Container configuration |
| `volumes` | Persistent storage definitions |
| `container_volume_mounts` | Container-to-volume relationships |
| `networks` | Network configuration |
| `container_network_memberships` | Container network attachments |
| `lifecycle_events` | Operational event history |
| `container_health_checks` | Health monitoring results |

### 12.3 Database integrity

Primary keys identify records.

Foreign keys maintain resource relationships.

Unique constraints prevent duplicate image references, registry URLs, volume names, network names, and container names on the same host.

Check constraints validate resource limits, environment-variable names, and other domain conditions.

Indexes support common inventory and operational queries.

Partial indexes improve retrieval of running containers.

### 12.4 Lifecycle triggers

The lifecycle validation trigger restricts invalid state transitions.

For example, a removed container cannot return to a running state.

The lifecycle event trigger records resource creation and state changes.

The health-check trigger updates the container health field and records the corresponding event.

These mechanisms keep operational metadata synchronized within database transactions.

### 12.5 Resource capacity

The resource validation trigger checks requested CPU and memory limits against the host's available capacity.

It considers other running containers on the same host.

The trigger is designed for a simplified inventory workload. Concurrent deployments require additional host-level locking or a dedicated allocation service to prevent capacity races.

### 12.6 Stored functions

The `start_container()` function starts an eligible container.

The `stop_container()` function stops a running container and records its exit code.

Both functions lock the target container row before changing its state.

### 12.7 Reporting

The SQL script includes queries for:

- Image layer analysis.
- Running container inventory.
- Health status reporting.
- Host resource utilization.
- Network membership.
- Volume attachment.
- Image distribution.
- Lifecycle event aggregation.
- Network connectivity evaluation.
- Resource capacity reporting.

The database represents operational metadata. It does not start Docker containers, build images, or establish real network connections.

## 13. Important Technical Distinctions

### Image versus container

| Image | Container |
|---|---|
| Reusable template | Execution instance |
| Primarily read-only layers | Read-only image layers plus writable container layer |
| Can create multiple containers | Has an independent lifecycle |
| Distributed through registries | Managed by a container runtime |

### Dockerfile versus image

A Dockerfile contains construction instructions. An image is the resulting artifact.

Changing a Dockerfile does not modify an already-built image.

A new build is required to produce an image containing the changed instructions.

### Container filesystem versus volume

The writable container layer is associated with the container.

A named volume has an independent lifecycle and can retain data when a container is removed.

### Volume versus network

A volume provides storage access.

A network provides communication paths.

They solve different infrastructure problems and are managed independently.

### Docker Engine versus orchestration

Docker Engine manages local container resources.

Container orchestration systems manage broader deployment requirements such as scheduling, scaling, service discovery, availability, and distributed workload management.

The implementations in this project focus on individual Docker resources and do not implement distributed orchestration.

## 14. Security and Reliability Considerations

The examples demonstrate several important controls.

| Area | Control |
|---|---|
| Images | Explicit version references and digest metadata |
| Build process | Dockerfile instruction validation |
| Environment | Variable-name validation |
| Storage | Relative-path validation |
| Containers | Controlled lifecycle transitions |
| Networks | Explicit network membership |
| Production | Deployment policy validation |
| Database | Foreign keys and check constraints |
| Operations | Lifecycle event recording |
| Capacity | CPU and memory validation |

A production implementation should also consider:

- Rootless container execution where appropriate.
- Least-privilege container users.
- Read-only root filesystems where practical.
- Linux capability restrictions.
- Seccomp and AppArmor or SELinux policies.
- Image vulnerability scanning.
- Registry authentication.
- Secret management.
- Network access controls.
- Container health checks.
- Backup and recovery.
- Resource monitoring.
- Log retention.
- Host security updates.

## 15. Limitations

These implementations are educational infrastructure models, not Docker Engine replacements.

They do not implement:

- Actual image downloading or uploading.
- Real Dockerfile execution.
- OCI image manifests.
- Layer extraction and filesystem mounting.
- Linux namespaces and control groups.
- Container process execution.
- Actual bridge creation or IP routing.
- Real volume drivers.
- Container runtime integration.
- Distributed orchestration.
- Production-grade concurrent resource scheduling.

The Python, JavaScript, C++17, and Java 17 programs maintain in-memory state. Restarting a program resets that state.

The PostgreSQL implementation stores persistent infrastructure metadata, but it does not control a Docker daemon.

## 16. Execution and Validation

### Python

Save the first source file as `docker_fundamentals.py`.

Run:

`python docker_fundamentals.py`

The script uses only Python standard-library modules and exports `docker_inventory.json`.

### JavaScript

Save the second source file as `docker_fundamentals.js`.

Run:

`node docker_fundamentals.js`

The program requires Node.js 18 or later and exports `docker_inventory.json`.

### C++17

Save the third source file as `docker_fundamentals.cpp`.

Compile:

`g++ -std=c++17 -Wall -Wextra -pedantic docker_fundamentals.cpp -o docker_fundamentals`

Run:

`./docker_fundamentals`

### Java 17

Save the fourth source file as `DockerEnterprise.java`.

Compile:

`javac DockerEnterprise.java`

Run:

`java DockerEnterprise`

The program exports `docker_enterprise_inventory.txt`.

### PostgreSQL

Save the fifth source file as `docker_fundamentals.sql`.

Execute:

`psql -U postgres -d postgres -f docker_fundamentals.sql`

The PostgreSQL account requires permission to create schemas, tables, functions, and triggers.

The script creates the `docker_lab` schema and populates its infrastructure inventory.

## 17. Performance and Design Considerations

The five implementations use different data-management approaches.

| Implementation | Main lookup structure | Typical lookup complexity |
|---|---|---|
| Python | Dictionaries and sets | Average O(1) |
| JavaScript | Maps and sets | Average O(1) |
| C++17 | Ordered maps and sets | O(log n) |
| Java 17 | Hash maps and hash sets | Average O(1) |
| PostgreSQL | Indexed relational tables | Depends on index and query plan |

The in-memory implementations are suitable for small simulations and lifecycle experiments.

PostgreSQL is appropriate for persistent infrastructure inventory, relational reporting, and transactional metadata operations.

For large deployments, resource allocation should use concurrency controls, efficient indexes, pagination, event retention policies, and carefully designed monitoring pipelines.

The distinction between image construction, container execution, persistent storage, and network connectivity is central to understanding Docker-based application deployment.
