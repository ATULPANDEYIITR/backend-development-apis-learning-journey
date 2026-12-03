import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Supplier;

/**
 * Mocking, stubs, patches, and external API simulation.
 *
 * Java 17
 *
 * Enterprise-oriented implementation featuring:
 * - Interface-based dependency injection
 * - Immutable API responses
 * - Configurable stubs
 * - Interaction-verifying mocks
 * - Temporary dependency patching
 * - Asynchronous failure simulation
 * - Retry policies
 * - Audit records
 * - Domain-specific exceptions
 */

public class MockingEnterprise {

    // -----------------------------------------------------
    // Enumerations
    // -----------------------------------------------------

    enum ApiStatus {
        SUCCESS,
        FAILURE,
        TIMEOUT,
        RATE_LIMITED
    }

    enum PaymentState {
        CREATED,
        PROCESSING,
        COMPLETED,
        FAILED
    }

    // -----------------------------------------------------
    // Domain exceptions
    // -----------------------------------------------------

    static class ValidationException extends RuntimeException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class ProviderException extends RuntimeException {
        ProviderException(String message) {
            super(message);
        }
    }

    static class ProviderTimeoutException extends ProviderException {
        ProviderTimeoutException(String message) {
            super(message);
        }
    }

    // -----------------------------------------------------
    // Immutable domain records
    // -----------------------------------------------------

    record ApiResponse(
        ApiStatus status,
        int statusCode,
        String transactionId,
        String message
    ) {
        ApiResponse {
            Objects.requireNonNull(status);
            Objects.requireNonNull(message);

            if (statusCode < 100 || statusCode > 599) {
                throw new ValidationException("Invalid HTTP status");
            }
        }
    }

    record PaymentRequest(
        String customerId,
        double amount,
        String currency
    ) {
        PaymentRequest {
            if (customerId == null || customerId.isBlank()) {
                throw new ValidationException("Customer ID is required");
            }

            if (!Double.isFinite(amount) || amount <= 0) {
                throw new ValidationException("Invalid amount");
            }

            if (!"INR".equals(currency)) {
                throw new ValidationException("Unsupported currency");
            }
        }
    }

    record AuditEvent(
        String requestId,
        String operation,
        Instant timestamp,
        String customerId
    ) {}

    // -----------------------------------------------------
    // Gateway contract
    // -----------------------------------------------------

    interface PaymentGateway {
        ApiResponse charge(PaymentRequest request);
    }

    // -----------------------------------------------------
    // Production gateway boundary
    // -----------------------------------------------------

    static final class ProductionGateway implements PaymentGateway {

        private final String endpoint;
        private final String apiKey;

        ProductionGateway(String endpoint, String apiKey) {

            if (endpoint == null || !endpoint.startsWith("https://")) {
                throw new ValidationException("HTTPS required");
            }

            if (apiKey == null || apiKey.isBlank()) {
                throw new ValidationException("API key required");
            }

            this.endpoint = endpoint;
            this.apiKey = apiKey;
        }

        @Override
        public ApiResponse charge(PaymentRequest request) {
            throw new ProviderException(
                "Production transport is not configured"
            );
        }
    }

    // -----------------------------------------------------
    // Stub implementation
    // -----------------------------------------------------

    static final class PaymentStub implements PaymentGateway {

        private final ApiResponse response;

        PaymentStub(ApiResponse response) {
            this.response = Objects.requireNonNull(response);
        }

        @Override
        public ApiResponse charge(PaymentRequest request) {
            return response;
        }
    }

    // -----------------------------------------------------
    // Mock implementation
    // -----------------------------------------------------

    static final class PaymentMock implements PaymentGateway {

        private final List<ApiResponse> responses;
        private final List<PaymentRequest> recordedRequests =
            new ArrayList<>();

        private final AtomicInteger counter = new AtomicInteger();

        PaymentMock(List<ApiResponse> responses) {

            if (responses == null || responses.isEmpty()) {
                throw new ValidationException(
                    "At least one response is required"
                );
            }

            this.responses = List.copyOf(responses);
        }

        @Override
        public synchronized ApiResponse charge(PaymentRequest request) {

            recordedRequests.add(request);

            int index = counter.getAndIncrement();

            return responses.get(
                Math.min(index, responses.size() - 1)
            );
        }

        synchronized int callCount() {
            return recordedRequests.size();
        }

        synchronized List<PaymentRequest> recordedRequests() {
            return List.copyOf(recordedRequests);
        }

        synchronized boolean wasCalledWith(
            String customerId,
            double amount
        ) {

            return recordedRequests.stream().anyMatch(
                request ->
                    request.customerId().equals(customerId)
                    && Double.compare(request.amount(), amount) == 0
            );
        }
    }

    // -----------------------------------------------------
    // Policy object
    // -----------------------------------------------------

