# Contract Testing: API Contracts, Consumer-Driven Contracts, and Compatibility Testing

## 1. Technical Scope

Contract testing verifies whether two software components communicate according to an explicitly defined agreement.

An API consumer depends on specific request and response behavior from an API provider. The contract describes this dependency independently of the internal implementation of either component.

For example, an order-processing service may depend on a user service to retrieve:

- A numeric user identifier.
- A user's name.
- A valid email address.
- An account status restricted to defined values.

If the provider changes the identifier from an integer to a string, the API may remain operational while the consumer application fails. Contract testing identifies this incompatibility before deployment.

The implementations cover three related but distinct activities:

| Activity | Primary objective |
|---|---|
| API contract testing | Verify request and response behavior against an agreement |
| Consumer-driven contract testing | Verify provider behavior against actual consumer expectations |
| Compatibility testing | Determine whether a new API version preserves existing consumer expectations |

Repository governance is included to demonstrate how contract verification becomes an automated deployment and merge requirement.

## 2. API Contracts

An API contract is a machine-readable description of the behavior expected at an interface.

It generally specifies:

- Endpoint and HTTP method.
- Request structure.
- Required and optional fields.
- Field data types.
- Nullability.
- Enumerated values.
- Expected response structure.
- HTTP status codes.
- API version.

A contract is different from an implementation.

The contract specifies what a consumer may rely upon. The provider implementation determines how the requested operation is performed.

### Contract structure

The five implementations use a common conceptual structure.

| Attribute | Example |
|---|---|
| Contract identifier | USER-001 |
| Consumer | OrderService |
| Provider | UserService |
| Endpoint | `/users/101` |
| Method | GET |
| Version | 1.0.0 |
| Expected status | 200 |
| Response identifier | Integer |
| Response name | String |
| Response email | String |
| Response status | active or inactive |

### Required and optional fields

A required field must be present in the payload.

An optional field may be absent without violating the contract.

Nullability is a separate property. An optional field is not automatically nullable.

Consider the following cases:

| Field condition | Interpretation |
|---|---|
| Required and non-nullable | Must exist and contain a value |
| Required and nullable | Must exist but may contain null |
| Optional and non-nullable | May be absent but cannot be null when supplied |
| Optional and nullable | May be absent or null |

This distinction is important when evaluating compatibility between API versions.

### Data type validation

The implementations support:

- String
- Integer
- Number
- Boolean
- Object
- Array

The Python implementation explicitly prevents Boolean values from passing integer validation because Python treats Boolean as a subclass of integer.

The C++ implementation uses typed payload values, while Java uses explicit domain types and runtime type validation.

The JavaScript implementation uses JavaScript's native type system and separately checks integer and finite-number constraints.

## 3. Consumer-Driven Contract Testing

Consumer-driven contract testing begins with the requirements of the application consuming an API.

The consumer defines the interactions it actually depends upon. These interactions are published as contracts that the provider must satisfy.

The provider verifies its implementation against the published expectations.

### Workflow

The typical workflow is:

1. A consumer identifies an API dependency.
2. The consumer defines expected requests and responses.
3. The contract is registered and published.
4. The provider retrieves the published contracts.
5. The provider executes the corresponding interactions.
6. Actual responses are compared with expected behavior.
7. Verification results are recorded.
8. Deployment or merge policies evaluate the verification outcome.

A simplified interaction is:

    OrderService
         |
         | Defines expected user response
         v
    Consumer Contract
         |
         | Publication
         v
    Contract Registry
         |
         | Provider verification
         v
    UserService
         |
         | Actual response
         v
    Contract Verifier
         |
         v
    Pass / Failure

### Why consumer-driven testing matters

Traditional provider-oriented testing often focuses on whether the provider implements its own API specification.

That does not establish whether all consumers can use the API successfully.

A provider may introduce a change that passes its internal tests but breaks an existing consumer.

Consumer-driven contracts make consumer expectations explicit and independently verifiable.

### Contract publication

A contract should not be treated as an authoritative provider requirement while it is still being developed.

The implementations distinguish draft and published states.

The lifecycle is:

    DRAFT
      |
      v
    PUBLISHED
      |
      +------> VERIFIED
      |
      +------> FAILED
      |
      v
    DEPRECATED

Publication identifies an agreed contract version that is ready for provider verification.

The Python registry, JavaScript event-driven registry, Java registry, and PostgreSQL contract-state model implement this separation.

## 4. Provider Verification

Provider verification determines whether the actual provider behavior satisfies published consumer expectations.

The verifier executes defined interactions and checks:

