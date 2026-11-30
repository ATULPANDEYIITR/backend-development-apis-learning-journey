# gRPC: RPC Model, Protocol Buffers, Services, Stubs and Streaming

## 1. Project Overview

This project implements an educational model of gRPC architecture across Python, JavaScript, C++17, Java 17 and PostgreSQL.

It examines the mechanisms that allow applications to communicate through remote procedure calls using structured messages and defined service contracts.

The central architecture consists of:

- Remote Procedure Call (RPC).
- Protocol Buffers (Protobuf).
- Service definitions.
- RPC method descriptors.
- Client stubs.
- Server implementations.
- Request and response serialization.
- Unary communication.
- Server-streaming communication.
- Client-streaming communication.
- Bidirectional-streaming communication.
- Metadata and deadlines.
- Error propagation.
- Service discovery and authorization.

The implementations use an in-memory RPC execution model and a compatible subset of the Protocol Buffer wire format. They demonstrate the application-level concepts without claiming to implement the complete gRPC HTTP/2 transport.

## 2. RPC Model

Remote Procedure Call allows a client application to invoke a method exposed by a remote service.

The client interacts with a method through a local interface. The communication infrastructure handles the request and response exchange.

A typical RPC operation follows this sequence:

1. The client constructs a request.
2. The client stub prepares the request.
3. The request is serialized.
4. The request is transmitted to the server.
5. The server identifies the requested service method.
6. The server deserializes the request.
7. The service executes the requested operation.
8. The response is serialized.
9. The client receives and deserializes the response.

### RPC architecture

    Client Application
          |
          v
    Client Stub
          |
          v
    Serialization
          |
          v
    HTTP/2 Transport
          |
          v
    Server Runtime
          |
          v
    Service Method
          |
          v
    Response Serialization
          |
          v
    Client Application

The HTTP/2 transport shown in the architecture is part of actual gRPC. The source programs in this project simulate the application-level request and response lifecycle.

### Local calls and remote calls

A local function call executes within the same application process.

An RPC crosses an application boundary. The caller must account for network latency, serialization, remote failures, deadlines, authentication and service availability.

An RPC cannot safely be treated as an ordinary local function call because its execution depends on another system.

## 3. Protocol Buffers

Protocol Buffers is a language-neutral, platform-neutral serialization format.

It defines structured messages through a schema. The schema determines field names, field numbers and field types.

### Example contract

The following contract represents a user lookup service:

    syntax = "proto3";

    package enterprise.users.v1;

    service UserService {
      rpc GetUser(UserRequest) returns (User);

      rpc ListUsers(UserRequest)
          returns (stream User);

      rpc UploadUsers(stream User)
          returns (UploadResult);

      rpc SynchronizeUsers(stream UserRequest)
          returns (stream User);
    }

    message UserRequest {
      uint64 user_id = 1;
    }

    message User {
      uint64 user_id = 1;
      string name = 2;
      string email = 3;
    }

    message UploadResult {
      uint64 received = 1;
    }

This contract defines four RPC methods and four message types.

### Field numbers

A Protocol Buffer field has a numeric identifier.

| Field | Name | Type |
|---|---|---|
| 1 | user_id | uint64 |
| 2 | name | string |
| 3 | email | string |

Field numbers identify fields in the encoded message. They are not simply positional array indexes.

Once a field number is used in a published schema, it should not be reassigned to a different meaning.

Removed field numbers should be reserved in the schema to avoid accidental reuse.

### Wire types

The implementations demonstrate two important Protocol Buffer wire types:

| Wire type | Number | Purpose |
|---|---:|---|
| Varint | 0 | Integer values |
| Fixed64 | 1 | Fixed-width 64-bit values |
| Length-delimited | 2 | Strings, bytes and embedded messages |
| Fixed32 | 5 | Fixed-width 32-bit values |

The Python implementation also demonstrates decoding fixed-width fields.

A field key combines its field number and wire type:

`key = (field_number << 3) | wire_type`

