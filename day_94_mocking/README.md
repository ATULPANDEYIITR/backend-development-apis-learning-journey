# Mocking, Stubs, Patches, and External API Simulation

## 1. Introduction

Mocking is a software testing technique that replaces a real dependency with a controlled test implementation. It allows an application to be evaluated without requiring actual external services, network connections, production databases, payment providers, or other independently managed systems.

A payment application provides the running example across the five implementations. The application communicates with an external payment provider through a gateway interface. Different testing techniques replace or control this gateway to produce predictable outcomes.

The four principal concepts are related but technically distinct:

| Concept | Main purpose | Typical behavior |
|---|---|---|
| Stub | Supply predetermined responses | Returns configured data |
| Mock | Simulate a dependency and verify interactions | Records calls and checks expectations |
| Patch | Temporarily replace an existing dependency or behavior | Substitutes an implementation within a controlled scope |
| External API simulation | Reproduce remote service behavior | Models success, failure, latency, timeouts, and rate limits |

These techniques support unit testing, integration testing, regression testing, failure analysis, and service reliability evaluation.

## 2. Dependency isolation

A dependency is an external component required by an application to perform an operation.

Examples include:

- Payment gateways
- Authentication providers
- Email delivery services
- Cloud storage services
- Database repositories
- Third-party REST APIs
- Message queues

Directly embedding network requests inside business logic makes testing difficult. A test may depend on network availability, provider credentials, remote service state, and external response timing.

Dependency injection separates business behavior from infrastructure.

The payment application uses the following relationship:

    PaymentService
          |
          v
    PaymentGateway Interface
          |
          +---- ProductionGateway
          |
          +---- PaymentStub
          |
          +---- PaymentMock
          |
          +---- ApiSimulator

The business service depends on the interface rather than a particular implementation.

This design permits different implementations to be supplied without modifying the payment-processing rules.

### 2.1 Production dependency

The production gateway represents the actual external service boundary.

Its responsibilities include:

- Establishing secure connections.
- Authenticating requests.
- Serializing request data.
- Handling HTTP responses.
- Applying connection timeouts.
- Processing provider errors.
- Validating response structures.

The supplied implementations deliberately isolate the production transport rather than making real payment requests. This prevents accidental external transactions during testing.

## 3. Stubs

A stub provides predefined responses to application requests.

It is useful when the test needs a predictable dependency result but does not need to verify the complete interaction history.

Example scenario:

A payment service submits a payment request. The stub returns a successful response containing transaction identifier `STUB-001`.

The application can then verify whether its business logic correctly handles the successful response.

### 3.1 Stub characteristics

- Deterministic responses.
- Minimal internal state.
- No requirement to contact an external service.
- Suitable for testing individual business operations.
- Useful for representing unavailable or successful dependencies.

A stub can simulate:

| Scenario | HTTP status | Application behavior |
|---|---:|---|
| Successful payment | 200 | Complete payment |
| Invalid request | 400 | Reject request |
| Unauthorized request | 401 | Handle authentication failure |
| Provider unavailable | 503 | Handle service failure |
| Gateway timeout | 504 | Handle timeout |
| Rate limited | 429 | Apply rate-limit handling |

A stub does not automatically establish whether the application called the dependency the correct number of times.

That distinction motivates mocks.

## 4. Mocks

A mock is a controlled dependency that records interactions and allows expectations to be verified.

Unlike a simple stub, a mock can answer questions about how the application used its dependency.

For example:

- Was the payment gateway called?
- Was it called exactly once?
- Was the correct customer identifier supplied?
- Was the correct payment amount supplied?
- Was the correct API endpoint selected?
- Did the application unexpectedly invoke the dependency more than once?

### 4.1 Interaction verification

A mock can record:

    Operation: charge
    Customer: C102
    Amount: 750
    Sequence: 1

The test can then verify the recorded arguments.

An interaction assertion checks behavior between components rather than merely checking the final returned value.

### 4.2 Expected call counts

Common interaction expectations include:

| Expectation | Meaning |
|---|---|
| Exactly once | One invocation is required |
| At least once | One or more invocations are permitted |
| Never | No invocation is permitted |
| Exactly N times | The dependency must receive N calls |
| Ordered calls | Invocations must follow a specified sequence |