- HTTP status.
- Required response fields.
- Field data types.
- Nullability.
- Enumerated values.
- Missing fields.
- Unexpected response behavior.

The example provider exposes two operations.

| Operation | Method | Endpoint | Expected status |
|---|---|---|---|
| Retrieve user | GET | `/users/101` | 200 |
| Register user | POST | `/users` | 201 |

The retrieval interaction validates the returned user structure.

The registration interaction validates both the incoming request and the resulting response.

### Positive and negative verification

A positive test verifies that a valid provider response satisfies the consumer contract.

A negative test deliberately introduces an incompatible response.

For example, the expected identifier is:

    id: integer

The provider instead returns:

    id: string

The provider may still return HTTP 200, but the contract verification must fail.

This demonstrates why HTTP status validation alone is insufficient.

### Verification results

A verification result should record:

- Contract identifier.
- Provider version.
- Execution timestamp.
- Verification state.
- Number of interactions.
- Successful interactions.
- Failed interactions.
- Failure details.
- Execution duration where available.

The PostgreSQL implementation separates verification runs from individual interaction results.

This allows one verification run to contain multiple independently evaluated interactions.

## 5. Compatibility Testing

Compatibility testing evaluates whether changes to an API preserve the expectations of existing consumers.

The comparison must consider both request and response behavior.

### Backward compatibility

A provider is backward-compatible when an existing consumer can continue using the updated provider without requiring an incompatible change to its integration.

For example, adding an optional response field is generally backward-compatible.

Removing an existing response field is generally breaking.

### Change classification

| API change | Typical compatibility effect |
|---|---|
| Add optional response field | Compatible |
| Remove response field | Breaking |
| Change response field type | Breaking |
| Add required response field | Breaking for strict existing consumers |
| Make a non-nullable response field nullable | Potentially breaking |
| Remove an allowed enum value | Breaking |
| Add an allowed enum value | Usually compatible for tolerant consumers |
| Add a required request field | Breaking |
| Change endpoint path | Breaking |
| Change HTTP method | Breaking |
| Change expected status behavior | Potentially breaking |

Compatibility depends on the actual consumer's interpretation of the contract.

For example, adding an enum value is not necessarily safe for a consumer that rejects unknown values.

The implementations therefore treat compatibility analysis as a practical structural assessment rather than a universal guarantee.

### Semantic versioning

The examples use MAJOR.MINOR.PATCH version notation.

| Version component | Typical use |
|---|---|
| MAJOR | Incompatible changes |
| MINOR | Backward-compatible functionality |
| PATCH | Backward-compatible corrections |

A version number alone does not establish compatibility. The actual contract must be compared and verified.

### Compatibility limitations

Structural comparisons cannot identify every semantic incompatibility.

For example:

- A numeric value may change its measurement unit.
- A timestamp may change timezone interpretation.
- A field may retain its type but acquire a different meaning.
- An API may retain its schema but change authorization behavior.
- A response may become significantly slower.
- A provider may change ordering or pagination semantics.

These cases require semantic assertions, behavioral testing, security testing, or performance testing.

## 6. Python Implementation

The Python program models a repository-independent contract testing workflow and connects the results to a simulated Pull Request merge policy.

### Main components

| Component | Responsibility |
|---|---|
| `FieldSpec` | Defines individual schema fields |
| `APIContract` | Represents a consumer-provider agreement |
| `ContractRegistry` | Stores and publishes contracts |
| `UserAPI` | Implements provider behavior |
| `ContractVerifier` | Executes and validates interactions |
| `VerificationResult` | Records verification outcomes |
| `classify_compatibility` | Compares contract versions |
| `PullRequest` | Applies merge eligibility conditions |

### Important design decisions

Dataclasses provide structured domain objects.

Frozen contract and field definitions prevent accidental modification after registration.

Dictionaries provide efficient access to contracts and provider resources.

Sets provide distinct reviewer counting.

Exceptions distinguish invalid contracts from compatibility and validation failures.

The `unittest` module exercises important positive and negative cases without external dependencies.

### Performance characteristics

- Contract registry lookup: average O(1).
- Field lookup in provider dictionaries: average O(1).
- Schema validation: O(F), where F is the number of defined fields.
- Compatibility comparison: O(F + G), where F and G are the old and new schema sizes.
- Pull Request approval counting: O(R), where R is the number of reviews.

The implementation is an in-memory simulator. A production system should persist contracts, version history, verification results, and audit events.

## 7. JavaScript Implementation

The JavaScript implementation emphasizes asynchronous verification, event-driven workflows, and policy evaluation.

### Main components

