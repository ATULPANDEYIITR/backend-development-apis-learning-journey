import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.regex.Pattern;

/*
 * API TESTING FUNDAMENTALS
 * Enterprise-oriented API testing implementation.
 *
 * Compile:
 * javac --add-modules jdk.httpserver ApiTestingFundamentals.java
 *
 * Run:
 * java --add-modules jdk.httpserver ApiTestingFundamentals
 */

public class ApiTestingFundamentals {

    // ========================================================
    // 1. DOMAIN MODEL
    // ========================================================

    record User(
        String id,
        String name,
        String email
    ) {}

    record ApiResponse(
        int status,
        String body
    ) {}

    enum TestCategory {
        UNIT,
        INTEGRATION,
        ENDPOINT
    }

    static class ValidationException extends RuntimeException {
        ValidationException(String message) {
            super(message);
        }
    }

    // ========================================================
    // 2. REPOSITORY
    // ========================================================

    interface UserRepository {
        User save(User user);

        Optional<User> findById(String id);

        List<User> findAll();

        boolean delete(String id);
    }

    static class InMemoryUserRepository
            implements UserRepository {

        private final Map<String, User> users =
            new ConcurrentHashMap<>();

        private final Map<String, String> emailIndex =
            new ConcurrentHashMap<>();

        @Override
        public synchronized User save(User user) {
            String existing = emailIndex.get(user.email());

            if (existing != null &&
                !existing.equals(user.id())) {
                throw new ValidationException(
                    "Email already exists"
                );
            }

            users.put(user.id(), user);
            emailIndex.put(user.email(), user.id());

            return user;
        }

        @Override
        public Optional<User> findById(String id) {
            return Optional.ofNullable(users.get(id));
        }

        @Override
        public List<User> findAll() {
            return List.copyOf(users.values());
        }

        @Override
        public synchronized boolean delete(String id) {
            User user = users.remove(id);

            if (user == null) {
                return false;
            }

            emailIndex.remove(user.email(), id);
            return true;
        }
    }

    // ========================================================
    // 3. BUSINESS SERVICE
    // ========================================================

    static class UserService {

        private static final Pattern EMAIL_PATTERN =
            Pattern.compile("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$");

        private final UserRepository repository;

        UserService(UserRepository repository) {
            this.repository = repository;
        }

        User create(String name, String email) {
            if (name == null || email == null) {
                throw new ValidationException(
                    "Name and email are required"
                );
            }

            String normalizedName = name.trim();
            String normalizedEmail = email.trim().toLowerCase();

            if (normalizedName.isEmpty()) {
                throw new ValidationException(
                    "Name cannot be empty"
                );
            }

            if (!EMAIL_PATTERN.matcher(normalizedEmail).matches()) {
                throw new ValidationException("Invalid email");
            }

            User user = new User(
                UUID.randomUUID().toString(),
                normalizedName,
                normalizedEmail
            );

            return repository.save(user);
        }

        Optional<User> find(String id) {
            return repository.findById(id);
        }

        List<User> findAll() {
            return repository.findAll();
        }

        boolean delete(String id) {
            return repository.delete(id);
        }
    }

    // ========================================================
    // 4. APPLICATION CONTROLLER
    // ========================================================

    static class UserController {

        private final UserService service;

        UserController(UserService service) {
            this.service = service;
        }

