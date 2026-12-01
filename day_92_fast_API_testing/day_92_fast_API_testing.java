/*
 * FastAPI Testing: Java 17 Enterprise API Testing Model
 *
 * Compile:
 *   javac FastAPITesting.java
 *
 * Execute:
 *   java FastAPITesting
 *
 * This implementation provides an enterprise-oriented testing
 * architecture with:
 *
 * - Typed test scenarios
 * - Authentication and authorization policies
 * - Dependency injection interfaces
 * - Test-specific repository implementations
 * - HTTP contract validation
 * - Immutable test results
 * - Lifecycle management and test isolation
 *
 * The program models FastAPI behavior without third-party libraries.
 */

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Objects;
import java.util.function.Supplier;
import java.util.stream.Collectors;

// ============================================================
// 1. APPLICATION ENTRY POINT
// ============================================================

public class FastAPITesting {

    public static void main(String[] args) {

        System.out.println("FASTAPI ENTERPRISE TESTING MODEL");
        System.out.println("================================");

        TestSuite suite = new TestSuite();

        suite.register(new HealthTest());
        suite.register(new AuthenticationTest());
        suite.register(new AuthorizationTest());
        suite.register(new DependencyOverrideTest());
        suite.register(new ValidationTest());
        suite.register(new IsolationTest());

        TestReport report = suite.execute();

        report.print();

        if (report.failed() > 0) {
            System.exit(1);
        }
    }
}

// ============================================================
// 2. DOMAIN TYPES
// ============================================================

enum Role {
    USER,
    ADMIN
}

enum TestState {
    PASSED,
    FAILED
}

record User(String username, Role role) {

    User {
        if (username == null || username.isBlank()) {
            throw new IllegalArgumentException(
                "Username cannot be empty"
            );
        }

        Objects.requireNonNull(role);
    }
}

record Item(int id, String name, double price) {

    Item {
        if (id <= 0) {
            throw new IllegalArgumentException(
                "Invalid item identifier"
            );
        }

        if (name == null || name.length() < 2
                || name.length() > 100) {
            throw new IllegalArgumentException(
                "Invalid item name"
            );
        }

        if (!Double.isFinite(price)
                || price <= 0
                || price > 1_000_000) {
            throw new IllegalArgumentException(
                "Invalid item price"
            );
        }
    }
}

// ============================================================
// 3. HTTP RESPONSE MODEL
// ============================================================

record ApiResponse(
    int statusCode,
    String contentType,
    String body,
    Map<String, String> headers
) {

    ApiResponse {
        if (statusCode < 100 || statusCode > 599) {
            throw new IllegalArgumentException(
                "Invalid HTTP status"
            );
        }

        Objects.requireNonNull(contentType);
        Objects.requireNonNull(body);

        headers = Map.copyOf(headers);
    }
}

// ============================================================
// 4. CUSTOM EXCEPTIONS
// ============================================================

class TestFailureException extends RuntimeException {

    TestFailureException(String message) {
        super(message);
    }
}

class AuthenticationException extends RuntimeException {

    AuthenticationException(String message) {
        super(message);
    }
}

class AuthorizationException extends RuntimeException {

    AuthorizationException(String message) {
        super(message);
    }
}

// ============================================================
// 5. REPOSITORY ABSTRACTION
// ============================================================

interface ItemRepository {

    List<Item> findAll();

    Item save(String name, double price);

    int size();
}

class InMemoryItemRepository implements ItemRepository {

    private final Map<Integer, Item> items =
        new HashMap<>();

    private int nextId = 1;

    @Override
    public synchronized List<Item> findAll() {
        return List.copyOf(items.values());
    }

    @Override
    public synchronized Item save(
        String name,
        double price
    ) {
        Item item = new Item(nextId++, name, price);

        items.put(item.id(), item);

        return item;
    }

    @Override
    public synchronized int size() {
        return items.size();
    }
}

// ============================================================
// 6. DEPENDENCY INJECTION CONTAINER
// ============================================================

class DependencyRegistry {

    private final ItemRepository productionRepository;

    private ItemRepository activeRepository;

    DependencyRegistry() {
        this.productionRepository =
            new InMemoryItemRepository();

        this.activeRepository = productionRepository;
    }

    synchronized ItemRepository repository() {
        return activeRepository;
    }

    synchronized void overrideRepository(
        ItemRepository replacement
    ) {
        Objects.requireNonNull(replacement);

        activeRepository = replacement;
    }

    synchronized void reset() {
        activeRepository = productionRepository;
    }

    synchronized boolean isOverridden() {
        return activeRepository != productionRepository;
    }
}

// ============================================================
// 7. AUTHENTICATION SERVICE
// ============================================================

class AuthenticationService {

    private final Map<String, User> tokenRegistry =
        Map.of(
            "user-test-token",
            new User("test_user", Role.USER),

            "admin-test-token",
            new User("test_admin", Role.ADMIN)
        );

