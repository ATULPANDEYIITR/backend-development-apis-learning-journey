# Production Containerization

## Technical Scope

Production containerization is the process of packaging an application and its runtime dependencies into a deployable container image.

A production-ready container must provide:

- Reproducible image construction.
- Separation of build and runtime dependencies.
- Controlled image size.
- Restricted runtime privileges.
- Application health monitoring.
- Predictable deployment behavior.
- Verifiable image identity.
- Failure detection and recovery support.

This project implements these requirements through Python, JavaScript, C++17, Java 17 and PostgreSQL.

## Containerization Architecture

The implementations use the following architecture:

Application Source
    |
    v
Build Stage
    |
    v
Dependency Installation
    |
    v
Compilation and Testing
    |
    v
Runtime Artifact Extraction
    |
    v
Minimal Runtime Stage
    |
    v
Image Validation
    |
    v
Registry
    |
    v
Container Deployment
    |
    v
Health Monitoring
    |
    v
Production Operation

The central design principle is that an application needs its runtime dependencies, not necessarily the tools used to construct it.

---

## Multi-Stage Builds

### Definition

A multi-stage Docker build uses multiple `FROM` instructions to establish separate build environments within one Dockerfile.

Each stage can have its own:

- Base image.
- Operating system packages.
- Build dependencies.
- Environment variables.
- Working directory.
- Intermediate files.
- Generated artifacts.

A later stage can selectively copy files from an earlier stage using `COPY --from`.

### Build Stage

The build stage contains tools required to construct the application.

Examples include:

- Compilers.
- Package managers.
- Development headers.
- Source code.
- Testing utilities.
- Build automation tools.

A Java application may use a JDK and Maven during this stage.

A Go application may use the Go compiler.

A Python application may build wheels containing compiled dependencies.

### Runtime Stage

The runtime stage contains the minimum components required to execute the application.

Examples include:

- Runtime interpreter or virtual machine.
- Application executable.
- Required shared libraries.
- Runtime certificates.
- Application configuration.
- Necessary static assets.

The runtime stage should not contain unnecessary compilers, source repositories or development packages.

### Artifact Transfer

The builder creates an application artifact.

The runtime stage receives that artifact without inheriting the complete builder filesystem.

This reduces unnecessary image content and limits the software available inside the running container.

### Example Dockerfile

The following Dockerfile demonstrates a multi-stage Python application build.

    FROM python:3.13-slim AS builder

    WORKDIR /build

    COPY requirements.txt .

    RUN pip wheel \
        --no-cache-dir \
        --wheel-dir /wheels \
        -r requirements.txt

    FROM python:3.13-slim AS runtime

    ENV PYTHONDONTWRITEBYTECODE=1
    ENV PYTHONUNBUFFERED=1

    WORKDIR /app

    RUN groupadd --system appgroup \
        && useradd --system \
        --gid appgroup \
        --create-home appuser

    COPY --from=builder /wheels /wheels

    RUN pip install \
        --no-cache-dir \
        --no-index \
        --find-links=/wheels \
        -r /wheels/../requirements.txt \
        && rm -rf /wheels

    COPY --chown=appuser:appgroup . .

    USER appuser

    EXPOSE 8080

    CMD ["python", "app.py"]

The example illustrates stage separation and non-root execution. A production implementation should ensure that the requirements file is available to the installation step and that the final image contains only the intended application files. A complete alternative is to copy the requirements file into the runtime stage before installation.

### Build Caching

Docker builds can reuse previously constructed layers when their instructions and relevant inputs have not changed.

Instruction ordering affects cache efficiency.

For example, copying dependency manifests before application source files allows dependency installation to remain cached when only application source code changes.

### Build Reproducibility

Reproducibility requires control over:

- Base image versions.
- Dependency versions.
- Build inputs.
- Compiler versions.
- Build configuration.
- External package sources.

Image tags alone do not guarantee immutable content. Production pipelines should verify image digests and use controlled base image references.

---

## Image Optimization

### Image Layers

A container image consists of filesystem layers and image configuration.

Dockerfile instructions such as `RUN`, `COPY` and `ADD` can create filesystem changes that contribute to the image.

Unnecessary layers and files increase storage consumption and can increase transfer time.

### Optimization Techniques