Mocks are especially useful when correct application behavior depends on interaction order or frequency.

### 4.3 State verification and interaction verification

State verification examines the result produced by an operation.

Interaction verification examines the communication between the application and its dependency.

For example, a successful payment transaction identifier represents state verification. Checking that the gateway received exactly one correctly constructed request represents interaction verification.

Both techniques are useful, but excessive interaction assertions can make tests unnecessarily dependent on implementation details.

## 5. Patching

Patching temporarily replaces an existing function, method, object, or dependency with another implementation.

It is particularly useful when an existing component cannot easily be replaced through constructor-based dependency injection.

Consider a payment client whose method normally contacts an external provider.

During a test, the method can be replaced with one that returns a predetermined response.

### 5.1 Temporary replacement

The typical patching lifecycle is:

    Original implementation
             |
             v
       Apply patch
             |
             v
    Execute test operation
             |
             v
       Restore original
             |
             v
    Original implementation

Restoration is essential.

A patch that remains active after its test finishes can contaminate subsequent tests and cause misleading results.

### 5.2 Python patching

The Python implementation uses `unittest.mock.patch.object`.

The patch is restricted to a context manager. Exiting the context restores the original method, including when an assertion fails.

### 5.3 JavaScript patching

The JavaScript implementation temporarily assigns a replacement method.

A `try...finally` block restores the original implementation.

This also handles asynchronous operations because the method restoration occurs after the awaited operation finishes.

### 5.4 C++ patching

C++ does not provide a universal runtime method-patching facility comparable to Python's patching utilities.

The implementation uses `std::function` and a scoped RAII object.

The RAII object stores the original callable and restores it when the scope ends.

### 5.5 Java patching

Java's ordinary object-oriented design favors dependency replacement through interfaces.

The Java implementation demonstrates scoped gateway replacement using a resource-management object implementing `AutoCloseable`.

This is a controlled replacement mechanism rather than unrestricted runtime modification of class methods.

## 6. External API simulation

External API simulation reproduces the behavior of a remote service without requiring actual communication with that service.

It provides greater control over response conditions than a basic fixed-response stub.

A useful simulator models:

- Successful responses
- Authentication failures
- Validation failures
- Provider outages
- Request timeouts
- Rate limiting
- Simulated response latency
- Repeated requests
- Different response sequences

### 6.1 Request and response lifecycle

    Application
         |
         v
    Construct request
         |
         v
    API simulator
         |
         v
    Select scenario
         |
         +---- Success
         |
         +---- Failure
         |
         +---- Timeout
         |
         +---- Rate limited
         |
         v
    Return simulated response
         |
         v
    Application handles outcome

The simulator provides a repeatable environment for evaluating application behavior under different remote-service conditions.

### 6.2 Response classification

The implementations use four response outcomes.

| Outcome | Description | Expected handling |
|---|---|---|
| SUCCESS | Provider accepts the request | Continue business processing |
| FAILURE | Provider rejects or cannot process the request | Handle application error |
| TIMEOUT | Provider does not respond within the permitted time | Apply timeout policy |
| RATE_LIMITED | Provider restricts request frequency | Apply rate-limit policy |

HTTP status codes provide additional information, but an HTTP response code and an application-level outcome should not be treated as identical concepts.

For example, a rate-limited request commonly produces HTTP 429. A timeout may instead occur without the application receiving an HTTP response at all. The examples use HTTP 504 to represent a simulated gateway timeout.

### 6.3 Simulated latency

A simulator can associate a latency value with each scenario.

This makes it possible to evaluate timing-sensitive application behavior and measure the effect of slow dependencies.

A production-grade simulator should distinguish simulated response latency from the actual elapsed time of the test operation.

## 7. Retry behavior and failure injection

Retry logic is used when a dependency failure may be temporary.

The Python, JavaScript, C++, and Java implementations demonstrate retry behavior using controlled timeout responses.

An example sequence is:

| Attempt | Response | Action |
|---|---|---|
| 1 | Timeout | Retry |
| 2 | Success | Complete operation |

### 7.1 Retry limitations

Not every failure should be retried.

Typical distinctions include:

