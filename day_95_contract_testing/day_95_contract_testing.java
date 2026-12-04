import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.atomic.AtomicLong;
import java.util.stream.Collectors;

/*
 * Enterprise Contract Testing and Repository Governance
 *
 * Java 17
 * Dependencies: Java standard library only.
 *
 * javac ContractTesting.java
 * java ContractTesting
 */

public class ContractTesting {

    // ========================================================
    // 1. Enumerations
    // ========================================================

    enum FieldType {
        STRING, INTEGER, NUMBER, BOOLEAN, OBJECT, ARRAY
    }

    enum ContractState {
        DRAFT, PUBLISHED, VERIFIED, FAILED
    }

    enum ReviewState {
        APPROVED, CHANGES_REQUESTED, COMMENTED
    }

    enum CheckState {
        PENDING, PASSED, FAILED
    }

    enum PullRequestState {
        OPEN, CLOSED, MERGED
    }

    enum ChangeClassification {
        COMPATIBLE, BREAKING
    }

    // ========================================================
    // 2. Domain exceptions
    // ========================================================

    static class ContractException extends RuntimeException {
        ContractException(String message) {
            super(message);
        }
    }

    static class GovernanceException extends RuntimeException {
        GovernanceException(String message) {
            super(message);
        }
    }

    // ========================================================
    // 3. Immutable API field and contract types
    // ========================================================

    record FieldDefinition(
        String name,
        FieldType type,
        boolean required,
        boolean nullable,
        Set<String> allowedValues
    ) {
        FieldDefinition {
            Objects.requireNonNull(name);
            Objects.requireNonNull(type);
            allowedValues = Set.copyOf(allowedValues);

            if (!name.matches("[A-Za-z_][A-Za-z0-9_]*")) {
                throw new ContractException("Invalid field name: " + name);
            }

            if (!allowedValues.isEmpty() && type != FieldType.STRING) {
                throw new ContractException("Enums require string fields.");
            }
        }
    }

    record APIContract(
        String id,
        String consumer,
        String provider,
        String endpoint,
        String method,
        String version,
        List<FieldDefinition> requestFields,
        List<FieldDefinition> responseFields,
        int expectedStatus
    ) {
        APIContract {
            Objects.requireNonNull(id);
            Objects.requireNonNull(consumer);
            Objects.requireNonNull(provider);
            Objects.requireNonNull(endpoint);
            Objects.requireNonNull(method);
            Objects.requireNonNull(version);

            requestFields = List.copyOf(requestFields);
            responseFields = List.copyOf(responseFields);

            if (id.isBlank() || consumer.isBlank() || provider.isBlank()) {
                throw new ContractException("Contract identity is incomplete.");
            }

            if (!endpoint.startsWith("/")) {
                throw new ContractException("Invalid API endpoint.");
            }

            if (!Set.of("GET", "POST", "PUT", "PATCH", "DELETE")
                    .contains(method)) {
                throw new ContractException("Unsupported HTTP method.");
            }

            if (!version.matches("\\d+\\.\\d+\\.\\d+")) {
                throw new ContractException("Invalid semantic version.");
            }

            if (expectedStatus < 100 || expectedStatus > 599) {
                throw new ContractException("Invalid HTTP status.");
            }

            validateUniqueFields(requestFields);
            validateUniqueFields(responseFields);
        }

        private static void validateUniqueFields(
            List<FieldDefinition> fields
        ) {
            Set<String> names = new HashSet<>();

            for (FieldDefinition field : fields) {
                if (!names.add(field.name())) {
                    throw new ContractException(
                        "Duplicate field: " + field.name()
                    );
                }
            }
        }
    }

    // ========================================================
    // 4. Contract registry and publication lifecycle
    // ========================================================

    static class ContractRegistry {
        private final Map<String, APIContract> contracts =
            new HashMap<>();

        private final Map<String, ContractState> states =
            new HashMap<>();