For example, an integer field numbered 1 uses a varint wire type.

### Serialization

Serialization transforms an application message into bytes.

Deserialization reconstructs the application message from those bytes.

The source programs implement the varint and length-delimited mechanisms used by their example messages.

The custom implementations intentionally support only a subset of the Protocol Buffer wire format. They are not replacements for the official Protocol Buffer compiler or generated serialization libraries.

### Schema evolution

A service contract may evolve as applications develop.

Compatible schema changes generally include:

- Adding a new optional field.
- Adding a new field with an appropriate default.
- Adding new RPC methods without changing existing method semantics.

Potentially incompatible changes include:

- Reusing a previously assigned field number.
- Changing the meaning of an existing field.
- Changing a field to an incompatible wire representation.
- Changing request or response semantics without coordinated client updates.

Backward compatibility must be evaluated against the actual schema and the behavior of existing clients.

## 4. Services and RPC Methods

A service groups related remote methods.

The `UserService` contains four operations.

Each method defines a request type, response type and streaming behavior.

| Method | Request | Response | RPC type |
|---|---|---|---|
| GetUser | UserRequest | User | Unary |
| ListUsers | UserRequest | User stream | Server streaming |
| UploadUsers | User stream | UploadResult | Client streaming |
| SynchronizeUsers | UserRequest stream | User stream | Bidirectional streaming |

### Service implementation

A service implementation contains the actual business logic.

For example, `GetUser` performs a user lookup using an identifier.

Its responsibilities include:

- Validating the request.
- Accessing application data.
- Handling missing records.
- Returning a structured response.
- Propagating appropriate errors.

The service implementation is distinct from the service definition.

The definition specifies the communication contract. The implementation provides the behavior.

## 5. Client Stubs

A client stub is the client-side interface used to invoke remote methods.

It hides serialization and communication details from the application.

A generated gRPC stub typically exposes methods corresponding to the service definition.

For example, a client application can conceptually invoke:

`GetUser(UserRequest)`

The stub manages the request lifecycle through the gRPC runtime.

### Stub responsibilities

- Constructing or accepting request messages.
- Applying call metadata.
- Applying deadlines.
- Serializing requests.
- Invoking the appropriate RPC method.
- Deserializing responses.
- Exposing streaming interfaces.
- Propagating status codes and errors.

A client stub does not contain the server's business implementation.

## 6. Server Runtime

The server runtime receives RPC requests and dispatches them to registered service methods.

Its responsibilities include:

- Service registration.
- Method registration.
- Request deserialization.
- Method dispatch.
- Authentication and authorization integration.
- Deadline enforcement.
- Response serialization.
- Status propagation.
- Connection and transport management.

Actual gRPC servers use HTTP/2 and the gRPC message framing protocol.

The HTTP/2 transport supports multiplexing multiple RPC calls over a connection.

The source implementations use service registries and in-memory dispatch to demonstrate the corresponding application-level behavior.

## 7. Four RPC Communication Patterns

The four RPC patterns differ according to how many request and response messages can be exchanged during one RPC.

### 7.1 Unary RPC

<text>Concept:</text> One request produces one response.

    Client                  Server
      |                        |
      |------ Request -------->|
      |                        |
      |<----- Response --------|
      |                        |

Example:

`GetUser(UserRequest) returns (User)`

The client sends a user identifier and receives one user message.

Characteristics:

- Simple request-response structure.
- Appropriate for individual lookups.
- Straightforward error handling.
- Common for conventional service operations.

The Python, JavaScript, C++ and Java implementations demonstrate unary lookup operations.

### 7.2 Server-streaming RPC

Concept: One request produces multiple responses.

    Client                  Server
      |                        |
      |------ Request -------->|
      |                        |
      |<----- Response 1 ------|
      |<----- Response 2 ------|
      |<----- Response 3 ------|
      |                        |
      |<----- Stream End ------|

Example:

`ListUsers(UserRequest) returns (stream User)`

The client submits one request. The server produces multiple user messages.