| Technique | Purpose |
|---|---|
| Multi-stage builds | Exclude build environments from runtime images |
| Slim base images | Reduce unnecessary operating system packages |
| Alpine images | Use a smaller distribution where compatibility permits |
| Dependency pruning | Remove unused application dependencies |
| Build cache | Avoid repeating unchanged build operations |
| `.dockerignore` | Exclude unnecessary build-context files |
| Layer consolidation | Avoid unnecessary filesystem layers |
| Package cache cleanup | Remove temporary package metadata |
| Artifact selection | Copy only required application outputs |
| Digest verification | Identify exact image content |

### Base Image Selection

A smaller base image is not automatically the best production choice.

Selection should consider:

- Security maintenance.
- Available runtime libraries.
- Compatibility with compiled dependencies.
- Image size.
- Update frequency.
- Debugging requirements.
- Operational support.

A minimal image can reduce the available attack surface, but it can also make troubleshooting harder.

### Docker Build Context

The build context is the collection of files made available to the Docker build process.

A `.dockerignore` file prevents unnecessary files from entering this context.

Example:

    .git
    .env
    .venv
    node_modules
    __pycache__
    *.log
    tests
    coverage
    dist
    build

Sensitive credentials must not be included in the build context.

### BuildKit

BuildKit provides advanced Docker build capabilities, including:

- Improved build caching.
- Parallel build operations.
- Secret mounts.
- Cache mounts.
- Efficient intermediate stages.
- More flexible build execution.

Build secrets should be supplied through dedicated secret mechanisms rather than embedded in image layers or Dockerfile environment variables.

### Image Size Versus Security

Image size is an optimization metric, not a complete security metric.

A small image may still contain:

- Vulnerable dependencies.
- Outdated runtime libraries.
- Insecure application code.
- Excessive permissions.
- Unnecessary network services.

Production image evaluation must combine size measurements with dependency and vulnerability analysis.

---

## Non-Root Container Execution

### Definition

A non-root container executes its primary application process under a user other than the root user.

Linux uses user IDs and group IDs to determine process permissions.

The root account normally has UID `0`.

Running a process as a dedicated user reduces the permissions available to that process.

### Docker USER Instruction

The Dockerfile instruction `USER` determines the user and optionally the group used by subsequent build instructions and the container's runtime process.

Example:

    RUN addgroup --system appgroup \
        && adduser --system \
        --ingroup appgroup \
        appuser

    USER appuser

A numeric UID and GID can also be used.

### Permission Management

A non-root process must have access to the directories it needs.

Common requirements include:

- Reading application files.
- Reading configuration.
- Writing temporary files.
- Writing application logs when file logging is required.
- Accessing mounted data directories.

Ownership can be configured with `COPY --chown`.

Directory permissions should grant only the required access.

### Security Benefits

Non-root execution reduces the impact of certain application compromises.

It can restrict:

- Modification of protected system files.
- Installation of system packages.
- Access to privileged resources.
- Operations requiring elevated privileges.

It does not eliminate all container security risks.

Additional controls include:

- Dropping unnecessary Linux capabilities.
- Enabling `no-new-privileges`.
- Using a read-only root filesystem.
- Restricting writable mounts.
- Applying seccomp profiles.
- Applying AppArmor or SELinux policies.
- Avoiding privileged containers.
- Restricting access to host devices.

### Rootless Containers

Rootless container operation is different from simply using a non-root user inside a container.

A non-root application user can run inside a container whose runtime is managed by a privileged daemon.

Rootless container engines operate container processes without requiring a root-owned runtime daemon for normal container management.

Both approaches reduce different categories of privilege exposure.

---

## Container Health Checks

### Definition

A health check determines whether an application inside a container is functioning according to an operational test.

A running process does not necessarily indicate a healthy application.

An application may remain alive while:

- Its database connection is unavailable.
- Its HTTP server is unresponsive.
- A critical dependency is failing.
- Its worker process is blocked.
- Its application initialization is incomplete.

### Docker HEALTHCHECK

Docker supports the `HEALTHCHECK` instruction.

Example:

    HEALTHCHECK \
        --interval=30s \
        --timeout=5s \
        --start-period=10s \
        --retries=3 \
        CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=3)"

Important parameters:

| Parameter | Meaning |
|---|---|
| `--interval` | Time between health checks |
| `--timeout` | Maximum allowed execution time |
| `--start-period` | Initial period allowed for application startup |
| `--retries` | Consecutive failures required to mark the container unhealthy |
| `CMD` | Command executed by the health-check mechanism |

### Health States

| State | Meaning |
|---|---|
| Starting | Initial health evaluation is in progress |
| Healthy | The latest health evaluation succeeded |
| Unhealthy | The failure threshold was reached |