| Component | Responsibility |
|---|---|
| `APIContract` | Immutable contract representation |
| `ContractRegistry` | Event-driven contract lifecycle |
| `UserProvider` | Asynchronous provider service |
| `ContractVerifier` | Asynchronous verification |
| `Compatibility` analysis | Structural comparison |
| `Review` | Immutable review decision |
| `RepositoryPolicy` | Merge eligibility evaluation |

### Event-driven behavior

The registry extends Node.js `EventEmitter`.

It emits events when contracts are registered, published, and updated.

The verifier emits separate events for successful and failed verification.

This separation allows other services to respond to contract lifecycle changes without tightly coupling themselves to the registry.

### Asynchronous execution

Provider verification uses asynchronous functions and Promises.

The `verifyMany` method uses `Promise.allSettled`.

This is useful because multiple consumers may depend on the same provider.

One failed verification should not prevent the remaining contract results from being collected.

### Policy evaluation

The repository policy evaluates:

- Draft state.
- Distinct eligible approvals.
- Changes-requested reviews.
- Required status checks.
- Unresolved review conversations.

A failed contract test blocks merge eligibility.

The JavaScript implementation is a local simulation. A distributed implementation would require durable event delivery, authentication, authorization, retry policies, and idempotent verification execution.

## 8. C++17 Implementation

The C++ program emphasizes explicit domain modeling, typed data, and deterministic merge eligibility.

### Main components

| Component | Responsibility |
|---|---|
| `Contract` | API agreement |
| `Field` | Schema definition |
| `ContractRegistry` | Contract storage |
| `UserProvider` | Provider behavior |
| `ContractVerifier` | Request and response validation |
| `CompatibilityResult` | Version comparison |
| `BranchProtection` | Repository governance rules |
| `GovernanceEngine` | Merge eligibility |

### Typed payload representation

The C++ implementation uses a `Value` structure containing a type and its corresponding textual value.

This avoids introducing an external JSON library.

It also makes the supported schema types explicit.

The representation is intentionally limited. A production JSON integration would need recursive objects, arrays, numeric precision handling, JSON parsing, and serialization.

### Governance engine

The engine evaluates repository-level conditions independently of contract verification.

The contract test is represented as a required status check.

The engine additionally verifies approval counts, active changes-requested reviews, draft status, conversation resolution, branch relationships, and linear-history requirements.

Dismissed approvals are excluded.

The implementation uses STL containers to make the policy evaluation deterministic and understandable.

### Complexity

Let:

- C represent the number of registered contracts.
- F represent the number of fields.
- R represent the number of reviews.
- S represent the number of required checks.

Expected registry lookup is O(1) using `unordered_map`.

Contract field validation is O(F) with ordered payload lookup.

Merge eligibility is approximately O(R + S) for the supplied data structures.

## 9. Java 17 Implementation

The Java implementation models enterprise contract verification and repository governance through immutable records, interfaces, and service classes.

### Domain architecture

The implementation separates:

- API contract definitions.
- Provider execution.
- Verification services.
- Compatibility analysis.
- Review decisions.
- Branch protection policies.
- Merge eligibility.

This separation makes the components independently testable.

### Java records

Records represent immutable domain data.

Examples include:

- `FieldDefinition`
- `APIContract`
- `APIResponse`
- `VerificationResult`
- `CompatibilityReport`
- `BranchProtectionPolicy`
- `PullRequest`
- `EligibilityResult`

Defensive copying with `List.copyOf`, `Set.copyOf`, and `Map.copyOf` prevents external modification of stored collection structures.

### Interface-based provider design

The `APIProvider` interface separates provider execution from verification.

Different API providers can implement the same interface without changing the contract verifier.

This is useful when an enterprise platform integrates multiple services.

### Service responsibilities

`ContractRegistry` manages registration and publication.

`ContractVerifier` checks actual provider behavior.

`CompatibilityAnalyzer` compares contract versions.

`DefaultEligibilityService` evaluates repository policies.

The design keeps contract verification separate from merge enforcement.

## 10. PostgreSQL Data Architecture

The SQL implementation provides a relational model for storing contracts, interactions, verification history, compatibility findings, and repository governance.

### Main relationship structure

    Organization
        |
        +---- Platform Users
        |
        +---- API Providers
        |
        +---- API Consumers
        |
        +---- Repositories
                    |
                    +---- Branches
                    |
                    +---- Commits
                    |
                    +---- Pull Requests
                                |
                                +---- Reviews
                                |       |
                                |       +---- Review Comments
                                |
                                +---- Status Checks
                                |
                                +---- Merge Eligibility

    API Provider
        |
        +---- API Contracts
                    |
                    +---- Contract Fields
                    |
                    +---- Contract Interactions
                    |
                    +---- Verification Runs
                    |           |
                    |           +---- Verification Results
                    |
                    +---- Compatibility Reports

