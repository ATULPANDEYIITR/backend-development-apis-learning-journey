# Nginx and Reverse Proxy Engineering

## 1. Technical Scope

This project examines Nginx and reverse proxy architecture through five independent implementations: Python, JavaScript, C++17, Java 17, and PostgreSQL.

The central engineering problem is how to receive client requests, identify the appropriate destination, distribute traffic across backend servers, secure external communication, serve static resources, and maintain service availability.

The implementations distinguish configuration management, request routing, load balancing, health management, TLS termination, and operational reporting.

## 2. Reverse Proxy Architecture

A reverse proxy receives requests on behalf of backend applications.

A client communicates with the proxy rather than directly accessing an internal application server.

The proxy determines the destination and forwards the request.

### Request flow

Client
→ DNS resolution
→ Reverse proxy listener
→ TLS termination
→ Virtual host selection
→ URL and location matching
→ Request validation
→ Load balancer
→ Upstream application
→ Response processing
→ Client

Static requests follow a separate path:

Client
→ Reverse proxy
→ Static location
→ Filesystem
→ HTTP response

### Forward proxy versus reverse proxy

| Property | Forward proxy | Reverse proxy |
|---|---|---|
| Represents | Client | Server infrastructure |
| Primary purpose | Client access control | Application delivery |
| Client awareness | Usually configured explicitly | Usually transparent |
| Typical use | Outbound filtering | Load balancing |
| Network position | Client side | Application entry point |

A reverse proxy provides a controlled entry point to services running on internal networks.

## 3. Nginx Configuration Model

Nginx organizes its configuration into contexts.

| Context | Responsibility |
|---|---|
| Main | Process-level settings |
| Events | Connection-processing settings |
| HTTP | HTTP server configuration |
| Server | Virtual host configuration |
| Location | URI-based request matching |
| Upstream | Backend server groups |

### Representative Nginx configuration

The following is a production-oriented configuration example for an HTTPS application gateway.

It assumes that the backend applications and static directory exist.

    worker_processes auto;

    events {
        worker_connections 4096;
    }

    http {
        upstream application_pool {
            least_conn;

            server 10.0.0.11:8001 max_fails=3 fail_timeout=10s;
            server 10.0.0.12:8002 max_fails=3 fail_timeout=10s;
            server 10.0.0.13:8003 max_fails=3 fail_timeout=10s;

            keepalive 64;
        }

        server {
            listen 80;
            server_name api.example.com;

            return 301 https://$host$request_uri;
        }

        server {
            listen 443 ssl;
            http2 on;

            server_name api.example.com;

            ssl_certificate /etc/nginx/certs/server.crt;
            ssl_certificate_key /etc/nginx/certs/server.key;

            ssl_protocols TLSv1.2 TLSv1.3;

            root /srv/www/public;

            location /static/ {
                alias /srv/www/public/;
                autoindex off;
                expires 5m;
            }

            location /api/ {
                proxy_pass http://application_pool;

                proxy_http_version 1.1;

                proxy_set_header Host $host;
                proxy_set_header X-Real-IP $remote_addr;
                proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                proxy_set_header X-Forwarded-Proto $scheme;

                proxy_connect_timeout 3s;
                proxy_send_timeout 30s;
                proxy_read_timeout 30s;
            }
        }
    }

The configuration separates HTTP redirection, HTTPS processing, static delivery, and application forwarding.

The `upstream` block defines backend servers. The `location` blocks determine which requests use those servers.

The trailing slash in `alias` and the URI matching rules must be considered carefully because Nginx handles `root` and `alias` differently.

The configuration is illustrative. Production deployment also requires certificate validation, access controls, resource limits, logging, and application-specific timeout decisions.

## 4. Load Balancing

Load balancing distributes incoming requests across multiple backend servers.

It improves capacity distribution and reduces dependence on one application instance.

### Round-robin

Round-robin selects backend servers sequentially.

Example:

| Request | Selected backend |
|---|---|
| 1 | API-1 |
| 2 | API-2 |
| 3 | API-3 |
| 4 | API-1 |
| 5 | API-2 |
| 6 | API-3 |

Advantages:

- Simple implementation.
- Low selection overhead.
- Predictable distribution.

Limitation:

- Does not account for different processing times or backend capacities.

### Least connections

Least-connections selects the backend with the smallest number of active connections.