### Liveness and Readiness

These concepts serve different purposes.

**Liveness** determines whether the application process is functioning sufficiently to continue running.

**Readiness** determines whether the application should receive production traffic.

A container can be alive but not ready.

For example, an application may be running while waiting for database initialization.

Docker health checks do not automatically provide Kubernetes readiness and liveness behavior. Kubernetes uses separate probe configurations.

### Health Check Design

An effective health endpoint should:

- Return a successful HTTP status when its required checks pass.
- Return a failure status when essential functionality is unavailable.
- Respond within a controlled timeout.
- Avoid exposing credentials.
- Avoid returning internal stack traces.
- Avoid performing expensive operations.
- Distinguish essential dependencies from optional services.

A health endpoint should not execute expensive database scans or unrelated business operations on every probe.

### Failure Handling

Health checks provide observations, not universal recovery guarantees.

The response to an unhealthy state depends on the container platform and orchestration configuration.

Possible actions include:

- Removing an instance from traffic.
- Restarting a container.
- Triggering an alert.
- Replacing an unhealthy replica.
- Investigating dependency failures.

Docker reports container health status. Restart behavior must be configured separately where required.

---

## Python Implementation

The Python script provides a container build and validation simulation.

### Main Components

| Component | Responsibility |
|---|---|
| `BuildStage` | Represents a build, test or runtime stage |
| `ContainerImage` | Stores image configuration |
| `ImageOptimizer` | Calculates image-size reductions |
| `ContainerValidator` | Evaluates production requirements |
| `HealthChecker` | Tracks health-check failures |
| `ContainerPipeline` | Coordinates validation and build reporting |

### Validation Mechanisms

The validator checks:

- Image naming.
- Version availability.
- Runtime stage existence.
- Multi-stage configuration.
- Non-root execution.
- Port validity.
- Health-check configuration.
- Runtime package restrictions.
- Stage-name uniqueness.

### Health Monitoring

The health checker uses consecutive failures to determine when an application becomes unhealthy.

A successful check resets the failure counter.

This prevents a single temporary failure from automatically marking the application unhealthy.

### Testing

The script includes assertions for:

- Valid image configuration.
- Non-root execution.
- Runtime stage existence.
- Image-size optimization.
- Healthy application responses.
- Consecutive health failures.

The implementation uses standard-library modules and does not require Docker to execute its simulation.

---

## JavaScript Implementation

The JavaScript implementation uses an event-driven deployment architecture.

### Main Components

| Component | Responsibility |
|---|---|
| `ContainerStage` | Models individual build stages |
| `ContainerImage` | Represents image configuration |
| `ImagePolicy` | Evaluates production constraints |
| `ImageOptimizer` | Calculates optimized image size |
| `HealthMonitor` | Emits health events |
| `DeploymentManager` | Coordinates deployment transitions |

### Event-Driven Architecture

The deployment manager extends Node.js `EventEmitter`.

It produces events for:

- State changes.
- Health evaluations.
- Deployment failures.

This separates deployment processing from monitoring and reporting.

### Deployment State Machine

The supported lifecycle is:

CREATED
    |
    v
BUILDING
    |
    v
BUILT
    |
    v
DEPLOYING
    |
    v
RUNNING

Failure can occur during any active stage.

A failed deployment transitions to `FAILED`.

A running deployment can transition to `STOPPED`.

Invalid state transitions are rejected.

### Asynchronous Operations

The deployment method uses asynchronous functions and Promises.

The health probe is awaited before a deployment is considered successful.

This prevents the system from reporting a healthy deployment before the initial health evaluation completes.

### Security Considerations

The policy evaluator rejects:

- Root runtime users.
- Excessive image sizes.
- Invalid ports.
- Missing build or runtime stages.
- Forbidden build tools in runtime stages.

The image digest uses SHA-256 to identify the evaluated image configuration.

A production registry workflow should calculate and verify the digest against the actual image manifest rather than treating a configuration-derived digest as an image-content digest.

---

## C++17 Implementation

The C++ program implements a container deployment validation engine using strongly typed domain models.

### Domain Types

The program defines:

- `BuildStage`
- `ContainerImage`
- `Policy`
- `ValidationResult`
- `HealthMonitor`
- `Deployment`

Enumerations prevent unrestricted state values.

### Policy Evaluation

The validator evaluates image configuration using STL containers.

`std::set` provides efficient membership checks for forbidden runtime packages.

`std::vector` stores build stages and validation errors.

`std::map` stores package-size information.