### Core tables

| Table | Purpose |
|---|---|
| `api_providers` | API provider registration |
| `api_consumers` | Consumer registration |
| `api_contracts` | Versioned consumer-provider agreements |
| `contract_fields` | Request and response schemas |
| `contract_interactions` | Expected API interactions |
| `verification_runs` | Provider verification executions |
| `verification_results` | Individual interaction outcomes |
| `compatibility_reports` | Contract version comparisons |
| `repositories` | Source repositories |
| `branches` | Repository branches |
| `commits` | Commit history |
| `pull_requests` | Proposed repository changes |
| `reviews` | Reviewer decisions |
| `review_comments` | Inline review discussions |
| `status_checks` | Automated workflow results |
| `branch_protection_policies` | Repository merge restrictions |

### Referential integrity

Primary keys identify individual records.

Foreign keys maintain relationships between providers, consumers, contracts, and verification executions.

Unique constraints prevent duplicate contract versions and repeated interaction names within a contract.

Check constraints restrict invalid HTTP methods, version formats, statuses, field directions, and verification counts.

### Database triggers

The verification trigger prevents successful runs from containing failed interactions.

The reviewer-integrity trigger prevents a Pull Request author from approving their own changes.

These controls provide database-level enforcement rather than relying exclusively on application validation.

### Functions and procedures

The SQL implementation includes:

- `get_approval_count`
- `get_unresolved_conversation_count`
- `evaluate_merge_eligibility`
- `record_verification`

The merge eligibility function checks the Pull Request state, draft status, branch synchronization, approvals, requested changes, conversations, and required automated checks.

The verification procedure records a provider verification execution and updates the contract state within a transaction.

### Reporting views

`contract_verification_summary` provides contract-level verification statistics.

`pull_request_governance_summary` provides review and automated-check information.

These views separate reporting queries from the underlying transactional tables.

## 11. Pull Requests and Contract Testing Integration

A Pull Request provides the workflow for proposing source-code changes.

It does not itself prove that an API remains compatible with its consumers.

The source branch contains proposed changes. The target branch represents the branch into which those changes may be merged.

The proposed changes are a comparison between branch states, not a separate permanent copy of the target branch.

Contract verification becomes part of the development workflow when automated checks run against the proposed provider implementation.

A typical workflow is:

    Feature Branch
          |
          v
    Pull Request
          |
          v
    Build and Unit Tests
          |
          v
    Consumer Contract Tests
          |
          v
    Provider Verification
          |
          v
    Compatibility Analysis
          |
          v
    Code Review
          |
          v
    Approval Decisions
          |
          v
    Branch Protection
          |
          v
    Merge Eligibility
          |
          v
    Merge

A Pull Request can be reopened when further work is required. Closing a Pull Request does not merge its changes.

A draft Pull Request communicates that the proposal is not ready for final integration.

Changes to the target branch may require synchronizing the source branch and rerunning affected tests.

Merge conflicts require source-code reconciliation. They are distinct from API contract incompatibilities.

## 12. Code Review

Code Review evaluates the quality and correctness of proposed implementation changes.

It is a human evaluation activity rather than an API verification mechanism.

Reviewers examine:

- Correctness of implementation.
- Error handling.
- Security controls.
- Data validation.
- API behavior.
- Test coverage.
- Maintainability.
- Performance implications.
- Compliance with technical standards.

Inline comments identify specific code locations.

Review discussions allow authors and reviewers to clarify decisions.

A requested change indicates that the reviewer expects modifications before approving the implementation.

Resolving a discussion records that the conversation has been addressed. It does not automatically establish that the implementation is correct.

A reviewer should examine the relevant changes and updated test evidence before approving a revised implementation.

## 13. Approvals

An approval is an explicit review decision.

It indicates that an eligible reviewer accepts the reviewed changes under the applicable review process.

An approval is not equivalent to successful contract verification.

The two mechanisms provide different evidence:

| Evidence | Meaning |
|---|---|
| Contract verification passed | Provider behavior satisfied the tested consumer expectations |
| Code review approved | A reviewer accepted the evaluated code changes |
| Required approvals satisfied | The configured number of eligible review decisions exists |
| Required checks passed | Automated repository conditions were satisfied |

An approval can become stale when the source branch changes, depending on repository policy.

