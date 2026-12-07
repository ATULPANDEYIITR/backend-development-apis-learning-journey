# Docker Compose: Multi-Container Application Management

## 1. Project Scope

Docker Compose is a tool for defining and managing applications composed of multiple containers. A Compose configuration describes the services, images, networks, volumes, environment variables, ports, dependencies, and runtime policies required by an application.

This project implements a multi-container application management model through five independent technical implementations:

| File | Implementation | Primary responsibility |
|---|---|---|
| `compose_workflow.py` | Python | Configuration validation and orchestration simulation |
| `compose_engine.js` | JavaScript | Event-driven deployment and lifecycle management |
| `compose_engine.cpp` | C++17 | Dependency graph and deployment evaluation engine |
| `ComposeEnterprise.java` | Java 17 | Enterprise deployment domain and service management |
| `compose_management.sql` | PostgreSQL | Persistent deployment configuration and audit management |

The reference application contains:

- PostgreSQL database
- Redis cache
- Application API
- Nginx web server
- Background worker

The worker uses a deployment profile and is activated separately from the default application services.

## 2. Docker Compose Architecture

### 2.1 Multi-container application

A multi-container application separates different responsibilities into independently managed services.

The reference architecture is:

    Browser
       |
       v
    Nginx Web Server
       |
       v
    Application API
       |
       +---------- PostgreSQL
       |
       +---------- Redis

    Background Worker
       |
       +---------- PostgreSQL
       |
       +---------- Redis

Each service has its own container configuration and lifecycle.

The database stores persistent application information. Redis provides temporary data storage and caching. The API implements application operations. Nginx provides the web-facing entry point. The worker performs background processing.

### 2.2 Compose configuration structure

A conventional Compose file uses the following principal sections:

| Section | Purpose |
|---|---|
| `services` | Defines application containers |
| `image` | Identifies the container image |
| `build` | Defines an image build context |
| `ports` | Publishes container ports to the host |
| `environment` | Defines container environment variables |
| `env_file` | Loads environment configuration |
| `depends_on` | Declares service dependencies |
| `healthcheck` | Defines application health verification |
| `volumes` | Configures persistent or shared storage |
| `networks` | Defines container communication networks |
| `profiles` | Controls optional service activation |
| `restart` | Defines container restart behavior |
| `command` | Overrides the container command |
| `secrets` | Provides controlled secret distribution |

A representative configuration for the application uses PostgreSQL 18, Redis 8, an application API, and Nginx.

A service definition normally contains an image, environment settings, ports, and any required dependencies. The database and cache are internal services. The web server is the public entry point.

The examples in this project model the configuration and lifecycle rules. They do not invoke the Docker Engine or parse a complete Compose YAML document.

## 3. Service Dependencies and Startup Ordering

### 3.1 Dependency relationships

A service dependency expresses a relationship between two services.

For example:

- API depends on PostgreSQL.
- API depends on Redis.
- Web depends on the API.
- Worker depends on PostgreSQL and Redis.

The dependency graph is:

    PostgreSQL ------+
                     |
                     v
                    API -------> Web
                     ^
                     |
    Redis -----------+

    PostgreSQL ------+
                     |
                     v
                   Worker
                     ^
                     |
    Redis -----------+

The graph determines a valid startup order.

### 3.2 Dependency conditions

Docker Compose supports different dependency conditions.

| Condition | Meaning |
|---|---|
| `service_started` | The dependency has started |
| `service_healthy` | The dependency has passed its health check |
| `service_completed_successfully` | The dependency has completed successfully |

These conditions represent different operational guarantees.

A started database process does not necessarily mean that PostgreSQL is ready to accept application connections.

For this reason, the API uses the healthy condition for its database dependency.

A cache service can also use a health check to verify that Redis is responding before dependent services start.

### 3.3 Dependency ordering algorithm

The Python, JavaScript, C++, and Java implementations use topological sorting.

The algorithm calculates the number of incoming dependency edges for each service.

Services with zero incoming dependencies are placed in a queue. After a service is processed, its dependent services have their incoming edge counts reduced.

A service becomes eligible for processing when its incoming count reaches zero.

The algorithm has the following complexity:

- Time: O(V + E)
- Space: O(V + E)

Where:

- V represents the number of services.
- E represents the number of dependency relationships.

A cycle prevents the graph from being ordered.

For example:

    Service A -> Service B
    Service B -> Service C
    Service C -> Service A

This configuration must be rejected because no service can be selected as a valid starting point.

### 3.4 Startup ordering versus readiness

Dependency ordering and service readiness are separate concerns.

A valid dependency graph establishes the order in which services should be started.

A health check establishes whether a running service is ready to perform its intended function.

The distinction is important because a container can be running while its application is still initializing.

## 4. Environment Configuration

### 4.1 Environment variables

Environment variables allow application configuration to remain separate from application code.

Common examples include:

| Variable | Purpose |
|---|---|
| `POSTGRES_DB` | Database name |
| `POSTGRES_USER` | Database account |
| `POSTGRES_PASSWORD` | Database password |
| `DATABASE_URL` | Database connection information |
| `REDIS_HOST` | Redis service hostname |
| `REDIS_PORT` | Redis service port |
| `APP_ENV` | Application execution environment |

### 4.2 Variable interpolation

Compose supports environment-variable interpolation.

The principal forms include:

| Expression | Meaning |
|---|---|
| `${NAME}` | Resolve a variable |
| `${NAME:-default}` | Use a default when the variable is unset or empty |
| `${NAME:?message}` | Report an error when the variable is unset or empty |

The Python, JavaScript, and Java implementations implement these interpolation patterns.

The resolution process distinguishes missing variables from explicitly supplied values.

Configuration errors should be reported before application startup.

### 4.3 Environment files

A `.env` file can provide project-level configuration.

A representative file contains:

- `APP_ENV=production`
- `DB_USER=appuser`
- `DB_PASSWORD` supplied through a protected environment or secret-management mechanism.

An `env_file` configuration can also supply environment variables to an individual container.

These mechanisms are related but distinct:

- Project `.env` values participate in Compose interpolation.
- Service `env_file` values populate the service environment.
- The `environment` section explicitly defines service environment variables.

The actual precedence rules must be considered when multiple configuration sources define the same variable.

### 4.4 Secret management

Passwords, API keys, private certificates, and database credentials should not be committed to source control.

The SQL implementation prevents direct storage of secret values in its ordinary environment-configuration table.

The JavaScript and Python examples avoid printing password values in their configuration reports.

A production deployment should use Docker secrets or an appropriate external secret manager.

Environment variables are convenient for ordinary configuration, but they are not equivalent to a complete secret-management system.

## 5. Service Lifecycle

A container service has a lifecycle that can be represented through explicit states.

| State | Meaning |
|---|---|
| `created` | Configuration exists |
| `starting` | Container startup is in progress |
| `running` | Container process is executing |
| `healthy` | Health check has succeeded |
| `unhealthy` | Health check has failed |
| `failed` | Startup or runtime failure occurred |
| `stopping` | Graceful shutdown is in progress |
| `stopped` | Container has stopped |

The normal lifecycle is:

    CREATED
       |
       v
    STARTING
       |
       v
    RUNNING
       |
       v
    HEALTHY
       |
       v
    STOPPING
       |
       v
    STOPPED

A service can also enter a failed or unhealthy state.

The implementations validate important state transitions instead of allowing arbitrary state changes.

### 5.1 Health checks

Health checks evaluate whether an application inside a container is functioning correctly.

A PostgreSQL health check can use `pg_isready`.

A Redis health check can use `redis-cli ping`.

An API health check can request an HTTP health endpoint.

Important health-check parameters include:

- Test command
- Interval
- Timeout
- Retry count
- Start period

A health check is not the same as container startup.

It is an additional readiness assessment.

### 5.2 Restart policies

Docker Compose supports the following restart policies:

| Policy | Behavior |
|---|---|
| `no` | Do not automatically restart |
| `always` | Always restart the container |
| `on-failure` | Restart after a non-zero exit |
| `unless-stopped` | Restart unless explicitly stopped |

Restart policy controls container restart behavior. It does not guarantee application recovery.

For example, restarting an API cannot resolve a persistent database configuration error.

Applications must also implement connection retries, timeout handling, and appropriate failure reporting.

## 6. Docker Compose Profiles

Profiles control which optional services are activated.