### Deployment State Management

The deployment class enforces legal transitions through a centralized transition function.

An invalid transition throws an exception.

This prevents accidental changes from `STOPPED` to `RUNNING`, for example.

### Image Optimization

The optimizer calculates the effect of removing development dependencies.

It validates package sizes before applying the optimization calculation.

The result is a model of image-size reduction rather than a measurement of an actual Docker image.

### Health Monitoring

The health monitor maintains a consecutive failure counter.

The configured threshold determines when the application becomes unhealthy.

Successful responses reset the counter.

### Performance Characteristics

| Operation | Expected complexity |
|---|---|
| Stage traversal | O(n) |
| Package membership using `std::set` | O(log n) |
| Package lookup using `std::map` | O(log n) |
| Image validation | O(n log p) |
| Health state update | O(1) |
| Image-size calculation | O(p log p) in the ordered-map implementation |

Here, `n` represents the number of build stages and `p` represents the number of packages.

---

## Java 17 Implementation

The Java implementation models container deployment as an enterprise service.

### Domain Model

Java records represent immutable configuration and result objects.

The main records are:

- `BuildStage`
- `ContainerImage`
- `ValidationReport`
- `HealthResult`
- `DeploymentRecord`

Immutable collections prevent accidental changes to image configuration after construction.

### Policy Interface

`DeploymentPolicy` defines the contract for production image evaluation.

`ProductionPolicy` implements the requirements.

This design separates policy rules from deployment execution.

Different environments can use different policy implementations.

For example:

| Environment | Possible policy |
|---|---|
| Development | Relaxed image-size threshold |
| Testing | Required test stage |
| Staging | Non-root and health checks |
| Production | Strict image-size, trusted-registry and security requirements |

### Concurrent Deployment Storage

`ConcurrentHashMap` stores deployment records.

It provides concurrent access to deployment information.

Per-deployment synchronization prevents conflicting state transitions within the service.

A distributed production deployment system would also require durable storage and distributed coordination.

### Digest Generation

The Java implementation uses SHA-256 to generate a deterministic configuration identifier.

The digest is not a substitute for an OCI image manifest digest.

Production systems should obtain the actual immutable image digest from the registry.

### Failure Management

The deployment service rejects:

- Invalid image configuration.
- Excessive image size.
- Root execution.
- Invalid health endpoints.
- Missing runtime stages.
- Unhealthy initial application responses.
- Invalid state transitions.

The service records failed deployments for inspection.

---

## PostgreSQL Implementation

The SQL implementation provides a relational model for production container management.

### Database Relationships

Applications
    |
    v
Container Images
    |
    +---- Registries
    |
    +---- Build Stages
    |        |
    |        +---- Stage Packages
    |
    +---- Build Artifacts
    |
    +---- Builds
    |
    +---- Optimization Reports
    |
    +---- Health Check Configuration
    |
    +---- Deployments
              |
              +---- Production Policies
              |
              +---- Health Events

### Core Tables

| Table | Purpose |
|---|---|
| `applications` | Application ownership |
| `registries` | Image registry information |
| `container_images` | Image configuration |
| `build_stages` | Multi-stage build structure |
| `stage_packages` | Dependencies installed in each stage |
| `build_artifacts` | Generated artifacts |
| `builds` | Build execution history |
| `optimization_reports` | Image-size optimization records |
| `container_policies` | Production requirements |
| `deployments` | Deployment lifecycle |
| `health_events` | Health-check history |
| `health_check_config` | Health-check parameters |

### Referential Integrity

Foreign keys maintain relationships between:

- Applications and images.
- Registries and images.
- Images and build stages.
- Stages and packages.
- Images and builds.
- Images and deployments.
- Deployments and health events.

Check constraints prevent invalid values such as negative image sizes and invalid port numbers.

### Database Functions

`validate_container_image` evaluates an image against a production policy.

It checks:

- Multi-stage build configuration.
- Runtime user.
- Image size.
- Registry trust.
- Health endpoint.
- Forbidden runtime packages.

`calculate_image_optimization` retrieves package-size information for optimization analysis.

`deployment_eligibility` determines whether a deployment satisfies its associated policy.

### Stored Procedure

`process_deployment` processes a deployment through the validation and build stages.

It uses row-level locking with `FOR UPDATE` to prevent concurrent processing of the same deployment record.

A production runtime health check remains a separate operation.

### Triggers

The runtime package trigger prevents specified build tools from being inserted into runtime stages.