It is useful when requests have different processing durations.

Advantages:

- Considers current connection pressure.
- Can improve distribution for long-running requests.

Limitation:

- Connection count is not necessarily equivalent to CPU usage or actual application workload.

### Weighted load balancing

Weighted balancing gives higher-capacity servers a larger share of traffic.

Example:

| Backend | Weight | Relative share |
|---|---:|---:|
| API-1 | 3 | 50% |
| API-2 | 2 | 33.33% |
| API-3 | 1 | 16.67% |

The implementation must account for backend availability and connection limits.

### Nginx algorithms

| Algorithm | Purpose |
|---|---|
| Round-robin | Sequential distribution |
| Least connections | Selects the least-connected backend |
| IP hash | Uses client address for affinity |
| Weighted distribution | Allocates traffic according to configured capacity |
| Generic hash | Uses a selected request attribute |

Session persistence should be introduced only when the application requires it. Stateless applications generally provide greater flexibility for balancing.

## 5. Upstream Servers and Health Management

An upstream is a group of backend servers that can receive proxied requests.

Each backend has an endpoint, connection capacity, health state, and operational metrics.

The implementations model the following states:

| State | Meaning |
|---|---|
| HEALTHY | Available for new requests |
| UNHEALTHY | Excluded from normal traffic |
| DRAINING | No new requests; existing connections may finish |
| DISABLED | Administratively unavailable |

### Health checks

Health checks establish whether a backend can serve traffic.

A health-check operation can inspect:

- TCP connectivity.
- HTTP response status.
- Response latency.
- Application-specific health endpoints.
- Consecutive failures.
- Consecutive successful recovery checks.

A backend should not necessarily become healthy after a single successful response. Recovery thresholds reduce rapid state changes caused by temporary network fluctuations.

Nginx open-source passive health monitoring and Nginx Plus active health checking are different capabilities. The Python, JavaScript, C++, and Java programs implement simplified health-state simulations rather than claiming to reproduce every Nginx health-check feature.

### Failure handling

A realistic failure workflow is:

1. A backend stops responding.
2. Requests to that backend fail or time out.
3. Health monitoring records the failure.
4. The configured failure threshold is reached.
5. The backend is marked unhealthy.
6. The load balancer excludes it.
7. Successful health observations permit recovery.

Connection draining is useful during deployments because it allows existing requests to finish before a backend is removed.

## 6. TLS Termination

TLS termination occurs when the reverse proxy decrypts incoming HTTPS traffic.

The proxy receives an encrypted client connection and processes the decrypted HTTP request.

It can then forward the request to an internal application server.

### TLS termination architecture

Client
→ HTTPS
→ Reverse proxy
→ TLS decryption
→ HTTP or HTTPS upstream
→ Backend application

There are two common approaches.

| Architecture | Description |
|---|---|
| TLS termination | HTTPS ends at the proxy |
| TLS passthrough | Encrypted traffic passes to another TLS endpoint |

TLS termination simplifies centralized certificate management.

It also enables the proxy to inspect HTTP requests, apply routing rules, and serve static resources.

The internal proxy-to-backend connection must still be protected when network confidentiality or compliance requirements demand it.

### Important security controls

- Use TLS 1.2 or TLS 1.3.
- Protect private keys with restrictive filesystem permissions.
- Renew certificates before expiration.
- Redirect HTTP to HTTPS where appropriate.
- Validate upstream certificates when using HTTPS upstreams.
- Avoid logging credentials and sensitive request bodies.
- Configure trusted proxy addresses correctly.
- Do not trust arbitrary client-supplied forwarding headers.

The `X-Forwarded-For` and `X-Forwarded-Proto` headers communicate client and connection information to backend applications.

These headers must be generated or sanitized by trusted proxy infrastructure.

## 7. Virtual Hosts and Request Routing

A virtual host allows one reverse proxy to serve multiple domain names.

The proxy identifies the requested hostname and selects the corresponding server configuration.

Example:

| Hostname | Destination |
|---|---|
| api.example.com | API application |
| admin.example.com | Administration service |
| static.example.com | Static content |

Location matching determines how requests are processed within a virtual host.

Typical routing patterns include:

- `/api/` for backend applications.
- `/static/` for static resources.
- `/health` for health reporting.
- `/admin/` for restricted administrative applications.