    Optional<User> authenticate(String authorization) {

        if (authorization == null ||
                !authorization.startsWith("Bearer ")) {
            return Optional.empty();
        }

        String token = authorization.substring(7);

        if (token.isBlank()) {
            return Optional.empty();
        }

        return Optional.ofNullable(
            tokenRegistry.get(token)
        );
    }

    User requireUser(String authorization) {

        return authenticate(authorization)
            .orElseThrow(
                () -> new AuthenticationException(
                    "Authentication required"
                )
            );
    }

    User requireAdmin(String authorization) {

        User user = requireUser(authorization);

        if (user.role() != Role.ADMIN) {
            throw new AuthorizationException(
                "Administrator access required"
            );
        }

        return user;
    }
}

// ============================================================
// 8. HTTP SERVICE
// ============================================================

class FastAPIService {

    private final AuthenticationService authentication;

    private final DependencyRegistry dependencies;

    FastAPIService(
        AuthenticationService authentication,
        DependencyRegistry dependencies
    ) {
        this.authentication = authentication;
        this.dependencies = dependencies;
    }

    ApiResponse health() {

        return new ApiResponse(
            200,
            "application/json",
            "{\"status\":\"healthy\"}",
            Map.of()
        );
    }

    ApiResponse listItems(String authorization) {

        try {
            authentication.requireUser(authorization);

            List<Item> items =
                dependencies.repository().findAll();

            return new ApiResponse(
                200,
                "application/json",
                "{\"count\":" + items.size() + "}",
                Map.of()
            );

        } catch (AuthenticationException error) {

            return unauthorized();
        }
    }

    ApiResponse adminDashboard(String authorization) {

        try {
            User user = authentication.requireAdmin(
                authorization
            );

            return new ApiResponse(
                200,
                "application/json",
                "{\"username\":\"" + user.username() + "\"}",
                Map.of()
            );

        } catch (AuthenticationException error) {

            return unauthorized();

        } catch (AuthorizationException error) {

            return forbidden();
        }
    }

    ApiResponse createItem(
        String authorization,
        String name,
        double price
    ) {

        try {
            authentication.requireAdmin(authorization);

            Item item = dependencies.repository().save(
                name,
                price
            );

            return new ApiResponse(
                201,
                "application/json",
                "{\"item_id\":" + item.id() + "}",
                Map.of()
            );

        } catch (AuthenticationException error) {

            return unauthorized();

        } catch (AuthorizationException error) {

            return forbidden();

        } catch (IllegalArgumentException error) {

            return new ApiResponse(
                422,
                "application/json",
                "{\"detail\":\"Invalid item data\"}",
                Map.of()
            );
        }
    }

    private ApiResponse unauthorized() {

        return new ApiResponse(
            401,
            "application/json",
            "{\"detail\":\"Authentication required\"}",
            Map.of("WWW-Authenticate", "Bearer")
        );
    }

    private ApiResponse forbidden() {

        return new ApiResponse(
            403,
            "application/json",
            "{\"detail\":\"Administrator access required\"}",
            Map.of()
        );
    }
}

// ============================================================
// 9. RESPONSE CONTRACT VALIDATOR
// ============================================================

class ContractValidator {

    static void expectStatus(
        ApiResponse response,
        int expected
    ) {
        if (response.statusCode() != expected) {
            throw new TestFailureException(
                "Expected " + expected +
                ", received " + response.statusCode()
            );
        }
    }

    static void expectJSON(ApiResponse response) {

        if (!response.contentType().contains(
            "application/json"
        )) {
            throw new TestFailureException(
                "Expected JSON response"
            );
        }
    }

    static void expectHeader(
        ApiResponse response,
        String name,
        String expected
    ) {
        String actual = response.headers().get(name);

        if (!Objects.equals(actual, expected)) {
            throw new TestFailureException(
                "Unexpected or missing header: " + name
            );
        }
    }
}

// ============================================================
// 10. TEST EXECUTION FRAMEWORK
// ============================================================

interface TestCase {

    String name();

    void execute(TestEnvironment environment);
}

class TestEnvironment implements AutoCloseable {

    private final DependencyRegistry dependencies;

    private final FastAPIService service;

    TestEnvironment() {

        dependencies = new DependencyRegistry();

        service = new FastAPIService(
            new AuthenticationService(),
            dependencies
        );
    }

    FastAPIService service() {
        return service;
    }

    DependencyRegistry dependencies() {
        return dependencies;
    }

    @Override
    public void close() {
        dependencies.reset();
    }
}

record TestResult(
    String name,
    TestState state,
    String error,
    long durationMillis
) {}

record TestReport(List<TestResult> results) {

    TestReport {
        results = List.copyOf(results);
    }

    long passed() {
        return results.stream()
            .filter(result -> result.state() == TestState.PASSED)
            .count();
    }

    long failed() {
        return results.size() - passed();
    }

    void print() {

        System.out.println("\nTEST RESULTS");
        System.out.println("--------------------------------");

        results.forEach(result -> {
            System.out.println(
                result.state() + " | " +
                result.name() + " | " +
                result.durationMillis() + " ms"
            );

            if (!result.error().isEmpty()) {
                System.out.println(
                    "  Error: " + result.error()
                );
            }
        });

        System.out.println("--------------------------------");
        System.out.println("Total: " + results.size());
        System.out.println("Passed: " + passed());
        System.out.println("Failed: " + failed());
    }
}