        public synchronized void register(APIContract contract) {
            Objects.requireNonNull(contract);

            if (contracts.containsKey(contract.id())) {
                throw new ContractException("Duplicate contract.");
            }

            contracts.put(contract.id(), contract);
            states.put(contract.id(), ContractState.DRAFT);
        }

        public synchronized void publish(String id) {
            require(id);

            if (states.get(id) != ContractState.DRAFT) {
                throw new ContractException(
                    "Only draft contracts can be published."
                );
            }

            states.put(id, ContractState.PUBLISHED);
        }

        public synchronized void updateState(
            String id,
            ContractState state
        ) {
            require(id);
            states.put(id, Objects.requireNonNull(state));
        }

        public synchronized APIContract require(String id) {
            APIContract contract = contracts.get(id);

            if (contract == null) {
                throw new ContractException("Unknown contract: " + id);
            }

            return contract;
        }

        public synchronized List<APIContract> publishedFor(
            String provider
        ) {
            return contracts.values().stream()
                .filter(c -> c.provider().equals(provider))
                .filter(c -> states.get(c.id()) != ContractState.DRAFT)
                .toList();
        }
    }

    // ========================================================
    // 5. API response and provider abstraction
    // ========================================================

    record APIResponse(
        int status,
        Map<String, Object> body
    ) {
        APIResponse {
            body = Map.copyOf(body);
        }
    }

    interface APIProvider {
        APIResponse execute(
            String method,
            String endpoint,
            Map<String, Object> request
        );
    }

    static class UserProvider implements APIProvider {
        private final Map<Integer, Map<String, Object>> users =
            new HashMap<>();

        UserProvider() {
            users.put(
                101,
                Map.of(
                    "id", 101,
                    "name", "Ananya Sharma",
                    "email", "ananya@example.com",
                    "status", "active"
                )
            );
        }

        @Override
        public APIResponse execute(
            String method,
            String endpoint,
            Map<String, Object> request
        ) {
            if (method.equals("GET") &&
                endpoint.matches("/users/\\d+")) {

                int id = Integer.parseInt(
                    endpoint.substring(endpoint.lastIndexOf('/') + 1)
                );

                Map<String, Object> user = users.get(id);

                if (user == null) {
                    return new APIResponse(
                        404,
                        Map.of("error", "User not found")
                    );
                }

                return new APIResponse(200, user);
            }

            if (method.equals("POST") && endpoint.equals("/users")) {
                Object name = request.get("name");
                Object email = request.get("email");

                if (!(name instanceof String nameValue) ||
                    nameValue.isBlank() ||
                    !(email instanceof String emailValue) ||
                    !emailValue.matches("[^@\\s]+@[^@\\s]+\\.[^@\\s]+")) {

                    return new APIResponse(
                        400,
                        Map.of("error", "Invalid registration")
                    );
                }

                int id = users.keySet().stream()
                    .mapToInt(Integer::intValue)
                    .max()
                    .orElse(100) + 1;

                Map<String, Object> user = Map.of(
                    "id", id,
                    "name", nameValue,
                    "email", emailValue,
                    "status", "active"
                );

                users.put(id, user);

                return new APIResponse(201, user);
            }

            return new APIResponse(
                404,
                Map.of("error", "Endpoint not found")
            );
        }
    }

    // ========================================================
    // 6. Contract validation engine
    // ========================================================

    record VerificationResult(
        String contractId,
        boolean passed,
        List<String> errors,
        Instant verifiedAt
    ) {
        VerificationResult {
            errors = List.copyOf(errors);
        }
    }

    static class ContractVerifier {

        public VerificationResult verify(
            APIContract contract,
            APIProvider provider,
            Map<String, Object> request
        ) {
            List<String> errors = new ArrayList<>();

            validatePayload(
                request,
                contract.requestFields(),
                "Request",
                errors
            );

            if (!errors.isEmpty()) {
                return result(contract, errors);
            }

            APIResponse response;

            try {
                response = provider.execute(
                    contract.method(),
                    contract.endpoint(),
                    Map.copyOf(request)
                );
            } catch (RuntimeException exception) {
                errors.add(
                    "Provider execution failed: " +
                    exception.getClass().getSimpleName()
                );

                return result(contract, errors);
            }

            if (response.status() != contract.expectedStatus()) {
                errors.add(
                    "Expected status " + contract.expectedStatus() +
                    ", received " + response.status()
                );
            } else {
                validatePayload(
                    response.body(),
                    contract.responseFields(),
                    "Response",
                    errors
                );
            }

            return result(contract, errors);
        }