Dismissed approvals must not count toward merge eligibility.

Self-approval restrictions and reviewer eligibility should be enforced by the repository governance layer.

## 14. Branch Protection

Branch Protection establishes repository-level restrictions on changes to important branches.

It is not a code review mechanism and does not independently assess API compatibility.

A protected branch can require:

- Minimum approval count.
- Successful contract verification.
- Successful security checks.
- Resolved review conversations.
- Linear commit history.
- Restricted direct pushes.
- Restricted force pushes.
- Restricted branch deletion.

The policy determines which conditions must be satisfied before merging.

Administrator bypass and exceptional merge permissions require explicit governance decisions and appropriate audit records.

### Relationship between the four mechanisms

| Mechanism | Responsibility |
|---|---|
| Pull Request | Provides the workflow for proposing changes |
| Code Review | Evaluates proposed changes |
| Approvals | Represents review decisions |
| Branch Protection | Enforces repository-level merge conditions |

These mechanisms operate together but are not interchangeable.

## 15. Security and Production Considerations

A production contract testing platform requires controls beyond structural validation.

### Authentication and authorization

- Authenticate consumers and providers.
- Restrict contract publication permissions.
- Require authorized access to verification results.
- Separate administrative permissions from reviewer permissions.
- Apply least-privilege access to repository operations.

### Sensitive information

- Avoid storing real credentials in contract examples.
- Use synthetic personal information in test payloads.
- Mask sensitive response values in execution logs.
- Protect contract registries and verification reports.
- Apply retention rules to stored execution data.

### Provider isolation

Contract tests should run in controlled environments.

Tests that modify provider data should use isolated datasets or transactional cleanup.

Production APIs should not be used for destructive verification interactions without an explicitly controlled testing strategy.

### Reliability

A production implementation should consider:

- Request timeouts.
- Retry limits.
- Exponential backoff.
- Rate limits.
- Idempotency.
- Concurrent execution.
- Provider availability.
- Partial verification failures.
- Durable execution records.
- Audit logging.

Retries must be designed carefully. Repeating a non-idempotent operation may create duplicate resources or transactions.

### Performance

Contracts should be grouped by provider and executed with controlled concurrency.

Repeated schema definitions can be cached using immutable contract versions.

Verification reports should be indexed by contract, provider version, execution time, and result state.

Database queries should use pagination for large verification histories.

### Reliability of compatibility results

Structural compatibility checks are necessary but insufficient for complete behavioral compatibility.

Production-grade verification should also consider:

- Authentication behavior.
- Authorization rules.
- Pagination.
- Sorting.
- Error response semantics.
- Rate-limit behavior.
- Timezone handling.
- Numeric precision.
- Response latency.
- Backward compatibility across multiple consumer versions.

## 16. Implementation Comparison

| Capability | Python | JavaScript | C++17 | Java 17 | PostgreSQL |
|---|---|---|---|---|---|
| Contract definitions | Yes | Yes | Yes | Yes | Yes |
| Consumer expectations | Yes | Yes | Yes | Yes | Yes |
| Provider simulation | Yes | Yes | Yes | Yes | Stored examples |
| Schema validation | Yes | Yes | Yes | Yes | Constraints and field metadata |
| Contract verification | Yes | Yes | Yes | Yes | Verification records |
| Compatibility analysis | Yes | Yes | Yes | Yes | Compatibility reports |
| Pull Request policy | Yes | Yes | Yes | Yes | Yes |
| Approval evaluation | Yes | Yes | Yes | Yes | Yes |
| Branch protection | Simulated | Simulated | Yes | Yes | Yes |
| Automated assertions | Yes | Yes | Negative scenarios | Negative scenarios | Integrity checks |
| Persistent storage | No | No | No | No | Yes |

## 17. Limitations and Interpretation

The implementations are deliberately self-contained learning systems.

They demonstrate contract modeling, provider verification, compatibility analysis, and the relationship between automated testing and repository governance.

They do not implement a complete distributed contract registry or a production HTTP testing infrastructure.

The provider implementations are local simulations rather than deployed network services.

The SQL implementation stores verification evidence but does not execute HTTP requests. Actual HTTP execution belongs in an application or test runner that writes its results into the database.

The compatibility analyzers use structural rules. They cannot establish complete semantic compatibility without additional behavioral specifications and consumer-specific tests.

The repository governance models demonstrate merge conditions. They do not directly modify Git repositories or enforce permissions on a hosted source-control platform.

These boundaries distinguish contract definition, execution, verification evidence, compatibility assessment, human review, and repository enforcement as separate engineering responsibilities.