The deployment transition trigger prevents illegal deployment state changes.

These database-level controls protect integrity even when records are modified by different application services.

### Indexing

Indexes support common operational queries:

- Build status retrieval.
- Deployment status retrieval.
- Health-event history.
- Image optimization history.
- Stage retrieval.

The partial index on unhealthy health events supports failure investigations without indexing every health event in the same way.

---

## Production Dockerfile

The following example provides a more complete production-oriented Python container configuration.

It separates dependency construction from runtime execution and includes a non-root user and health check.

The application is expected to expose an HTTP endpoint at `/health`.

    FROM python:3.13-slim AS builder

    ENV PIP_DISABLE_PIP_VERSION_CHECK=1

    WORKDIR /build

    COPY requirements.txt .

    RUN pip wheel \
        --no-cache-dir \
        --wheel-dir=/wheels \
        -r requirements.txt

    FROM python:3.13-slim AS runtime

    ENV PYTHONDONTWRITEBYTECODE=1
    ENV PYTHONUNBUFFERED=1

    WORKDIR /app

    RUN groupadd --system --gid 10001 appgroup \
        && useradd \
        --system \
        --uid 10001 \
        --gid appgroup \
        --no-create-home \
        appuser

    COPY --from=builder /wheels /wheels
    COPY requirements.txt .

    RUN pip install \
        --no-cache-dir \
        --no-index \
        --find-links=/wheels \
        -r requirements.txt \
        && rm -rf /wheels \
        && rm -f requirements.txt

    COPY --chown=10001:10001 app.py .

    USER 10001:10001

    EXPOSE 8080

    HEALTHCHECK \
        --interval=30s \
        --timeout=5s \
        --start-period=10s \
        --retries=3 \
        CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=3)"

    CMD ["python", "app.py"]

This example assumes the application dependencies are available as compatible wheels.

For production use, base image references should be pinned to verified digests, dependency versions should be controlled, and the build process should verify the resulting image.

### Building the Image

The image is constructed from the project directory.

The Docker build context should contain the Dockerfile, application source and dependency manifest.

A successful build produces a runtime image based on the final stage.

### Running the Container

The container should be executed with restricted privileges.

A representative runtime configuration includes:

- Non-root user.
- Read-only root filesystem where supported.
- Restricted Linux capabilities.
- Explicit memory and CPU limits.
- Controlled network access.
- Explicit writable temporary directories.
- Health-check monitoring.

The application must be designed to operate under those restrictions.

---

## Important Engineering Distinctions

### Image Versus Container

An image is an immutable packaged application template.

A container is a running or stopped instance created from an image.

Multiple containers can use the same image.

### Build-Time Versus Runtime Dependencies

Build-time dependencies construct the application.

Runtime dependencies execute the application.

Multi-stage builds separate these responsibilities.

### Image Optimization Versus Security

Image optimization reduces unnecessary content.

Security hardening restricts the capabilities and permissions available to an application.

Neither process replaces the other.

### Running Versus Healthy

A running container has an active container process.

A healthy container has passed its configured health check.

These states are not equivalent.

### Non-Root Versus Rootless

Non-root execution restricts the identity of the application process.

Rootless container execution concerns the privileges used by the container runtime itself.

Both approaches address different privilege boundaries.

### Health Checks Versus Restart Policies

Health checks determine application health.

Restart policies determine how a container runtime responds to container termination.

An unhealthy health status does not automatically guarantee that Docker restarts the container.

---

## Production Limitations

The implementations are educational models of production container management.

They do not directly build or deploy OCI images.

The simulated image-size calculations do not measure actual compressed registry size.

The sample health checks do not connect to a real application.

The JavaScript and Java deployment records are held in application memory.

The PostgreSQL model does not implement a complete registry API, distributed deployment scheduler or orchestration controller.

A real production pipeline must also account for:

- Vulnerability scanning.
- Software bill of materials.
- Image signing.
- Provenance verification.
- Secret management.
- Dependency integrity.
- Registry authentication.
- Runtime resource limits.
- Network policies.
- Audit logging.
- Container orchestration.
- Rolling deployment.
- Rollback behavior.
- Monitoring and alerting.

The four principal containerization controls remain complementary:

| Control | Primary objective |
|---|---|
| Multi-stage builds | Separate construction from execution |
| Image optimization | Minimize unnecessary image content |
| Non-root execution | Reduce application privileges |
| Health checks | Detect application availability failures |

A production container requires all four controls to be considered together with image provenance, runtime isolation and deployment governance.