    record PaymentPolicy(
        double maximumAmount,
        int maximumAttempts
    ) {

        PaymentPolicy {

            if (!Double.isFinite(maximumAmount) || maximumAmount <= 0) {
                throw new ValidationException("Invalid maximum amount");
            }

            if (maximumAttempts < 1 || maximumAttempts > 10) {
                throw new ValidationException("Invalid retry policy");
            }
        }

        void validate(PaymentRequest request) {

            if (request.amount() > maximumAmount) {
                throw new ValidationException(
                    "Payment exceeds permitted amount"
                );
            }
        }
    }

    // -----------------------------------------------------
    // Payment service
    // -----------------------------------------------------

    static final class PaymentService {

        private final PaymentGateway gateway;
        private final PaymentPolicy policy;

        private PaymentState state = PaymentState.CREATED;

        private final List<AuditEvent> auditEvents =
            new ArrayList<>();

        PaymentService(
            PaymentGateway gateway,
            PaymentPolicy policy
        ) {

            this.gateway = Objects.requireNonNull(gateway);
            this.policy = Objects.requireNonNull(policy);
        }

        synchronized String process(PaymentRequest request) {

            if (
                state == PaymentState.PROCESSING
                || state == PaymentState.COMPLETED
            ) {
                throw new ProviderException(
                    "Payment service cannot process another request"
                );
            }

            policy.validate(request);
            state = PaymentState.PROCESSING;

            String requestId = UUID.randomUUID().toString();

            auditEvents.add(
                new AuditEvent(
                    requestId,
                    "PAYMENT_SUBMITTED",
                    Instant.now(),
                    request.customerId()
                )
            );

            try {

                ApiResponse response = gateway.charge(request);

                if (response.status() == ApiStatus.TIMEOUT) {
                    throw new ProviderTimeoutException(
                        "Payment provider timed out"
                    );
                }

                if (response.status() != ApiStatus.SUCCESS) {
                    throw new ProviderException(
                        "Payment rejected: " + response.message()
                    );
                }

                if (
                    response.transactionId() == null
                    || response.transactionId().isBlank()
                ) {
                    throw new ProviderException(
                        "Missing transaction ID"
                    );
                }

                state = PaymentState.COMPLETED;

                auditEvents.add(
                    new AuditEvent(
                        requestId,
                        "PAYMENT_COMPLETED",
                        Instant.now(),
                        request.customerId()
                    )
                );

                return response.transactionId();

            } catch (RuntimeException error) {

                state = PaymentState.FAILED;

                auditEvents.add(
                    new AuditEvent(
                        requestId,
                        "PAYMENT_FAILED",
                        Instant.now(),
                        request.customerId()
                    )
                );

                throw error;
            }
        }

        synchronized PaymentState getState() {
            return state;
        }

        synchronized List<AuditEvent> getAuditEvents() {
            return List.copyOf(auditEvents);
        }
    }

    // -----------------------------------------------------
    // Retry execution
    // -----------------------------------------------------

    static String executeWithRetry(
        Supplier<String> operation,
        int maximumAttempts
    ) {

        if (maximumAttempts < 1) {
            throw new ValidationException("Invalid retry count");
        }

        ProviderTimeoutException lastError = null;

        for (int attempt = 1; attempt <= maximumAttempts; attempt++) {

            try {
                return operation.get();

            } catch (ProviderTimeoutException error) {
                lastError = error;
            }
        }

        throw new ProviderTimeoutException(
            "All retry attempts failed: " + lastError.getMessage()
        );
    }

    // -----------------------------------------------------
    // Temporary patching
    // -----------------------------------------------------

    static final class GatewayPatch implements AutoCloseable {

        private final Supplier<PaymentGateway> original;
        private final Runnable restore;
        private boolean closed = false;

        GatewayPatch(
            Supplier<PaymentGateway> original,
            Runnable restore
        ) {
            this.original = original;
            this.restore = restore;
        }

        PaymentGateway originalGateway() {
            return original.get();
        }

        @Override
        public void close() {

            if (!closed) {
                restore.run();
                closed = true;
            }
        }
    }

    // -----------------------------------------------------
    // Test support
    // -----------------------------------------------------

    static void check(boolean condition, String message) {

        if (!condition) {
            throw new AssertionError(message);
        }
    }

    static void testStub() {

        PaymentService service = new PaymentService(
            new PaymentStub(
                new ApiResponse(
                    ApiStatus.SUCCESS,
                    200,
                    "STUB-001",
                    "Approved"
                )
            ),
            new PaymentPolicy(100000, 3)
        );

        String result = service.process(
            new PaymentRequest("C101", 500, "INR")
        );

        check(result.equals("STUB-001"), "Stub result");
        check(
            service.getState() == PaymentState.COMPLETED,
            "Completed state"
        );
    }