Nginx location matching includes exact, prefix, and regular-expression locations. Their precedence is not equivalent to simple substring matching.

The C++ and Java implementations use longest-prefix matching as an explicit simplified routing policy.

## 8. Static File Serving

Static file delivery allows Nginx to serve content directly without involving an application server.

Typical resources include:

- HTML documents.
- CSS stylesheets.
- JavaScript files.
- Images.
- Fonts.
- Public downloads.

### Benefits

- Reduces application-server workload.
- Avoids unnecessary backend requests.
- Supports caching.
- Provides efficient file transfer.
- Separates frontend delivery from API processing.

### Important configuration distinctions

`root` appends the request URI to a filesystem directory.

`alias` replaces the matched location prefix with a configured filesystem directory.

Incorrect path handling can expose files outside the intended public directory.

The Python and JavaScript implementations resolve paths against a fixed static root and reject path traversal attempts.

The JavaScript implementation streams files rather than loading entire files into memory.

Production deployments should also consider symbolic links, filesystem permissions, content types, cache headers, and file-size limits.

## 9. Python Implementation

File: `reverse_proxy.py`

The Python program provides an executable HTTP reverse proxy using the standard library.

### Main components

| Component | Responsibility |
|---|---|
| `Upstream` | Backend state and connection counters |
| `LoadBalancer` | Backend selection |
| `ProxyConfig` | Immutable proxy configuration |
| `ProxyApplication` | Routing and forwarding |
| `RequestHandler` | HTTP request processing |

### Implemented behavior

- HTTP request forwarding.
- Round-robin balancing.
- Least-connections balancing.
- TLS termination using Python SSL.
- Static file serving.
- Request-size validation.
- Response-size limits.
- Upstream failure tracking.
- JSON health endpoint.
- Logging and exception handling.

The `ThreadingHTTPServer` allows concurrent request processing.

The implementation uses a standard-library HTTP client for forwarding. It reads bounded responses into memory, so it is intended as a learning implementation rather than a high-throughput production replacement for Nginx.

Run tests with:

`python reverse_proxy.py --test`

Run the proxy with:

`python reverse_proxy.py`

Run with TLS using:

`python reverse_proxy.py --tls-cert server.crt --tls-key server.key`

The example upstream applications must be running on ports 8001 and 8002.

## 10. JavaScript Implementation

File: `reverse_proxy.js`

The Node.js implementation emphasizes asynchronous processing, streaming, and event-driven health management.

### Main components

| Component | Responsibility |
|---|---|
| `Upstream` | Backend lifecycle and counters |
| `LoadBalancer` | Backend selection |
| `ReverseProxy` | Request processing and server lifecycle |
| `EventEmitter` | Health-state notifications |
| `Promise` | Asynchronous operation coordination |

### Engineering decisions

Node.js uses non-blocking network operations to handle multiple concurrent connections.

The implementation uses:

- `http` for ordinary HTTP communication.
- `https` for TLS termination and HTTPS upstreams.
- `fs` for static resource streaming.
- `URL` for endpoint parsing.
- `EventEmitter` for backend health transitions.
- `Promise` for asynchronous request handling.

Static resources use filesystem streams to avoid unnecessary memory allocation.

The proxy forwards requests through an upstream HTTP client and propagates response streams to the client.

The health monitor periodically evaluates backend endpoints.

Run:

`node reverse_proxy.js`

Run validation tests:

`node reverse_proxy.js --test`

TLS can be enabled with `TLS_CERT` and `TLS_KEY` environment variables.

Production deployments should use connection pooling, careful backpressure handling, trusted forwarding-header policies, graceful draining, and stronger health-check isolation.

## 11. C++17 Implementation

File: `reverse_proxy.cpp`

The C++ implementation focuses on deterministic request routing and a repository-independent governance engine for proxy infrastructure.

### Main components

| Component | Responsibility |
|---|---|
| `Backend` | Backend state and counters |
| `ProxyRequest` | Request representation |
| `ProxyRoute` | Route definition |
| `TLSConfiguration` | TLS policy |
| `ProxyPolicy` | Request and health limits |
| `LoadBalancer` | Balancing algorithms |
| `ReverseProxyEngine` | Routing and policy evaluation |

### Implemented algorithms

- Round-robin.
- Least-connections.
- Weighted round-robin.