- Timeouts may justify a retry.
- Temporary provider outages may justify a retry.
- Invalid requests generally should not be retried.
- Authentication failures require credential or authorization correction.
- Rate limiting should respect the provider's retry instructions.

Payment operations require additional care.

A timeout does not prove that the provider failed to process a payment. The provider may have completed the transaction while the response was lost.

Blindly retrying a payment can produce duplicate charges.

Production payment integrations should use provider-supported idempotency keys, transaction reconciliation, and appropriate retry policies.

The demonstration programs focus on retry mechanics rather than implementing a complete financial transaction protocol.

## 8. Python implementation

The Python script models the payment workflow using protocols, classes, dataclasses, enums, exceptions, and dependency injection.

### 8.1 Important components

| Component | Responsibility |
|---|---|
| `PaymentGateway` | Defines the dependency contract |
| `PaymentApiClient` | Represents the production API boundary |
| `PaymentStub` | Supplies a predetermined response |
| `MockPaymentGateway` | Records calls and returns configured responses |
| `PaymentService` | Implements payment validation and processing |
| `execute_with_retry` | Repeats operations after timeouts |
| `MockingTests` | Tests the different simulation techniques |

### 8.2 Python-specific mechanisms

`Protocol` provides structural typing for the payment gateway.

`dataclass` provides structured records for API responses and recorded interactions.

`Enum` defines a finite set of response outcomes.

`unittest.TestCase` provides automated assertions and exception testing.

`unittest.mock.Mock` verifies method invocations and arguments.

`patch.object` temporarily replaces an existing method.

The implementation uses standard-library functionality and does not require third-party packages.

Run the program with:

`python mocking.py`

## 9. JavaScript implementation

The JavaScript implementation emphasizes asynchronous operations, event-driven behavior, and request recording.

### 9.1 Important components

| Component | Responsibility |
|---|---|
| `ApiSimulator` | Simulates external API requests |
| `ApiStub` | Returns a predetermined response |
| `ApiMock` | Records and verifies interactions |
| `PaymentService` | Processes payment requests |
| `withRetry` | Applies timeout retry behavior |
| `withPatch` | Temporarily replaces a method |
| `runTests` | Executes automated assertions |

### 9.2 Event-driven behavior

The simulator extends Node.js `EventEmitter`.

It emits events for:

- Request submission
- Successful responses
- Provider failures
- Timeouts

This separates request execution from monitoring and logging.

A monitoring component can subscribe to these events without changing the payment service.

### 9.3 Asynchronous execution

The API simulator uses `async` functions and promises.

This models the asynchronous behavior of network-dependent applications.

`structuredClone` creates independent copies of recorded request payloads, preventing subsequent mutations from changing the interaction history.

The implementation requires Node.js 18 or later and uses built-in modules only.

Run it with:

`node mocking.js`

## 10. C++17 implementation

The C++ program uses interface-based design, polymorphism, smart pointers, STL containers, and RAII.

### 10.1 Important components

| Component | Responsibility |
|---|---|
| `IPaymentGateway` | Abstract gateway interface |
| `ProductionGateway` | Production dependency boundary |
| `PaymentStub` | Deterministic response implementation |
| `PaymentMock` | Interaction-recording implementation |
| `PaymentService` | Business logic and validation |
| `ScopedPatch` | Temporary callable replacement |

### 10.2 Polymorphism

The payment service receives a `shared_ptr<IPaymentGateway>`.

It can therefore use different implementations through the same interface.

This avoids coupling business logic to a specific gateway implementation.

### 10.3 RAII and scoped restoration

Resource Acquisition Is Initialization is a C++ design principle in which resource lifetime is associated with object lifetime.

The patching example applies this principle to temporary behavior replacement.

The destructor restores the original callable when the patch object leaves scope.

Copy operations are disabled to avoid multiple objects independently restoring the same patched function.

### 10.4 Complexity considerations

| Operation | Expected complexity |
|---|---|
| Append recorded call | Amortized O(1) |
| Read call count | O(1) |
| Verify recorded arguments | O(n) |
| Select configured response | O(1) |
| Execute one test | Depends on tested operation |

Compile with:

`g++ -std=c++17 -Wall -Wextra -pedantic mocking.cpp -o mocking`

Run with:

`./mocking`

## 11. Java 17 implementation

The Java implementation emphasizes enterprise domain modeling, immutable data, explicit state transitions, and auditability.

### 11.1 Important components

| Component | Responsibility |
|---|---|
| `PaymentGateway` | Gateway interface |
| `ProductionGateway` | Production integration boundary |
| `PaymentStub` | Fixed-response implementation |
| `PaymentMock` | Interaction verification |
| `PaymentPolicy` | Payment limits and retry configuration |
| `PaymentService` | Payment workflow and state management |
| `AuditEvent` | Records business events |
| `GatewayPatch` | Scoped dependency replacement |

### 11.2 Records and immutability

Java records represent API responses, payment requests, and audit events.

Their compact constructors enforce validation when instances are created.

Immutable response objects reduce the possibility of accidental changes during testing.

`List.copyOf` returns unmodifiable snapshots of interaction and audit records.

### 11.3 State transitions

The payment service uses explicit states:

    CREATED
       |
       v
    PROCESSING
       |
       +---- COMPLETED
       |
       +---- FAILED

The service rejects additional processing while a request is already processing or after successful completion.

This illustrates basic lifecycle management, although a production payment service would normally manage independent transaction identifiers and concurrent requests rather than keeping one global payment state.

### 11.4 Auditability

The service records submission, completion, and failure events.

These records help identify the path followed by an operation.

Audit records should be protected against unauthorized modification and should avoid storing authentication secrets or unnecessary sensitive payment information.

Compile with:

`javac --release 17 MockingEnterprise.java`

Run with:

`java MockingEnterprise`

## 12. PostgreSQL implementation

The database implementation models a persistent testing and API simulation environment.

It stores provider information, endpoint definitions, scenarios, expected interactions, patch sessions, API execution history, and verification results.

### 12.1 Relational model

    API_PROVIDERS
          |
          v
    API_ENDPOINTS
          |
          +---- MOCK_SCENARIOS
          |          |
          |          +---- API_STUBS
          |          |
          |          +---- MOCK_EXPECTATIONS
          |
          +---- PATCH_SESSIONS
          |
          v
    API_INTERACTIONS
          |
          +---- TEST_EXECUTIONS
          |
          +---- VERIFICATION_RESULTS
          |
          +---- SIMULATION_AUDIT

### 12.2 Main tables

| Table | Purpose |
|---|---|
| `api_providers` | Stores external provider information |
| `api_endpoints` | Defines provider endpoints |
| `mock_scenarios` | Stores simulated response scenarios |
| `api_stubs` | Stores fixed responses |
| `mock_expectations` | Defines interaction requirements |
| `patch_sessions` | Tracks temporary replacements |
| `test_executions` | Tracks test suite executions |
| `api_interactions` | Records simulated requests and responses |
| `verification_results` | Stores assertion outcomes |
| `simulation_audit` | Maintains execution event history |

### 12.3 Integrity constraints

Primary keys identify individual records.

Foreign keys maintain relationships between providers, endpoints, scenarios, and executions.

Check constraints enforce valid response codes, HTTP methods, timeouts, and retry attempt numbers.

Unique constraints prevent duplicate provider endpoint definitions.

A partial unique index permits only one active patch per endpoint.

GIN indexing supports containment queries against JSONB request payloads.

### 12.4 Scenario resolution

The `resolve_scenario` function selects the effective scenario.

Its precedence rule is:

1. An active patch takes precedence.
2. Otherwise, the configured enabled scenario is used.
3. Missing or invalid scenarios produce an exception.

This provides deterministic behavior when a test temporarily overrides an API response.

### 12.5 Interaction verification

The `verify_mock_expectation` function compares the expected interaction count with the actual recorded interactions.

The result is persisted in `verification_results`.

This separates interaction execution from the evaluation of test expectations.

### 12.6 Transaction management

The demonstration uses transactions when starting and finishing test executions.

This prevents a partially completed database workflow from being committed when an SQL operation fails.

PostgreSQL functions and procedures perform workflow operations within the database.

The execution-protection trigger prevents additional interactions from being inserted after an execution has finished.

### 12.7 Reporting

The reporting view aggregates:

- Total simulated requests
- Successful calls
- Failed calls
- Timed-out calls
- Rate-limited calls
- Passed assertions
- Failed assertions

A separate CTE groups repeated requests to support retry analysis.

Run the SQL file using a PostgreSQL client connected to a database in which the executing role has schema and table creation permissions.

The script uses `gen_random_uuid()` for interaction identifiers, available in supported modern PostgreSQL installations.

## 13. Testing strategy

Mocking techniques are most effective when selected according to the behavior being tested.

| Testing objective | Suitable technique |
|---|---|
| Verify business logic against fixed data | Stub |
| Verify dependency invocation | Mock |
| Replace an existing function temporarily | Patch |
| Simulate multiple remote-service outcomes | API simulator |
| Evaluate persistent interaction history | Database-backed simulation |
| Test temporary failures | Failure injection |
| Verify retry behavior | Sequential response simulation |
| Test recovery from remote outages | Timeout and failure scenarios |

A useful test suite separates business logic tests from infrastructure integration tests.

### 13.1 Unit testing

Unit tests focus on one component.

External dependencies are replaced with stubs or mocks so the test remains deterministic.

### 13.2 Integration testing

Integration tests verify communication between multiple components.

A simulated API can provide predictable external behavior while the application's request construction, response parsing, and error handling are evaluated.

### 13.3 Contract testing

Contract testing checks whether the application and its dependency agree on request and response structures.

For example, a payment client may expect:

| Field | Type | Purpose |
|---|---|---|
| `customer_id` | String | Identifies the customer |
| `amount` | Number | Payment amount |
| `transaction_id` | String | Provider transaction reference |
| `status` | String | Transaction outcome |

A simulator should reproduce the provider's documented contract, including required fields and failure responses.

A successful mock test does not establish that the actual provider implements the same contract. Contract validation against the real service or an authoritative provider specification remains necessary.

## 14. Security and production considerations

Test infrastructure can introduce security risks if it is connected to production systems without suitable controls.

Important considerations include:

- Never store production API credentials in test source files.
- Keep test and production environments separate.
- Use synthetic customer identifiers and payment data.
- Prevent mock configurations from being activated accidentally in production.
- Restrict access to simulation administration.
- Protect recorded requests and responses.
- Avoid logging access tokens, passwords, and payment credentials.
- Validate JSON request structures.
- Apply timeouts to real network operations.
- Restore patched dependencies after testing.
- Prevent concurrent tests from modifying shared patch state.
- Use idempotency controls for payment retries.
- Ensure test results are traceable to execution identifiers.

Mocks and simulators are not substitutes for production security testing.

They provide controlled environments for testing application behavior, not proof that an external provider is secure, available, or operationally correct.

## 15. Limitations and engineering trade-offs

| Technique | Main limitation |
|---|---|
| Stub | Does not inherently verify interactions |
| Mock | Can over-specify implementation details |
| Patch | Can introduce shared-state and restoration problems |
| API simulation | May differ from real provider behavior |
| Database simulation | Does not automatically validate real network protocols |
| Retry simulation | Does not prove that repeated real transactions are safe |

A mock can produce a successful response even when the actual provider would reject the request.

A patch can conceal an existing integration defect.

A simulator can reproduce configured latency and failures but cannot independently establish the availability characteristics of the real external service.

The strongest testing approach combines deterministic unit tests, interaction verification, contract testing, integration testing, and controlled failure simulation.

## 16. Implementation comparison

| Language | Main engineering perspective | Distinct mechanisms |
|---|---|---|
| Python | Test automation | Protocols, dataclasses, `unittest.mock`, context-managed patching |
| JavaScript | Asynchronous simulation | Promises, EventEmitter, request recording, `try...finally` |
| C++17 | Resource and interface management | Polymorphism, smart pointers, STL, RAII |
| Java 17 | Enterprise domain modeling | Records, interfaces, immutable collections, state management |
| PostgreSQL | Persistent simulation infrastructure | Relational constraints, JSONB, functions, procedures, triggers, transactions |

The implementations share the same payment-provider domain while using different language capabilities and engineering approaches.

The central distinction remains consistent: a stub supplies responses, a mock verifies interactions, a patch temporarily replaces behavior, and an external API simulator models the behavior of a remote service.