The reference application defines a `background` profile for the worker.

The default deployment contains:

- Database
- Cache
- API
- Web server

The background profile activates the worker as well.

The distinction is useful when a project has optional development tools, background processors, monitoring services, or administrative interfaces.

A profile does not replace dependency management. If an enabled service requires another service, the required dependency must also be available.

## 7. Port Mapping and Container Networking

### 7.1 Port mapping

A port mapping connects a host port to a container port.

The reference application uses:

| Service | Host port | Container port |
|---|---:|---:|
| PostgreSQL | 5432 | 5432 |
| API | 8000 | 8000 |
| Nginx | 8080 | 80 |
| Redis | Not published | 6379 |

The API can access PostgreSQL using the service hostname `database` and Redis using `cache`.

These names are resolved through the Compose network.

The application should not use `localhost` to access another container. Inside a container, `localhost` refers to that same container.

### 7.2 Internal networking

Compose creates a project network for service communication by default.

Services can communicate through their service names.

Publishing a port is not necessary for communication between containers on the same network.

Exposing only the required host ports reduces unnecessary network exposure.

The database and cache should normally remain internal services unless external access is explicitly required.

### 7.3 Port conflicts

A host port cannot be assigned to multiple services on the same host IP and protocol combination.

The implementations validate duplicate port mappings before deployment.

The PostgreSQL implementation uses a unique index to enforce port allocation integrity.

## 8. Python Implementation

The Python script implements a configuration-driven orchestration simulator.

### 8.1 Main domain objects

| Class | Responsibility |
|---|---|
| `Dependency` | Represents a service dependency |
| `HealthCheck` | Stores health-check configuration |
| `Service` | Models a container service |
| `ComposeProject` | Manages the complete application |
| `ServiceState` | Represents lifecycle states |
| `DependencyCondition` | Defines readiness requirements |
| `RestartPolicy` | Defines restart behavior |

### 8.2 Important mechanisms

The implementation provides:

- Dataclasses for structured configuration.
- Enums for lifecycle and dependency conditions.
- Dictionaries for service registration.
- Sets for profile activation.
- Lists for deployment events.
- Exceptions for configuration and dependency failures.
- Regular expressions for environment interpolation.
- JSON output for deployment reporting.
- `pathlib` for environment-file access.

The `startup_order()` method implements Kahn's topological sorting algorithm.

The `resolve_environment()` method supports required and default environment variables.

The `stop()` method reverses the dependency order.

The `run_tests()` function checks dependency ordering, cycle detection, port validation, and default environment interpolation.

### 8.3 Limitations

The script is a simulator rather than a Docker Engine client.

It does not:

- Build images.
- Pull images.
- Create containers.
- Execute real health-check commands.
- Create networks or volumes.
- Monitor actual container processes.

The simulated health checks assume success. Real deployments require runtime health information.

## 9. JavaScript Implementation

The JavaScript implementation uses Node.js event-driven programming.

### 9.1 Main components

| Component | Responsibility |
|---|---|
| `Service` | Service configuration and validation |
| `EnvironmentResolver` | Environment interpolation and file parsing |
| `ComposeEngine` | Deployment orchestration |
| `State` | Service lifecycle states |
| `Condition` | Dependency conditions |
| `RestartPolicy` | Restart decisions |

### 9.2 Event-driven architecture

The `ComposeEngine` extends Node.js `EventEmitter`.

It produces events for:

- Service startup
- Service execution
- Health-check results
- Service failures
- Rollback
- Project shutdown

Listeners receive structured event objects containing timestamps, sequence numbers, service names, and event details.

This model separates deployment operations from event consumers.

An external monitoring service could consume similar events and forward them to an operational monitoring system.

### 9.3 Asynchronous lifecycle management

The engine uses asynchronous functions and Promises.

The startup and shutdown methods serialize lifecycle operations through an operation lock.

This prevents simultaneous lifecycle requests from modifying the same project state unpredictably.

A failed deployment rolls back services successfully started during that deployment attempt.

### 9.4 Failure handling

The `recordFailure()` method evaluates the configured restart policy.

It records a restart decision but does not independently restart a real container.

A production implementation would connect this decision to the Docker Engine API and implement bounded retry behavior.