        ApiResponse handle(
            String method,
            String path,
            String body
        ) {
            try {
                if (path.equals("/users") &&
                    method.equals("POST")) {

                    String name = extractJsonString(body, "name");
                    String email = extractJsonString(body, "email");

                    User user = service.create(name, email);

                    return new ApiResponse(
                        201,
                        "{\"id\":\"" + escape(user.id()) +
                        "\",\"name\":\"" + escape(user.name()) +
                        "\",\"email\":\"" + escape(user.email()) +
                        "\"}"
                    );
                }

                if (path.equals("/users") &&
                    method.equals("GET")) {

                    StringBuilder result =
                        new StringBuilder("{\"users\":[");

                    List<User> users = service.findAll();

                    for (int i = 0; i < users.size(); i++) {
                        User user = users.get(i);

                        if (i > 0) {
                            result.append(",");
                        }

                        result.append("{\"id\":\"")
                            .append(escape(user.id()))
                            .append("\",\"name\":\"")
                            .append(escape(user.name()))
                            .append("\",\"email\":\"")
                            .append(escape(user.email()))
                            .append("\"}");
                    }

                    result.append("]}");

                    return new ApiResponse(200, result.toString());
                }

                if (path.startsWith("/users/")) {
                    String id = path.substring("/users/".length());

                    if (id.isBlank() || id.contains("/")) {
                        return new ApiResponse(
                            400,
                            "{\"error\":\"Invalid user ID\"}"
                        );
                    }

                    if (method.equals("GET")) {
                        Optional<User> user = service.find(id);

                        return user
                            .map(value -> new ApiResponse(
                                200,
                                "{\"id\":\"" + escape(value.id()) +
                                "\",\"name\":\"" + escape(value.name()) +
                                "\",\"email\":\"" + escape(value.email()) +
                                "\"}"
                            ))
                            .orElseGet(() -> new ApiResponse(
                                404,
                                "{\"error\":\"User not found\"}"
                            ));
                    }

                    if (method.equals("DELETE")) {
                        boolean deleted = service.delete(id);

                        return deleted
                            ? new ApiResponse(204, "")
                            : new ApiResponse(
                                404,
                                "{\"error\":\"User not found\"}"
                            );
                    }
                }

                return new ApiResponse(
                    405,
                    "{\"error\":\"Method not supported\"}"
                );

            } catch (ValidationException exception) {
                return new ApiResponse(
                    400,
                    "{\"error\":\"" + escape(exception.getMessage()) +
                    "\"}"
                );
            } catch (IllegalArgumentException exception) {
                return new ApiResponse(
                    400,
                    "{\"error\":\"Invalid request body\"}"
                );
            } catch (Exception exception) {
                return new ApiResponse(
                    500,
                    "{\"error\":\"Internal server error\"}"
                );
            }
        }

        private static String extractJsonString(
            String json,
            String key
        ) {
            if (json == null) {
                throw new IllegalArgumentException();
            }

            Pattern pattern = Pattern.compile(
                "\"" + Pattern.quote(key) +
                "\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\""
            );

            var matcher = pattern.matcher(json);

            if (!matcher.find()) {
                throw new IllegalArgumentException();
            }

            return matcher.group(1)
                .replace("\\\"", "\"")
                .replace("\\\\", "\\");
        }

        private static String escape(String value) {
            return value
                .replace("\\", "\\\\")
                .replace("\"", "\\\"")
                .replace("\n", "\\n")
                .replace("\r", "\\r");
        }
    }

    // ========================================================
    // 5. HTTP SERVER ADAPTER
    // ========================================================

    static class ApiServer implements AutoCloseable {

        private final HttpServer server;

        ApiServer(UserController controller) throws IOException {
            server = HttpServer.create(
                new InetSocketAddress("127.0.0.1", 0),
                0
            );

            server.createContext("/users", exchange -> {
                handleExchange(exchange, controller);
            });

            server.setExecutor(
                Executors.newFixedThreadPool(4)
            );
        }

        void start() {
            server.start();
        }

        int port() {
            return server.getAddress().getPort();
        }

        private void handleExchange(
            HttpExchange exchange,
            UserController controller
        ) throws IOException {

            try {
                byte[] bytes;

                try (InputStream input = exchange.getRequestBody()) {
                    bytes = input.readNBytes(1_000_001);
                }

                if (bytes.length > 1_000_000) {
                    send(exchange, 413,
                        "{\"error\":\"Request too large\"}");
                    return;
                }

                String body = new String(
                    bytes,
                    StandardCharsets.UTF_8
                );

                ApiResponse response = controller.handle(
                    exchange.getRequestMethod(),
                    exchange.getRequestURI().getPath(),
                    body
                );

                send(
                    exchange,
                    response.status(),
                    response.body()
                );

            } finally {
                exchange.close();
            }
        }

        private void send(
            HttpExchange exchange,
            int status,
            String body
        ) throws IOException {

            exchange.getResponseHeaders().set(
                "Content-Type",
                "application/json; charset=UTF-8"
            );

            exchange.getResponseHeaders().set(
                "Cache-Control",
                "no-store"
            );

            byte[] response = body.getBytes(
                StandardCharsets.UTF_8
            );

            if (status == 204) {
                exchange.sendResponseHeaders(status, -1);
            } else {
                exchange.sendResponseHeaders(
                    status,
                    response.length
                );

                try (OutputStream output =
                         exchange.getResponseBody()) {
                    output.write(response);
                }
            }
        }