        private VerificationResult result(
            APIContract contract,
            List<String> errors
        ) {
            return new VerificationResult(
                contract.id(),
                errors.isEmpty(),
                errors,
                Instant.now()
            );
        }

        private void validatePayload(
            Map<String, Object> payload,
            List<FieldDefinition> fields,
            String context,
            List<String> errors
        ) {
            for (FieldDefinition field : fields) {
                if (!payload.containsKey(field.name())) {
                    if (field.required()) {
                        errors.add(
                            context + ": missing field " + field.name()
                        );
                    }
                    continue;
                }

                Object value = payload.get(field.name());

                if (value == null) {
                    if (!field.nullable()) {
                        errors.add(
                            context + ": null not allowed for " + field.name()
                        );
                    }
                    continue;
                }

                if (!matchesType(value, field.type())) {
                    errors.add(
                        context + ": invalid type for " + field.name()
                    );
                    continue;
                }

                if (!field.allowedValues().isEmpty() &&
                    !field.allowedValues().contains(value)) {
                    errors.add(
                        context + ": invalid enum value for " + field.name()
                    );
                }
            }
        }

        private boolean matchesType(
            Object value,
            FieldType type
        ) {
            return switch (type) {
                case STRING -> value instanceof String;

                case INTEGER -> value instanceof Byte ||
                    value instanceof Short ||
                    value instanceof Integer ||
                    value instanceof Long;

                case NUMBER -> value instanceof Number;

                case BOOLEAN -> value instanceof Boolean;

                case OBJECT -> value instanceof Map<?, ?>;

                case ARRAY -> value instanceof List<?>;
            };
        }
    }

    // ========================================================
    // 7. Compatibility analysis
    // ========================================================

    record CompatibilityReport(
        ChangeClassification classification,
        List<String> reasons
    ) {
        CompatibilityReport {
            reasons = List.copyOf(reasons);
        }
    }

    static class CompatibilityAnalyzer {

        public CompatibilityReport compare(
            APIContract oldContract,
            APIContract newContract
        ) {
            List<String> reasons = new ArrayList<>();

            if (!oldContract.endpoint().equals(newContract.endpoint()) ||
                !oldContract.method().equals(newContract.method()) ||
                oldContract.expectedStatus() != newContract.expectedStatus()) {
                reasons.add("Endpoint or response semantics changed.");
            }

            Map<String, FieldDefinition> oldResponse =
                index(oldContract.responseFields());

            Map<String, FieldDefinition> newResponse =
                index(newContract.responseFields());

            for (var entry : oldResponse.entrySet()) {
                String name = entry.getKey();
                FieldDefinition previous = entry.getValue();
                FieldDefinition current = newResponse.get(name);

                if (current == null) {
                    reasons.add("Removed response field: " + name);
                    continue;
                }

                if (previous.type() != current.type()) {
                    reasons.add("Changed response type: " + name);
                }

                if (!previous.nullable() && current.nullable()) {
                    reasons.add("Response field became nullable: " + name);
                }

                if (!previous.required() && current.required()) {
                    reasons.add("Response field became required: " + name);
                }

                if (!previous.allowedValues().isEmpty() &&
                    !current.allowedValues().containsAll(
                        previous.allowedValues()
                    )) {
                    reasons.add("Response enum narrowed: " + name);
                }
            }

            for (var entry : newResponse.entrySet()) {
                if (!oldResponse.containsKey(entry.getKey()) &&
                    entry.getValue().required()) {
                    reasons.add(
                        "New required response field: " + entry.getKey()
                    );
                }
            }

            Map<String, FieldDefinition> oldRequest =
                index(oldContract.requestFields());

            for (FieldDefinition current : newContract.requestFields()) {
                FieldDefinition previous = oldRequest.get(current.name());

                if (previous == null && current.required()) {
                    reasons.add(
                        "New required request field: " + current.name()
                    );
                } else if (
                    previous != null &&
                    previous.type() != current.type()
                ) {
                    reasons.add(
                        "Changed request type: " + current.name()
                    );
                }
            }

            return new CompatibilityReport(
                reasons.isEmpty()
                    ? ChangeClassification.COMPATIBLE
                    : ChangeClassification.BREAKING,
                reasons
            );
        }