## 10. C++17 Implementation

The C++ program implements a structured dependency and deployment evaluation engine.

### 10.1 Domain structures

| Structure | Responsibility |
|---|---|
| `Service` | Represents a container service |
| `Dependency` | Defines a dependency relationship |
| `PortMapping` | Represents host and container ports |
| `HealthCheck` | Represents readiness configuration |
| `DeploymentDecision` | Stores deployment evaluation |
| `ComposeEngine` | Manages orchestration state |

### 10.2 Engineering decisions

The implementation uses:

- `std::map` for deterministic service registration.
- `std::vector` for dependencies and deployment events.
- `std::set` for profile selection.
- `std::queue` for topological sorting.
- `std::unordered_map` alternatives are unnecessary for this small deterministic model.
- Exceptions for invalid configuration and deployment failures.
- Enumerations for explicit lifecycle states.

The `evaluate()` method separates deployment assessment from execution.

The `start()` method checks dependencies before changing service state.

The engine also detects duplicate host ports and circular dependencies.

### 10.3 Performance characteristics

The dependency graph algorithm operates in O(V + E) time and space.

The ordered map implementation provides predictable iteration order, with logarithmic service lookup.

This is a deliberate trade-off between deterministic output and lookup performance.

The engine is suitable for demonstrating orchestration decisions, but a real runtime controller would require concurrent process management, network operations, container inspection, and persistent state.

## 11. Java 17 Implementation

The Java implementation presents an enterprise-oriented service management model.

### 11.1 Domain types

The implementation uses records for immutable configuration objects.

Important types include:

- `Dependency`
- `PortMapping`
- `HealthCheckPolicy`
- `ServiceConfiguration`
- `AuditEvent`
- `EvaluationResult`

Runtime service state is managed separately through `RuntimeService`.

This distinction prevents immutable service configuration from being mixed with changing deployment state.

### 11.2 Service interfaces

The `HealthProbe` interface separates health-check execution from deployment orchestration.

`SimulatedHealthProbe` supplies a deterministic demonstration implementation.

A real implementation could provide an adapter that obtains health information from Docker.

The deployment service therefore does not need to depend directly on a specific health-check implementation.

### 11.3 Enterprise controls

The implementation provides:

- Explicit state transitions.
- Configuration validation.
- Immutable configuration collections.
- Service dependency validation.
- Profile-based deployment selection.
- Environment-variable interpolation.
- Failure recording.
- Restart-policy evaluation.
- Structured audit events.
- Deployment rollback.

The `EvaluationResult` record provides a separate assessment of deployment readiness.

The `ComposeDeploymentService` coordinates validation, startup, failure management, and shutdown.

### 11.4 Operational limitations

The Java implementation simulates container execution and health verification.

It does not establish Docker Engine connections or execute operating-system processes.

Its audit events are stored in memory and are not durable across application restarts.

A production enterprise implementation would persist deployment records and integrate with a container runtime.

## 12. PostgreSQL Implementation

The SQL script models the persistent configuration and operational metadata of a Compose deployment.

### 12.1 Relational model

| Table | Purpose |
|---|---|
| `projects` | Application project definitions |
| `profiles` | Optional deployment profiles |
| `services` | Container service definitions |
| `service_profiles` | Service-profile relationships |
| `service_dependencies` | Service dependency relationships |
| `port_mappings` | Host and container port mappings |
| `environment_variables` | Non-secret configuration and secret references |
| `health_checks` | Health-check configuration |
| `deployments` | Deployment records |
| `deployment_profiles` | Selected profiles |
| `deployment_services` | Per-deployment service states |
| `deployment_events` | Deployment audit history |

The model uses primary keys, foreign keys, unique constraints, check constraints, and indexes.

### 12.2 Referential integrity

Foreign keys ensure that deployment records refer to existing projects and that dependency relationships refer to registered services.

The unique constraint on project and service name prevents duplicate service definitions within a project.

The port-mapping index prevents conflicting host port allocations.

The dependency constraint prevents a service from depending directly on itself.

### 12.3 Recursive CTE

The dependency graph report uses a recursive common table expression.

It follows dependency relationships from the selected service to its parent services.

The resulting paths provide a hierarchical view of the dependency structure.

The dependency-validation function separately detects cycles.