Applications include:

- Event subscriptions.
- Monitoring updates.
- Large result sets.
- Continuous status reporting.
- Data feeds.

The client consumes each response rather than waiting for one large response object.

### 7.3 Client-streaming RPC

Concept: Multiple requests produce one response.

    Client                  Server
      |                        |
      |------ Request 1 ------>|
      |------ Request 2 ------>|
      |------ Request 3 ------>|
      |                        |
      |------ Stream End ----->|
      |                        |
      |<----- Response --------|

Example:

`UploadUsers(stream User) returns (UploadResult)`

The client transmits multiple user messages. The server processes the stream and returns an aggregate result.

Applications include:

- Bulk data submission.
- Telemetry ingestion.
- Batch uploads.
- Data synchronization.
- Sensor measurements.

The final response can contain a count, processing status or aggregate result.

### 7.4 Bidirectional-streaming RPC

Concept: Both client and server exchange multiple messages.

    Client                  Server
      |                        |
      |------ Request 1 ------>|
      |<----- Response 1 ------|
      |------ Request 2 ------>|
      |------ Request 3 ------>|
      |<----- Response 2 ------|
      |<----- Response 3 ------|
      |                        |

Example:

`SynchronizeUsers(stream UserRequest) returns (stream User)`

Both sides have independent message streams.

The server does not have to wait for the client to finish sending every request before producing a response.

Applications include:

- Interactive communication.
- Real-time synchronization.
- Collaborative applications.
- Monitoring systems.
- Continuous event processing.

Bidirectional streaming is not equivalent to sending one large request followed by one large response.

## 8. Streaming, Backpressure and Flow Control

Streaming allows messages to be exchanged incrementally.

This can reduce the need to construct and retain an entire dataset in memory.

A production streaming implementation must consider:

- Message ordering.
- Stream termination.
- Cancellation.
- Consumer processing speed.
- Producer processing speed.
- Buffer capacity.
- Memory usage.
- Network flow control.
- Error propagation.

### Backpressure

Backpressure prevents a producer from continuously sending messages when the consumer cannot process them at the same rate.

The JavaScript implementation provides an asynchronous channel with a bounded buffer.

When the buffer reaches its capacity, producers wait until the consumer reads messages.

This demonstrates application-level backpressure.

Actual gRPC flow control also operates through HTTP/2 transport mechanisms.

### Message ordering

Messages within a stream are processed in their stream order.

Applications should not assume that separate RPC calls have a global ordering relationship.

If multiple calls modify the same resource, the application must implement the required concurrency and consistency controls.

### Stream termination

A stream must have a defined completion behavior.

The communication lifecycle can end through:

- Normal completion.
- Client cancellation.
- Server cancellation.
- Deadline expiration.
- Transport failure.
- Application-level failure.

A production implementation must release resources when a stream terminates.

## 9. Metadata and Deadlines

### Metadata

Metadata carries additional information associated with an RPC.

Common examples include:

- Authentication credentials.
- Request correlation identifiers.
- Client application identifiers.
- Trace identifiers.
- Tenant identifiers.

Metadata is distinct from the Protocol Buffer request message.

It belongs to the RPC call context rather than the business message schema.

Sensitive metadata should not be logged indiscriminately.

### Deadlines

A deadline specifies the time by which an RPC must finish.

For example, a client can set a five-second deadline.

If the operation cannot complete within that period, the RPC should terminate with `DEADLINE_EXCEEDED`.

Deadlines prevent operations from consuming resources indefinitely.

A service should propagate the remaining time to downstream RPC calls rather than assigning an unrelated unlimited timeout.

### Cancellation

Cancellation allows a client or server to terminate an active RPC.

The application should respond to cancellation by stopping unnecessary work and releasing resources.

Cancellation does not automatically reverse business operations that have already been committed.

## 10. Status Codes and Error Handling

gRPC uses structured status codes to represent RPC outcomes.