        private Map<String, FieldDefinition> index(
            List<FieldDefinition> fields
        ) {
            return fields.stream().collect(
                Collectors.toUnmodifiableMap(
                    FieldDefinition::name,
                    field -> field
                )
            );
        }
    }

    // ========================================================
    // 8. Enterprise review policy
    // ========================================================

    record Review(
        String reviewer,
        ReviewState state,
        boolean dismissed
    ) {
        Review {
            Objects.requireNonNull(reviewer);
            Objects.requireNonNull(state);

            if (reviewer.isBlank()) {
                throw new GovernanceException("Reviewer is required.");
            }
        }
    }

    record BranchProtectionPolicy(
        String branch,
        int requiredApprovals,
        Set<String> requiredChecks,
        boolean requireResolvedConversations,
        boolean prohibitDirectPush,
        boolean prohibitForcePush,
        boolean prohibitDeletion,
        boolean requireLinearHistory
    ) {
        BranchProtectionPolicy {
            Objects.requireNonNull(branch);
            requiredChecks = Set.copyOf(requiredChecks);

            if (requiredApprovals < 0) {
                throw new GovernanceException(
                    "Approval count cannot be negative."
                );
            }
        }
    }

    record PullRequest(
        long number,
        String sourceBranch,
        String targetBranch,
        PullRequestState state,
        boolean draft,
        List<Review> reviews,
        Map<String, CheckState> checks,
        boolean conversationsResolved,
        boolean linearHistory
    ) {
        PullRequest {
            if (number <= 0) {
                throw new GovernanceException("Invalid PR number.");
            }

            reviews = List.copyOf(reviews);
            checks = Map.copyOf(checks);
        }
    }

    record EligibilityResult(
        boolean eligible,
        List<String> failures
    ) {
        EligibilityResult {
            failures = List.copyOf(failures);
        }
    }

    // ========================================================
    // 9. Merge eligibility service
    // ========================================================

    interface EligibilityService {
        EligibilityResult evaluate(
            PullRequest pullRequest,
            BranchProtectionPolicy policy
        );
    }

    static class DefaultEligibilityService
        implements EligibilityService {

        @Override
        public EligibilityResult evaluate(
            PullRequest pr,
            BranchProtectionPolicy policy
        ) {
            List<String> failures = new ArrayList<>();

            if (pr.state() != PullRequestState.OPEN) {
                failures.add("Pull Request is not open.");
            }

            if (pr.draft()) {
                failures.add("Draft Pull Request cannot merge.");
            }

            if (pr.sourceBranch().isBlank() ||
                !pr.targetBranch().equals(policy.branch()) ||
                pr.sourceBranch().equals(pr.targetBranch())) {
                failures.add("Invalid branch relationship.");
            }

            Set<String> approvers = new HashSet<>();

            for (Review review : pr.reviews()) {
                if (review.dismissed()) continue;

                if (review.state() == ReviewState.APPROVED) {
                    approvers.add(review.reviewer());
                }

                if (review.state() == ReviewState.CHANGES_REQUESTED) {
                    failures.add("Changes requested by reviewer.");
                }
            }

            if (approvers.size() < policy.requiredApprovals()) {
                failures.add("Insufficient distinct approvals.");
            }

            for (String check : policy.requiredChecks()) {
                if (pr.checks().get(check) != CheckState.PASSED) {
                    failures.add("Missing or failed check: " + check);
                }
            }

            if (policy.requireResolvedConversations() &&
                !pr.conversationsResolved()) {
                failures.add("Unresolved conversations.");
            }

            if (policy.requireLinearHistory() && !pr.linearHistory()) {
                failures.add("Linear history required.");
            }

            return new EligibilityResult(
                failures.isEmpty(),
                failures
            );
        }
    }