### 12.4 Triggers

The SQL implementation uses two important trigger mechanisms.

**Service state validation**

The `validate_service_state_transition()` function prevents invalid service lifecycle transitions.

For example, a service cannot transition directly from `created` to `healthy`.

**Audit history**

The `log_service_state_change()` trigger records state changes in `deployment_events`.

This provides a persistent record of service lifecycle activity.

### 12.5 Functions and procedures

| Database object | Responsibility |
|---|---|
| `validate_dependency_graph()` | Detects circular dependencies |
| `evaluate_deployment()` | Checks configuration-level deployment eligibility |
| `create_deployment()` | Creates deployment and service records |
| `check_dependency_readiness()` | Checks parent service states |
| `start_service()` | Performs a validated service startup transition |
| `mark_service_healthy()` | Records successful health verification |

The deployment startup demonstration starts PostgreSQL and Redis before the API, then starts Nginx after the API is healthy.

The operations are executed inside a transaction.

### 12.6 Database security

The SQL schema separates secret references from ordinary configuration values.

A production implementation should also apply:

- Least-privilege database roles.
- Restricted access to deployment records.
- Protected database connections.
- Secret-manager integration.
- Audit retention policies.
- Backup and recovery procedures.

The schema provides a data-management model, not a complete production security boundary.

## 13. Configuration and Deployment Workflow

A practical deployment follows this sequence:

    Application source
           |
           v
    Compose configuration
           |
           v
    Environment resolution
           |
           v
    Configuration validation
           |
           v
    Dependency graph validation
           |
           v
    Profile selection
           |
           v
    Image build or image retrieval
           |
           v
    Container startup
           |
           v
    Health verification
           |
           v
    Application availability
           |
           v
    Monitoring and recovery

The deployment process should validate configuration before starting services.

A dependency graph must be acyclic.

Required environment variables must be available.

Host ports must not conflict.

Health checks must be configured for services whose readiness is important to dependent services.

## 14. Running the Implementations

### 14.1 Python

Save the first source file as `compose_workflow.py`.

Run:

`python compose_workflow.py`

The program executes its assertions, simulates startup and shutdown, and prints a JSON deployment report.

An optional database password can be supplied through the `DB_PASSWORD` environment variable.

### 14.2 JavaScript

Save the second source file as `compose_engine.js`.

Run:

`node compose_engine.js`

Node.js standard-library modules are sufficient.

The program prints event notifications and a deployment report.

### 14.3 C++17

Save the third source file as `compose_engine.cpp`.

Compile:

`g++ -std=c++17 -Wall -Wextra -pedantic compose_engine.cpp -o compose_engine`

Run:

`./compose_engine`

On Windows PowerShell:

`.\compose_engine.exe`

### 14.4 Java 17

Save the fourth source file as `ComposeEnterprise.java`.

Compile:

`javac ComposeEnterprise.java`

Run:

`java ComposeEnterprise`

### 14.5 PostgreSQL

Save the SQL script as `compose_management.sql`.

Execute it against PostgreSQL:

`psql -U postgres -d postgres -f compose_management.sql`

The script creates the `compose_management` schema, relational objects, sample records, functions, procedures, triggers, indexes, views, and deployment reports.

The database user must have the required schema and object creation privileges.

The script is designed for an initially unused `compose_management` schema. It uses `CREATE TABLE` statements rather than a destructive schema reset.

## 15. Error Handling and Edge Cases

The implementations address several common configuration and operational failures.

| Failure | Expected handling |
|---|---|
| Missing service dependency | Reject configuration |
| Circular dependency | Reject deployment |
| Duplicate service | Reject registration |
| Invalid port | Reject configuration |
| Duplicate host port | Reject configuration |
| Missing required environment variable | Reject interpolation |
| Inactive required profile | Reject profile selection |
| Failed health check | Mark service unhealthy |
| Failed startup | Roll back started services |
| Invalid state transition | Reject operation |
| Unknown service | Report configuration error |
| Service process failure | Evaluate restart policy |

### 15.1 Dependency failure

If PostgreSQL fails its health check, the API should not start when its dependency condition requires a healthy database.

This prevents a dependent service from starting against an unavailable database.

### 15.2 Restart limitations