        @Override
        public void close() {
            server.stop(0);
        }
    }

    // ========================================================
    // 6. TEST FRAMEWORK
    // ========================================================

    @FunctionalInterface
    interface TestCase {
        void execute() throws Exception;
    }

    record TestResult(
        String name,
        TestCategory category,
        boolean passed,
        String error
    ) {}

    static class TestRunner {

        private final List<TestResult> results =
            new ArrayList<>();

        void run(
            String name,
            TestCategory category,
            TestCase test
        ) {
            try {
                test.execute();

                results.add(new TestResult(
                    name,
                    category,
                    true,
                    ""
                ));

                System.out.println("[PASS] " + name);

            } catch (Exception exception) {
                results.add(new TestResult(
                    name,
                    category,
                    false,
                    exception.getMessage()
                ));

                System.out.println(
                    "[FAIL] " + name +
                    " : " + exception.getMessage()
                );
            }
        }

        void assertEquals(
            Object actual,
            Object expected
        ) {
            if (!java.util.Objects.equals(actual, expected)) {
                throw new AssertionError(
                    "Expected " + expected + " but got " + actual
                );
            }
        }

        void assertTrue(boolean condition) {
            if (!condition) {
                throw new AssertionError("Condition was false");
            }
        }

        void assertThrows(
            Class<? extends Throwable> expected,
            TestCase action
        ) {
            try {
                action.execute();
            } catch (Throwable exception) {
                if (expected.isInstance(exception)) {
                    return;
                }

                throw new AssertionError(
                    "Unexpected exception: " + exception
                );
            }

            throw new AssertionError(
                "Expected exception: " + expected.getSimpleName()
            );
        }

        boolean report() {
            long passed = results.stream()
                .filter(TestResult::passed)
                .count();

            System.out.println("\nTEST REPORT");
            System.out.println("Total: " + results.size());
            System.out.println("Passed: " + passed);
            System.out.println("Failed: " +
                (results.size() - passed));

            for (TestCategory category : TestCategory.values()) {
                long count = results.stream()
                    .filter(result ->
                        result.category() == category &&
                        result.passed()
                    )
                    .count();

                System.out.println(
                    category + " passed: " + count
                );
            }

            return passed == results.size();
        }
    }

    // ========================================================
    // 7. UNIT TESTS
    // ========================================================

    static void registerUnitTests(TestRunner runner) {

        runner.run(
            "Create valid user",
            TestCategory.UNIT,
            () -> {
                UserService service = new UserService(
                    new InMemoryUserRepository()
                );

                User user = service.create(
                    "Atul",
                    "ATUL@example.com"
                );

                runner.assertEquals(
                    user.email(),
                    "atul@example.com"
                );
            }
        );

        runner.run(
            "Reject empty name",
            TestCategory.UNIT,
            () -> {
                UserService service = new UserService(
                    new InMemoryUserRepository()
                );

                runner.assertThrows(
                    ValidationException.class,
                    () -> service.create(
                        " ",
                        "atul@example.com"
                    )
                );
            }
        );

        runner.run(
            "Reject duplicate email",
            TestCategory.UNIT,
            () -> {
                UserService service = new UserService(
                    new InMemoryUserRepository()
                );

                service.create("Atul", "atul@example.com");

                runner.assertThrows(
                    ValidationException.class,
                    () -> service.create(
                        "Other",
                        "atul@example.com"
                    )
                );
            }
        );

        runner.run(
            "Delete user",
            TestCategory.UNIT,
            () -> {
                UserService service = new UserService(
                    new InMemoryUserRepository()
                );

                User user = service.create(
                    "Atul",
                    "atul@example.com"
                );

                runner.assertTrue(service.delete(user.id()));
                runner.assertTrue(service.find(user.id()).isEmpty());
            }
        );
    }

    // ========================================================
    // 8. INTEGRATION TESTS
    // ========================================================