| Status | Meaning | Typical condition |
|---|---|---|
| OK | Successful execution | Operation completed |
| CANCELLED | Operation cancelled | Client cancellation |
| INVALID_ARGUMENT | Invalid input | Malformed request |
| DEADLINE_EXCEEDED | Deadline expired | Slow service |
| NOT_FOUND | Resource missing | Unknown identifier |
| PERMISSION_DENIED | Access denied | Authorization failure |
| RESOURCE_EXHAUSTED | Resource limit reached | Message or quota limit |
| UNIMPLEMENTED | Unsupported operation | Unknown RPC method |
| INTERNAL | Internal service error | Unexpected server failure |
| UNAVAILABLE | Service unavailable | Server outage |

Error handling should distinguish application failures from infrastructure failures.

For example, a missing user should return `NOT_FOUND`, not `INTERNAL`.

A temporary service outage should not be treated as an invalid request.

### Retry considerations

Retries are useful for certain transient failures.

They must be designed carefully.

A client should consider:

- Whether the error is retryable.
- Whether the request is idempotent.
- Whether the deadline permits another attempt.
- Whether exponential backoff is appropriate.
- Whether retry limits are configured.

Retrying a non-idempotent operation can create duplicate business effects.

## 11. Python Implementation

The Python program models the RPC lifecycle through classes, dataclasses, iterators and concurrent execution.

### Main components

| Component | Responsibility |
|---|---|
| `StatusCode` | Defines RPC outcomes |
| `RpcError` | Carries structured failures |
| `encode_varint` | Encodes integer values |
| `decode_varint` | Decodes integer values |
| `UserRequest` | Represents a request message |
| `User` | Represents a response message |
| `RpcContext` | Manages metadata, deadlines and cancellation |
| `UserService` | Implements application operations |
| `RpcServer` | Registers and dispatches methods |
| `UserServiceStub` | Exposes client operations |

### Engineering decisions

The Python implementation uses:

- Dataclasses for immutable messages.
- Dictionaries for user storage and service registration.
- Iterators for streaming.
- A thread pool for concurrent requests.
- Exceptions for RPC failures.
- Assertions for serialization and validation tests.

The service registry separates method registration from service execution.

The stub serializes and deserializes messages to demonstrate communication boundaries.

The concurrent request example illustrates independent calls to a shared service.

## 12. JavaScript Implementation

The JavaScript program emphasizes asynchronous execution and streaming behavior.

### Main components

| Component | Responsibility |
|---|---|
| `RpcServer` | Service registry and dispatch |
| `UserService` | Business logic |
| `UserServiceStub` | Client invocation |
| `AsyncChannel` | Asynchronous message transport model |
| `RpcContext` | Deadline and cancellation management |
| `authenticationInterceptor` | Request authorization |
| `EventEmitter` | Server lifecycle events |

### Engineering decisions

The implementation uses:

- ES classes for domain components.
- Maps for service and user registries.
- Sets for duplicate detection.
- Promises for asynchronous operations.
- Async generators for streaming.
- Async iterators for message consumption.
- Event emitters for server lifecycle notifications.
- Interceptors for authorization.

### Bounded asynchronous channels

The `AsyncChannel` class provides a bounded queue.

The producer waits when the queue reaches its configured capacity.

The consumer releases buffer capacity by reading messages.

This prevents an unrestricted producer from continuously accumulating messages in application memory.

## 13. C++17 Implementation

The C++ program emphasizes domain modeling, explicit state and strongly typed interfaces.

### Main components

| Component | Responsibility |
|---|---|
| `RpcException` | Typed RPC failure |
| `UserRequest` | Request structure |
| `User` | Response structure |
| `RpcContext` | Deadline and cancellation |
| `RpcStream<T>` | Generic stream |
| `UserService` | Business operations |
| `RpcServer` | Method registry |
| `UserServiceStub` | Client-facing interface |

### Engineering decisions

The implementation uses:

- Structures for domain messages.
- Enumerations for RPC method types and status codes.
- STL maps for user and method registries.
- Sets for duplicate detection.
- Vectors for message streams.
- Optional values for decoding fields.
- Exceptions for invalid requests.
- Move semantics for stream ownership.