A restart policy cannot correct a permanent configuration problem.

Repeated restarts can increase resource consumption and hide the original failure.

Production deployments should implement restart limits, monitoring, structured logs, and alerting.

### 15.3 Environment failures

An environment variable that is required but missing should produce a clear configuration error.

Sensitive configuration must not be printed in diagnostic reports.

### 15.4 Persistent storage

The reference architecture uses PostgreSQL, but the five implementations do not create or manage Docker volumes.

A production Compose application should normally use a named volume for database persistence.

Removing or recreating a container must not unintentionally destroy important application data.

## 16. Performance and Operational Considerations

### 16.1 Service startup

Independent services can potentially start concurrently.

The examples use sequential startup to make dependency behavior deterministic.

A production orchestrator can execute independent branches concurrently while ensuring that dependent services wait for their required conditions.

### 16.2 Resource allocation

Each container consumes host resources.

Production configuration should account for:

- CPU limits.
- Memory limits.
- Storage capacity.
- Network throughput.
- Database connection limits.
- Application concurrency.
- Health-check frequency.

Resource requirements should be measured under realistic workloads.

### 16.3 Image management

Container images should use controlled version tags or immutable digests where reproducibility is important.

Using `latest` for production dependencies can introduce unexpected changes.

Image retrieval, image building, and container startup are separate operations.

### 16.4 Logging and monitoring

Applications should write useful operational logs.

Deployment monitoring should capture:

- Container state.
- Health status.
- Restart count.
- Resource consumption.
- Startup duration.
- Application errors.
- Dependency availability.

The JavaScript event model and PostgreSQL audit tables demonstrate two complementary approaches to recording operational activity.

## 17. Important Technical Distinctions

| Concept | Meaning |
|---|---|
| Image | Packaged filesystem and application execution definition |
| Container | Running or stopped instance created from an image |
| Service | Compose definition describing how an application component runs |
| Project | Group of services managed together by Compose |
| Dependency | Relationship controlling service startup requirements |
| Health check | Assessment of service readiness or health |
| Environment configuration | Runtime settings supplied to services |
| Profile | Mechanism for selecting optional services |
| Volume | Storage mechanism for persistent or shared data |
| Network | Communication environment connecting containers |
| Restart policy | Rule governing container restart behavior |
| Deployment | An execution of the configured application stack |

A service definition is not itself a running container.

An image is not the same as a container.

A running container is not necessarily healthy.

A healthy container does not automatically establish that the complete application is available.

These distinctions are important when diagnosing multi-container deployment problems.

## 18. Implementation Limitations

The five programs deliberately focus on orchestration rules, configuration management, dependency validation, lifecycle transitions, and deployment records.

They do not collectively constitute a complete Docker Compose implementation.

| Capability | Included |
|---|---|
| Service configuration modeling | Yes |
| Dependency graph validation | Yes |
| Startup ordering | Yes |
| Profile selection | Yes |
| Environment interpolation | Yes |
| Port validation | Yes |
| Lifecycle state modeling | Yes |
| Health-check simulation | Yes |
| Restart decision modeling | Yes |
| Deployment audit records | Yes |
| Actual Docker Engine communication | No |
| YAML parsing | No |
| Container image building | No |
| Image registry operations | No |
| Actual network creation | No |
| Volume creation and management | No |
| Live container monitoring | No |
| Distributed deployment coordination | No |

The distinction between a simulator and a runtime orchestrator is essential.

The implementations demonstrate the decision-making and data-management mechanisms that support multi-container application operations without claiming to perform actual container management.

## 19. Technical Learning Outcomes

The project provides an integrated study of:

- Multi-container application architecture.
- Declarative service configuration.
- Dependency graph algorithms.
- Topological sorting.
- Environment-variable interpolation.
- Health-check-based readiness.
- Service lifecycle management.
- Profile-based activation.
- Restart policies.
- Failure propagation.
- Transactional database operations.
- Relational modeling.
- Recursive SQL queries.
- State-transition validation.
- Event-driven programming.
- Immutable enterprise domain models.
- Deployment reporting and audit history.

The central architectural principle is that reliable multi-container deployment requires coordinated configuration, dependency management, service readiness verification, controlled lifecycle transitions, and operational visibility.