class TestSuite {

    private final List<TestCase> tests =
        new ArrayList<>();

    void register(TestCase test) {
        tests.add(Objects.requireNonNull(test));
    }

    TestReport execute() {

        List<TestResult> results = new ArrayList<>();

        for (TestCase test : tests) {

            Instant start = Instant.now();

            try (TestEnvironment environment =
                    new TestEnvironment()) {

                test.execute(environment);

                long duration = Duration.between(
                    start,
                    Instant.now()
                ).toMillis();

                results.add(new TestResult(
                    test.name(),
                    TestState.PASSED,
                    "",
                    duration
                ));

            } catch (Exception error) {

                long duration = Duration.between(
                    start,
                    Instant.now()
                ).toMillis();

                results.add(new TestResult(
                    test.name(),
                    TestState.FAILED,
                    error.getMessage() == null
                        ? error.getClass().getSimpleName()
                        : error.getMessage(),
                    duration
                ));
            }
        }

        return new TestReport(results);
    }
}

// ============================================================
// 11. TEST IMPLEMENTATIONS
// ============================================================

class HealthTest implements TestCase {

    @Override
    public String name() {
        return "Health endpoint contract";
    }

    @Override
    public void execute(TestEnvironment environment) {

        ApiResponse response =
            environment.service().health();

        ContractValidator.expectStatus(response, 200);
        ContractValidator.expectJSON(response);
    }
}

class AuthenticationTest implements TestCase {

    @Override
    public String name() {
        return "Authentication behavior";
    }

    @Override
    public void execute(TestEnvironment environment) {

        ApiResponse missing =
            environment.service().listItems(null);

        ContractValidator.expectStatus(missing, 401);

        ContractValidator.expectHeader(
            missing,
            "WWW-Authenticate",
            "Bearer"
        );

        ApiResponse invalid =
            environment.service().listItems(
                "Bearer invalid-token"
            );

        ContractValidator.expectStatus(invalid, 401);

        ApiResponse valid =
            environment.service().listItems(
                "Bearer user-test-token"
            );

        ContractValidator.expectStatus(valid, 200);
    }
}

class AuthorizationTest implements TestCase {

    @Override
    public String name() {
        return "Role-based authorization";
    }

    @Override
    public void execute(TestEnvironment environment) {

        ApiResponse user =
            environment.service().adminDashboard(
                "Bearer user-test-token"
            );

        ContractValidator.expectStatus(user, 403);

        ApiResponse admin =
            environment.service().adminDashboard(
                "Bearer admin-test-token"
            );

        ContractValidator.expectStatus(admin, 200);
    }
}

class DependencyOverrideTest implements TestCase {

    @Override
    public String name() {
        return "Dependency override and test repository";
    }

    @Override
    public void execute(TestEnvironment environment) {

        InMemoryItemRepository testRepository =
            new InMemoryItemRepository();

        environment.dependencies().overrideRepository(
            testRepository
        );

        if (!environment.dependencies().isOverridden()) {
            throw new TestFailureException(
                "Repository override failed"
            );
        }

        ApiResponse response =
            environment.service().createItem(
                "Bearer admin-test-token",
                "Keyboard",
                2500
            );

        ContractValidator.expectStatus(response, 201);

        if (testRepository.size() != 1) {
            throw new TestFailureException(
                "Test repository has unexpected item count"
            );
        }
    }
}

class ValidationTest implements TestCase {

    @Override
    public String name() {
        return "Input validation and invalid requests";
    }

    @Override
    public void execute(TestEnvironment environment) {

        InMemoryItemRepository repository =
            new InMemoryItemRepository();

        environment.dependencies().overrideRepository(
            repository
        );

        ApiResponse valid =
            environment.service().createItem(
                "Bearer admin-test-token",
                "Monitor",
                12000
            );

        ContractValidator.expectStatus(valid, 201);

        ApiResponse invalid =
            environment.service().createItem(
                "Bearer admin-test-token",
                "X",
                -100
            );

        ContractValidator.expectStatus(invalid, 422);

        if (repository.size() != 1) {
            throw new TestFailureException(
                "Invalid request changed repository state"
            );
        }
    }
}

class IsolationTest implements TestCase {

    @Override
    public String name() {
        return "Test environment isolation";
    }

    @Override
    public void execute(TestEnvironment environment) {

        InMemoryItemRepository first =
            new InMemoryItemRepository();

        InMemoryItemRepository second =
            new InMemoryItemRepository();

        first.save("Keyboard", 2500);

        if (first.size() != 1 || second.size() != 0) {
            throw new TestFailureException(
                "Independent repositories share state"
            );
        }

        environment.dependencies().overrideRepository(first);
        environment.dependencies().reset();

        if (environment.dependencies().isOverridden()) {
            throw new TestFailureException(
                "Dependency override was not reset"
            );
        }
    }
}