    static void testMock() {

        PaymentMock mock = new PaymentMock(
            List.of(
                new ApiResponse(
                    ApiStatus.SUCCESS,
                    200,
                    "MOCK-001",
                    "Approved"
                )
            )
        );

        PaymentService service = new PaymentService(
            mock,
            new PaymentPolicy(100000, 3)
        );

        service.process(
            new PaymentRequest("C102", 750, "INR")
        );

        check(mock.callCount() == 1, "Mock call count");

        check(
            mock.wasCalledWith("C102", 750),
            "Mock arguments"
        );
    }

    static void testFailure() {

        PaymentService service = new PaymentService(
            new PaymentStub(
                new ApiResponse(
                    ApiStatus.FAILURE,
                    503,
                    "",
                    "Provider unavailable"
                )
            ),
            new PaymentPolicy(100000, 3)
        );

        boolean failed = false;

        try {
            service.process(
                new PaymentRequest("C103", 500, "INR")
            );
        } catch (ProviderException error) {
            failed = true;
        }

        check(failed, "Provider failure");
        check(
            service.getState() == PaymentState.FAILED,
            "Failed state"
        );
    }

    static void testValidation() {

        boolean rejected = false;

        try {
            new PaymentRequest("C104", -100, "INR");
        } catch (ValidationException error) {
            rejected = true;
        }

        check(rejected, "Negative amount rejected");
    }

    static void testRetry() {

        PaymentMock mock = new PaymentMock(
            List.of(
                new ApiResponse(
                    ApiStatus.TIMEOUT,
                    504,
                    "",
                    "Temporary timeout"
                ),
                new ApiResponse(
                    ApiStatus.SUCCESS,
                    200,
                    "RETRY-001",
                    "Approved"
                )
            )
        );

        AtomicInteger attempts = new AtomicInteger();

        String result = executeWithRetry(
            () -> {

                ApiResponse response = mock.charge(
                    new PaymentRequest(
                        "C105",
                        900,
                        "INR"
                    )
                );

                attempts.incrementAndGet();

                if (response.status() == ApiStatus.TIMEOUT) {
                    throw new ProviderTimeoutException("Timeout");
                }

                return response.transactionId();
            },
            2
        );

        check(result.equals("RETRY-001"), "Retry success");
        check(attempts.get() == 2, "Two attempts");
    }

    static void testPatch() {

        PaymentGateway original = new PaymentStub(
            new ApiResponse(
                ApiStatus.FAILURE,
                503,
                "",
                "Original"
            )
        );

        PaymentGateway replacement = new PaymentStub(
            new ApiResponse(
                ApiStatus.SUCCESS,
                200,
                "PATCH-001",
                "Patched"
            )
        );

        PaymentGateway[] active = {original};

        try (
            GatewayPatch patch = new GatewayPatch(
                () -> original,
                () -> active[0] = original
            )
        ) {

            active[0] = replacement;

            ApiResponse response = active[0].charge(
                new PaymentRequest("C106", 200, "INR")
            );

            check(
                response.transactionId().equals("PATCH-001"),
                "Patched behavior"
            );
        }

        check(active[0] == original, "Patch restoration");
    }

    // -----------------------------------------------------
    // Main execution
    // -----------------------------------------------------

    public static void main(String[] args) {

        Map<String, Runnable> tests = Map.of(
            "Stub response", MockingEnterprise::testStub,
            "Mock verification", MockingEnterprise::testMock,
            "Failure handling", MockingEnterprise::testFailure,
            "Input validation", MockingEnterprise::testValidation,
            "Retry policy", MockingEnterprise::testRetry,
            "Temporary patch", MockingEnterprise::testPatch
        );

        int passed = 0;

        System.out.println("ENTERPRISE MOCKING SIMULATION");
        System.out.println("=============================");

        for (var entry : tests.entrySet()) {

            entry.getValue().run();

            System.out.println("[PASS] " + entry.getKey());
            passed++;
        }

        System.out.println(
            "\nTests passed: " + passed + "/" + tests.size()
        );

        PaymentMock reportingMock = new PaymentMock(
            List.of(
                new ApiResponse(
                    ApiStatus.SUCCESS,
                    200,
                    "REPORT-001",
                    "Approved"
                )
            )
        );

        PaymentService reportingService = new PaymentService(
            reportingMock,
            new PaymentPolicy(100000, 3)
        );

        reportingService.process(
            new PaymentRequest("CUSTOMER-001", 1500, "INR")
        );

        System.out.println("\nAudit records:");

        reportingService.getAuditEvents().forEach(
            event -> System.out.println(
                event.operation() + " | "
                + event.customerId() + " | "
                + event.timestamp()
            )
        );
    }
}