    static void registerIntegrationTests(TestRunner runner) {

        runner.run(
            "Controller create and retrieve",
            TestCategory.INTEGRATION,
            () -> {
                UserController controller = new UserController(
                    new UserService(new InMemoryUserRepository())
                );

                ApiResponse created = controller.handle(
                    "POST",
                    "/users",
                    "{\"name\":\"Atul\",\"email\":\"atul@example.com\"}"
                );

                runner.assertEquals(created.status(), 201);
                runner.assertTrue(created.body().contains("atul@example.com"));
            }
        );

        runner.run(
            "Controller rejects malformed request",
            TestCategory.INTEGRATION,
            () -> {
                UserController controller = new UserController(
                    new UserService(new InMemoryUserRepository())
                );

                ApiResponse response = controller.handle(
                    "POST",
                    "/users",
                    "{}"
                );

                runner.assertEquals(response.status(), 400);
            }
        );

        runner.run(
            "Controller returns missing resource",
            TestCategory.INTEGRATION,
            () -> {
                UserController controller = new UserController(
                    new UserService(new InMemoryUserRepository())
                );

                ApiResponse response = controller.handle(
                    "GET",
                    "/users/missing",
                    ""
                );

                runner.assertEquals(response.status(), 404);
            }
        );
    }

    // ========================================================
    // 9. LIVE ENDPOINT TESTS
    // ========================================================

    static HttpResponse<String> sendRequest(
        HttpClient client,
        URI uri,
        String method,
        String body
    ) throws Exception {

        HttpRequest.Builder builder = HttpRequest.newBuilder(uri)
            .timeout(Duration.ofSeconds(3))
            .header("Content-Type", "application/json");

        if (method.equals("GET")) {
            builder.GET();
        } else if (method.equals("DELETE")) {
            builder.DELETE();
        } else {
            builder.method(
                method,
                HttpRequest.BodyPublishers.ofString(
                    body == null ? "" : body
                )
            );
        }

        return client.send(
            builder.build(),
            HttpResponse.BodyHandlers.ofString()
        );
    }

    static void registerEndpointTests(
        TestRunner runner,
        int port
    ) {

        HttpClient client = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(3))
            .build();

        String base = "http://127.0.0.1:" + port;

        runner.run(
            "POST /users returns 201",
            TestCategory.ENDPOINT,
            () -> {
                HttpResponse<String> response = sendRequest(
                    client,
                    URI.create(base + "/users"),
                    "POST",
                    "{\"name\":\"Endpoint User\",\"email\":\"endpoint@example.com\"}"
                );

                runner.assertEquals(
                    response.statusCode(),
                    201
                );

                runner.assertTrue(
                    response.body().contains("endpoint@example.com")
                );
            }
        );

        runner.run(
            "GET /users returns 200",
            TestCategory.ENDPOINT,
            () -> {
                HttpResponse<String> response = sendRequest(
                    client,
                    URI.create(base + "/users"),
                    "GET",
                    null
                );

                runner.assertEquals(
                    response.statusCode(),
                    200
                );
            }
        );

        runner.run(
            "Invalid POST returns 400",
            TestCategory.ENDPOINT,
            () -> {
                HttpResponse<String> response = sendRequest(
                    client,
                    URI.create(base + "/users"),
                    "POST",
                    "{\"name\":\"\",\"email\":\"invalid\"}"
                );

                runner.assertEquals(
                    response.statusCode(),
                    400
                );
            }
        );

        runner.run(
            "Missing user returns 404",
            TestCategory.ENDPOINT,
            () -> {
                HttpResponse<String> response = sendRequest(
                    client,
                    URI.create(base + "/users/unknown"),
                    "GET",
                    null
                );

                runner.assertEquals(
                    response.statusCode(),
                    404
                );
            }
        );
    }

    // ========================================================
    // 10. APPLICATION ENTRY POINT
    // ========================================================

    public static void main(String[] args) throws Exception {

        TestRunner runner = new TestRunner();

        registerUnitTests(runner);
        registerIntegrationTests(runner);

        UserController controller = new UserController(
            new UserService(new InMemoryUserRepository())
        );

        try (ApiServer server = new ApiServer(controller)) {
            server.start();

            registerEndpointTests(runner, server.port());

            boolean success = runner.report();

            if (!success) {
                System.exit(1);
            }
        }
    }
}