The generic `RpcStream<T>` allows the same stream abstraction to carry different message types.

This is useful because client streams and server streams do not necessarily contain the same message type.

## 14. Java 17 Implementation

The Java program emphasizes enterprise service architecture and explicit interface contracts.

### Main components

| Component | Responsibility |
|---|---|
| `RpcServer` | Service method registry |
| `UserService` | Service interface |
| `UserServiceImpl` | Business implementation |
| `UserServiceStub` | Client interface |
| `RpcContext` | Metadata and deadlines |
| `RpcStream<T>` | Generic stream |
| `AuthenticationInterceptor` | Authorization |
| `ConcurrentRpcExecutor` | Concurrent request execution |
| `RpcTests` | Message validation |

### Engineering decisions

The implementation uses:

- Java records for immutable messages.
- Interfaces for service contracts.
- Generic classes for streaming.
- Concurrent collections for shared service data.
- Executor services for concurrent execution.
- Custom exceptions for RPC status handling.
- Interceptors for authentication.

The service interface is separate from the implementation.

This allows a service implementation to be replaced without changing the client-facing contract.

The example authentication interceptor demonstrates the location of an authorization check. A production interceptor must validate credentials through an appropriate identity system and secure transport.

## 15. PostgreSQL Implementation

The database models the gRPC control plane and operational records.

It does not implement the gRPC transport itself.

### Database architecture

    Service Owners
          |
          v
    Protocol Contracts
          |
          v
    Message Definitions
          |
          v
    RPC Services
          |
          v
    RPC Methods
          |
          v
    Applications
          |
          v
    Access Policies
          |
          v
    Service Instances
          |
          v
    RPC Calls
          |
          v
    RPC Messages
          |
          v
    Metadata and Audit Events

### Main tables

| Table | Purpose |
|---|---|
| `service_owners` | Service ownership |
| `proto_contracts` | Protocol contract versions |
| `proto_messages` | Message definitions |
| `proto_fields` | Protocol field definitions |
| `rpc_services` | Registered services |
| `rpc_methods` | RPC method definitions |
| `rpc_applications` | Client and server identities |
| `service_instances` | Service deployment instances |
| `rpc_access_policies` | Method-level authorization |
| `rpc_calls` | RPC execution records |
| `rpc_messages` | Request and response payloads |
| `rpc_metadata` | Call-level metadata |
| `rpc_audit_events` | Operational audit records |

### Streaming representation

The `rpc_messages` table stores individual messages.

Each record includes:

- RPC call identifier.
- Message direction.
- Sequence number.
- Serialized payload.
- Payload size.
- Creation timestamp.

A sequence number preserves message ordering within each direction of an individual RPC.

The unique constraint on `(call_id, direction, sequence_number)` prevents duplicate sequence positions.

### Method streaming characteristics

The `rpc_methods` table stores the method type.

Generated columns derive the client-streaming and server-streaming properties.

| Method type | Client streaming | Server streaming |
|---|---|---|
| Unary | False | False |
| Server streaming | False | True |
| Client streaming | True | False |
| Bidirectional streaming | True | True |

These distinctions make it possible to validate whether a recorded call follows the declared communication pattern.

### Access control

The `rpc_access_policies` table defines which applications can invoke specific methods.

The call-validation trigger checks:

- Method availability.
- Client application availability.
- Authorization policy.
- Deadline validity.
- Request message size.

The database policy model complements application-level authentication and authorization. It does not replace secure credential validation at the network boundary.

### State management

RPC calls have explicit lifecycle states:

`CREATED → ACTIVE → COMPLETED`

Alternative terminal states include:

- `FAILED`
- `CANCELLED`
- `DEADLINE_EXCEEDED`

A trigger prevents invalid state transitions.

A completion trigger calculates the execution duration.

### Reporting

The SQL implementation includes queries for:

- Service registry retrieval.
- RPC execution history.
- Streaming message sequences.
- Method performance.
- Failure counts.
- Payload volume.
- Invocation eligibility.
- Deadline processing.

The `rpc_method_statistics` function aggregates method-level operational metrics.

The `expire_overdue_calls` procedure processes calls whose deadlines have expired.

## 16. gRPC Compared with REST

gRPC and REST are different approaches to application communication.

| Characteristic | gRPC | Typical REST API |
|---|---|---|
| Communication model | RPC | Resource-oriented |
| Contract | Protocol Buffers or supported alternatives | Commonly OpenAPI |
| Transport | HTTP/2 for standard gRPC | Commonly HTTP/1.1 or HTTP/2 |
| Serialization | Commonly Protocol Buffers | Commonly JSON |
| Streaming | Four RPC patterns | Usually implemented through separate mechanisms |
| Browser integration | Requires suitable browser support or a gateway | Direct HTTP support |
| Method invocation | Service method | HTTP method and resource |
| Typical use | Service-to-service communication | Web and public APIs |

Neither approach is universally superior.

The choice depends on client compatibility, communication patterns, operational requirements and the service architecture.

## 17. gRPC and HTTP/2

Standard gRPC uses HTTP/2.

HTTP/2 provides several important transport capabilities.

### Multiplexing

Multiple streams can share a single connection.

This reduces the need to establish a separate connection for each RPC.

### Binary framing

HTTP/2 uses binary frames to transport data.

gRPC adds its own message framing to identify individual messages.

### Flow control

HTTP/2 provides flow-control mechanisms that help regulate data transfer.

These mechanisms are especially important when applications exchange large or continuous streams.

### Headers and trailers

gRPC uses HTTP/2 headers and trailers to carry call information and final RPC status.

The final status is normally communicated through gRPC status metadata.

### TLS

Production gRPC deployments commonly use TLS to protect communications.

Service identity and authorization must also be addressed independently of encryption.

## 18. gRPC Failure Modes

A production service must account for several failure categories.

| Failure | Cause | Handling |
|---|---|---|
| Invalid argument | Incorrect request | Validate before execution |
| Not found | Missing resource | Return structured status |
| Deadline exceeded | Slow operation | Enforce deadlines |
| Unavailable | Service outage | Controlled retry |
| Permission denied | Failed authorization | Reject request |
| Resource exhausted | Quota or message limit | Apply limits |
| Cancelled | Client or server cancellation | Release resources |
| Internal | Unexpected service failure | Log safely and return structured status |
| Schema mismatch | Incompatible contract | Apply compatibility controls |
| Stream interruption | Connection or processing failure | Terminate or recover according to application semantics |

An RPC failure does not necessarily establish whether a remote business operation was executed.

For example, a connection may fail after a server commits an operation but before the response reaches the client.

Idempotency keys and application-level transaction design are important for operations that must not execute twice.

## 19. Performance Considerations

### Serialization overhead

Protocol Buffers generally provides compact binary serialization compared with verbose text-based formats.

Actual performance depends on message structure, implementation and workload.

### Message size

Large messages consume network bandwidth and memory.

Applications should configure appropriate maximum message sizes.

### Streaming

Streaming avoids requiring every message to be accumulated into a single large response.

Applications must still control buffering and consumer speed.

### Connection reuse

Reusing HTTP/2 connections reduces repeated connection establishment overhead.

### Concurrency

Multiple independent RPC calls can execute concurrently.

Shared application state must be protected through suitable synchronization and transaction controls.

### Database access

Service methods that access relational databases should use connection pooling, indexed queries and controlled transaction boundaries.

The PostgreSQL implementation provides indexes for method lookup, call history and message retrieval.

## 20. Security Considerations

A production gRPC deployment should include:

- TLS encryption.
- Server identity verification.
- Client authentication.
- Method-level authorization.
- Request validation.
- Message size restrictions.
- Deadline enforcement.
- Rate limiting.
- Audit logging.
- Secret management.
- Sensitive metadata protection.
- Dependency and schema management.