The program uses STL containers and algorithms for backend selection, virtual-host lookup, route matching, and validation.

It uses explicit state transitions for healthy, unhealthy, and draining backends.

The route-selection method returns a structured destination classification for API, static, health, and HTTPS redirection decisions.

Compile:

`g++ -std=c++17 -O2 -Wall -Wextra -pedantic reverse_proxy.cpp -o reverse_proxy`

Run:

`./reverse_proxy`

This implementation is a routing and governance simulator. It does not create network listeners or perform actual TLS encryption.

## 12. Java 17 Implementation

File: `ReverseProxyEnterprise.java`

The Java implementation emphasizes enterprise configuration management and domain separation.

### Main components

| Component | Responsibility |
|---|---|
| `BackendConfig` | Validated backend configuration |
| `TLSConfiguration` | TLS settings |
| `ProxyPolicy` | Operational constraints |
| `ProxyRoute` | Routing definition |
| `Request` | Immutable request data |
| `Backend` | Mutable backend lifecycle |
| `UpstreamPool` | Backend selection |
| `RoutingService` | Virtual-host routing |
| `ReverseProxyService` | Request evaluation and metrics |

Java records represent immutable configuration and request data.

Enums constrain protocol, route, health, and balancing states.

The `UpstreamPool` supports three balancing strategies.

The `RoutingService` performs host validation, method validation, route matching, and request-size evaluation.

The `ReverseProxyService` maintains accepted and rejected request metrics.

Compile:

`javac ReverseProxyEnterprise.java`

Run:

`java ReverseProxyEnterprise`

The program is a domain and policy implementation. It does not establish actual HTTP connections.

## 13. PostgreSQL Implementation

File: `reverse_proxy.sql`

The database implementation models the configuration and operational information associated with a reverse proxy platform.

### Relational architecture

| Table | Purpose |
|---|---|
| `environments` | Environment separation |
| `proxy_instances` | Proxy listeners |
| `tls_profiles` | TLS configuration |
| `virtual_hosts` | Hostname definitions |
| `upstream_pools` | Backend groups |
| `backend_servers` | Backend endpoints |
| `routing_rules` | URI routing |
| `static_resources` | Static file configuration |
| `health_check_policies` | Health-check settings |
| `health_check_results` | Health observations |
| `proxy_requests` | Request history |
| `backend_metrics` | Performance measurements |
| `configuration_versions` | Configuration history |
| `configuration_events` | Deployment events |

### Referential integrity

Primary keys identify individual records.

Foreign keys preserve relationships between environments, proxies, virtual hosts, routing rules, and upstream pools.

Unique constraints prevent duplicate listeners, hostnames, backend identifiers, and configuration versions.

Check constraints enforce valid ports, connection limits, weights, timeouts, and metric ranges.

### Database automation

The script includes:

- Health-result triggers.
- Backend metric updates.
- Cross-environment route validation.
- Backend selection functions.
- Request completion procedures.
- Route eligibility evaluation.
- Traffic and backend reporting views.

`SELECT ... FOR UPDATE SKIP LOCKED` supports concurrent backend selection within the database transaction.

This demonstrates a database-coordinated selection model. It is not the recommended way to coordinate every request in a high-throughput Nginx deployment.

### Transaction handling

Configuration creation and sample-data insertion use a transaction.

Backend selection is demonstrated inside a separate transaction that is rolled back to avoid permanently changing demonstration state.

Execute:

`psql -v ON_ERROR_STOP=1 -f reverse_proxy.sql`

The script requires PostgreSQL 14 or later.

## 14. Performance Engineering

Reverse proxy performance depends on network behavior, backend capacity, connection management, and request processing.

### Important performance variables

| Variable | Effect |
|---|---|
| Worker processes | Parallel connection processing |
| Worker connections | Maximum connections per worker |
| Keepalive | Reuse of upstream connections |
| Connect timeout | Maximum connection-establishment wait |
| Read timeout | Maximum wait for upstream response activity |
| Send timeout | Maximum wait while transmitting data |
| Buffering | Memory and disk usage for proxied data |
| Cache duration | Frequency of static resource retrieval |
| Backend capacity | Maximum sustainable application workload |

### Capacity estimation

A simplified theoretical connection estimate is:

`Maximum connections = worker_processes × worker_connections`