    // ========================================================
    // 10. Demonstration
    // ========================================================

    private static FieldDefinition field(
        String name,
        FieldType type,
        boolean required,
        Set<String> values
    ) {
        return new FieldDefinition(
            name,
            type,
            required,
            false,
            values
        );
    }

    public static void main(String[] args) {
        try {
            APIContract contract = new APIContract(
                "USER-001",
                "OrderService",
                "UserService",
                "/users/101",
                "GET",
                "1.0.0",
                List.of(),
                List.of(
                    field("id", FieldType.INTEGER, true, Set.of()),
                    field("name", FieldType.STRING, true, Set.of()),
                    field("email", FieldType.STRING, true, Set.of()),
                    field(
                        "status",
                        FieldType.STRING,
                        true,
                        Set.of("active", "inactive")
                    )
                ),
                200
            );

            ContractRegistry registry = new ContractRegistry();
            registry.register(contract);
            registry.publish(contract.id());

            UserProvider provider = new UserProvider();
            ContractVerifier verifier = new ContractVerifier();

            VerificationResult verification = verifier.verify(
                contract,
                provider,
                Map.of()
            );

            System.out.println("CONTRACT VERIFICATION");
            System.out.println("Passed: " + verification.passed());

            verification.errors().forEach(System.out::println);

            APIContract updated = new APIContract(
                "USER-002",
                "OrderService",
                "UserService",
                "/users/101",
                "GET",
                "2.0.0",
                List.of(),
                List.of(
                    field("id", FieldType.INTEGER, true, Set.of()),
                    field("name", FieldType.STRING, true, Set.of())
                ),
                200
            );

            CompatibilityReport report =
                new CompatibilityAnalyzer().compare(contract, updated);

            System.out.println("\nCOMPATIBILITY");
            System.out.println(report.classification());
            report.reasons().forEach(System.out::println);

            BranchProtectionPolicy policy =
                new BranchProtectionPolicy(
                    "main",
                    2,
                    Set.of("contract-tests", "security-tests"),
                    true,
                    true,
                    true,
                    true,
                    true
                );

            PullRequest pr = new PullRequest(
                42,
                "feature/user-api",
                "main",
                PullRequestState.OPEN,
                false,
                List.of(
                    new Review(
                        "reviewer-1",
                        ReviewState.APPROVED,
                        false
                    ),
                    new Review(
                        "reviewer-2",
                        ReviewState.APPROVED,
                        false
                    )
                ),
                Map.of(
                    "contract-tests", CheckState.PASSED,
                    "security-tests", CheckState.PASSED
                ),
                true,
                true
            );

            EligibilityService service =
                new DefaultEligibilityService();

            EligibilityResult eligibility =
                service.evaluate(pr, policy);

            System.out.println("\nMERGE ELIGIBILITY");
            System.out.println(eligibility.eligible());
            eligibility.failures().forEach(System.out::println);

            if (!verification.passed() || !eligibility.eligible()) {
                throw new GovernanceException(
                    "Unexpected failure in valid scenario."
                );
            }

            PullRequest failedPR = new PullRequest(
                43,
                "feature/user-api",
                "main",
                PullRequestState.OPEN,
                false,
                pr.reviews(),
                Map.of(
                    "contract-tests", CheckState.FAILED,
                    "security-tests", CheckState.PASSED
                ),
                true,
                true
            );

            if (service.evaluate(failedPR, policy).eligible()) {
                throw new GovernanceException(
                    "Failed contract test incorrectly allowed merge."
                );
            }

            System.out.println(
                "\nNegative governance test passed."
            );

        } catch (RuntimeException exception) {
            System.err.println(
                "Execution failed: " + exception.getMessage()
            );
            System.exit(1);
        }
    }
}