Authentication establishes the identity of a caller.

Authorization determines which operations that caller may execute.

These are separate controls.

A valid authenticated client should not automatically receive access to every service method.

Serialized Protocol Buffer messages should also be treated as untrusted input.

## 21. Running the Source Programs

The five implementations use different execution models.

| Language | File | Runtime |
|---|---|---|
| Python | `grpc_demo.py` | Python 3.10+ |
| JavaScript | `grpc_demo.js` | Node.js 20+ |
| C++17 | `grpc_demo.cpp` | C++17 compiler |
| Java 17 | `GrpcEnterpriseDemo.java` | JDK 17 |
| PostgreSQL | `grpc_platform.sql` | PostgreSQL 15+ |

### Python

The Python implementation uses standard-library modules.

Run with:

`python grpc_demo.py`

### JavaScript

The JavaScript implementation uses Node.js built-in modules.

Run with:

`node grpc_demo.js`

### C++17

Compile with:

`g++ -std=c++17 -O2 -Wall -Wextra grpc_demo.cpp -o grpc_demo`

Run with:

`./grpc_demo`

On Windows:

`g++ -std=c++17 -O2 -Wall -Wextra grpc_demo.cpp -o grpc_demo.exe`

`.\grpc_demo.exe`

### Java 17

Compile with:

`javac GrpcEnterpriseDemo.java`

Run with:

`java GrpcEnterpriseDemo`

### PostgreSQL

Execute the SQL script using:

`psql -U postgres -d postgres -f grpc_platform.sql`

The database user must have permission to create schemas, tables, functions, procedures and triggers.

The script creates the `grpc_platform` schema and its demonstration records.

## 22. Important Implementation Limitations

The source files deliberately separate the educational RPC model from a production gRPC implementation.

| Capability | Included in this project | Actual gRPC requirement |
|---|---|---|
| RPC method model | Yes | Yes |
| Protocol Buffer wire subset | Yes | Official serialization implementation |
| Service contracts | Modeled | `.proto` definitions |
| Client stub behavior | Simulated | Generated stubs and runtime |
| Server dispatch | In-memory | gRPC server runtime |
| Unary RPC | Simulated | HTTP/2 gRPC transport |
| Server streaming | Simulated | HTTP/2 streaming |
| Client streaming | Simulated | HTTP/2 streaming |
| Bidirectional streaming | Simulated | HTTP/2 streaming |
| Metadata | Modeled | gRPC metadata |
| Deadlines | Modeled | Runtime deadline propagation |
| Cancellation | Modeled | Runtime cancellation |
| Authentication | Demonstrated | Production identity integration |
| Backpressure | Application-level model | Application and HTTP/2 flow control |
| Service discovery | Registry model | Deployment and discovery infrastructure |

The custom Protocol Buffer encoders are limited to the demonstrated field types and wire representations. They do not implement all protobuf features, including groups, maps, packed repeated fields, unknown-field preservation, extensions and the complete generated-message API.

The in-memory programs do not establish real network connections and should not be presented as production gRPC servers.

A production implementation requires the official gRPC runtime, Protocol Buffer compiler, generated message classes and service bindings for the selected programming language.

## 23. Core Architectural Distinctions

The following concepts serve different purposes:

| Component | Primary responsibility |
|---|---|
| RPC model | Defines remote method invocation |
| Protocol Buffers | Defines and serializes structured messages |
| Service contract | Defines available remote operations |
| Service implementation | Executes application logic |
| Client stub | Provides the client invocation interface |
| Server runtime | Dispatches incoming RPC requests |
| Streaming | Defines multi-message communication |
| Metadata | Carries call-level information |
| Deadline | Limits RPC execution time |
| Status code | Represents the RPC outcome |
| HTTP/2 | Provides the transport used by standard gRPC |

These components operate together, but they are not interchangeable.

The distinction is important when designing distributed applications, diagnosing communication failures and evolving service contracts.