This is not a guaranteed client capacity.

File descriptors, operating-system limits, upstream connections, memory, worker configuration, and network resources impose additional restrictions.

### Little's Law

The relationship between concurrency, throughput, and response time is:

`L = λ × W`

Where:

- `L` represents average concurrent requests.
- `λ` represents average request arrival rate.
- `W` represents average time spent processing each request.

This relationship helps estimate expected concurrency under stable operating conditions.

It does not directly establish safe backend capacity.

## 15. Security Engineering

Reverse proxies are security boundaries and must be configured accordingly.

### Request security

- Reject malformed request paths.
- Limit request body sizes.
- Restrict supported HTTP methods.
- Prevent path traversal.
- Validate virtual hostnames.
- Avoid forwarding untrusted headers.
- Configure appropriate request timeouts.
- Protect administrative and health endpoints.

### TLS security

- Restrict supported TLS versions.
- Protect private keys.
- Validate upstream certificates.
- Monitor certificate expiration.
- Disable weak cipher configurations.
- Redirect HTTP traffic when required.

### Infrastructure security

- Restrict access to internal backend networks.
- Prevent direct public access to application servers.
- Apply firewall rules.
- Restrict filesystem access.
- Avoid exposing internal addresses in public error messages.
- Monitor abnormal request rates.
- Apply rate limiting and connection limits.
- Keep operational logs free of secrets.

A reverse proxy does not automatically provide complete application security. Authentication, authorization, application validation, and network segmentation remain separate responsibilities.

## 16. Failure Modes and Operational Considerations

| Failure | Expected handling |
|---|---|
| Backend unavailable | Exclude unhealthy backend |
| All backends unavailable | Return service-unavailable response |
| Backend timeout | Terminate or fail the request |
| Invalid hostname | Reject request |
| Invalid path | Reject request |
| Oversized request | Return HTTP 413 |
| Missing static file | Return HTTP 404 |
| Invalid TLS certificate | Fail secure startup or connection validation |
| Configuration error | Reject deployment |
| Backend connection saturation | Exclude or defer selection |
| Deployment in progress | Drain existing backend connections |

A production deployment should distinguish connection failures, application failures, client cancellation, and proxy-generated errors.

Retries must be carefully controlled. Retrying non-idempotent operations such as payment submissions can produce duplicate side effects.

A retry policy should account for HTTP method, application idempotency, timeout budget, and the number of permitted attempts.

## 17. Implementation Comparison

| Area | Python | JavaScript | C++17 | Java 17 | PostgreSQL |
|---|---|---|---|---|---|
| HTTP forwarding | Implemented | Implemented | Simulated | Simulated | Recorded |
| TLS termination | Implemented | Implemented | Policy model | Policy model | Configuration model |
| Load balancing | Implemented | Implemented | Implemented | Implemented | SQL selection |
| Health management | Simulated | Simulated | Implemented | Implemented | Trigger-based |
| Static delivery | Implemented | Implemented | Routing model | Routing model | Metadata |
| Virtual hosts | Single listener | Single listener | Implemented | Implemented | Implemented |
| Request validation | Implemented | Implemented | Implemented | Implemented | Constraints |
| Operational metrics | Backend counters | Backend counters | Backend counters | Backend counters | Reporting views |

The Python and JavaScript programs perform network operations.

The C++ and Java programs focus on routing decisions, backend lifecycle, and policy enforcement.

The PostgreSQL implementation stores configuration and operational records.

These implementations have related domain concepts but different execution responsibilities.

## 18. Practical Architecture Distinctions

Several concepts must remain separate.

**Reverse proxy:** The component that receives and forwards client requests.

**Load balancer:** The component or algorithm that chooses an available backend.

**TLS termination:** The process of decrypting HTTPS connections at the proxy.

**Virtual host:** A configuration selected using the requested hostname.

**Location routing:** The selection of a processing rule based on the request URI.

**Upstream pool:** A group of backend servers available for forwarding.

**Health check:** An observation used to assess backend availability.

**Static file server:** A component that returns filesystem resources without forwarding requests to application servers.

**Connection draining:** The controlled removal of a backend while allowing existing connections to complete.

**Reverse proxy cache:** A storage layer that can reuse eligible responses rather than repeatedly contacting upstream servers.

These capabilities work together but solve different infrastructure problems.
