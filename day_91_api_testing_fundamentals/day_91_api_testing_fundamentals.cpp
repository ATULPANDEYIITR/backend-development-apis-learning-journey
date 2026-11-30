#include <algorithm>
#include <functional>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

/*
 * API TESTING FUNDAMENTALS
 * C++17 endpoint simulation and testing framework.
 *
 * Compile:
 * g++ -std=c++17 -Wall -Wextra -pedantic api_testing.cpp -o api_testing
 *
 * Execute:
 * ./api_testing
 */

// ============================================================
// 1. DOMAIN MODELS
// ============================================================

enum class HttpMethod {
    GET,
    POST,
    DELETE,
    PATCH
};

struct User {
    int id;
    std::string name;
    std::string email;
};

struct ApiResponse {
    int status;
    std::string body;
};

class ValidationError : public std::runtime_error {
public:
    explicit ValidationError(const std::string& message)
        : std::runtime_error(message) {}
};

// ============================================================
// 2. TEST ASSERTION FRAMEWORK
// ============================================================

class TestFailure : public std::runtime_error {
public:
    explicit TestFailure(const std::string& message)
        : std::runtime_error(message) {}
};

void expectTrue(bool condition, const std::string& message) {
    if (!condition) {
        throw TestFailure(message);
    }
}

void expectEqual(
    int actual,
    int expected,
    const std::string& message
) {
    if (actual != expected) {
        throw TestFailure(
            message + " | Expected: " +
            std::to_string(expected) +
            ", Actual: " + std::to_string(actual)
        );
    }
}

void expectString(
    const std::string& actual,
    const std::string& expected,
    const std::string& message
) {
    if (actual != expected) {
        throw TestFailure(message);
    }
}

// ============================================================
// 3. REPOSITORY LAYER
// ============================================================

class UserRepository {
private:
    std::map<int, User> users;
    std::map<std::string, int> emailIndex;
    int nextId = 1;

public:
    User create(
        const std::string& name,
        const std::string& email
    ) {
        if (name.empty()) {
            throw ValidationError("Name cannot be empty");
        }

        if (email.find('@') == std::string::npos) {
            throw ValidationError("Invalid email");
        }

        if (emailIndex.count(email)) {
            throw ValidationError("Duplicate email");
        }

        User user{
            nextId++,
            name,
            email
        };

        users.emplace(user.id, user);
        emailIndex.emplace(email, user.id);

        return user;
    }

    const User* find(int id) const {
        auto iterator = users.find(id);

        if (iterator == users.end()) {
            return nullptr;
        }

        return &iterator->second;
    }

    std::vector<User> findAll() const {
        std::vector<User> result;

        for (const auto& entry : users) {
            result.push_back(entry.second);
        }

        return result;
    }

    bool remove(int id) {
        auto iterator = users.find(id);

        if (iterator == users.end()) {
            return false;
        }

        emailIndex.erase(iterator->second.email);
        users.erase(iterator);

        return true;
    }

    std::size_t size() const {
        return users.size();
    }
};

// ============================================================
// 4. SERVICE LAYER
// ============================================================

class UserService {
private:
    UserRepository& repository;

public:
    explicit UserService(UserRepository& repository)
        : repository(repository) {}

    User createUser(
        const std::string& name,
        const std::string& email
    ) {
        return repository.create(name, email);
    }

    const User* getUser(int id) const {
        return repository.find(id);
    }

    std::vector<User> listUsers() const {
        return repository.findAll();
    }

    bool deleteUser(int id) {
        return repository.remove(id);
    }
};

// ============================================================
// 5. API ENDPOINT SIMULATOR
// ============================================================

class UserAPI {
private:
    UserService& service;

public:
    explicit UserAPI(UserService& service)
        : service(service) {}

    ApiResponse handle(
        HttpMethod method,
        const std::string& path,
        const std::string& name = "",
        const std::string& email = ""
    ) {
        try {
            if (path == "/users" && method == HttpMethod::POST) {
                User user = service.createUser(name, email);

                return {
                    201,
                    "User created: " + std::to_string(user.id)
                };
            }

            if (path == "/users" && method == HttpMethod::GET) {
                return {
                    200,
                    "Users: " +
                    std::to_string(service.listUsers().size())
                };
            }

            const std::string prefix = "/users/";

            if (path.compare(0, prefix.size(), prefix) == 0) {
                const std::string idText = path.substr(prefix.size());

                if (idText.empty() ||
                    !std::all_of(
                        idText.begin(),
                        idText.end(),
                        [](unsigned char c) {
                            return c >= '0' && c <= '9';
                        }
                    )) {
                    return {400, "Invalid user ID"};
                }

                const int id = std::stoi(idText);

                if (method == HttpMethod::GET) {
                    const User* user = service.getUser(id);

                    if (!user) {
                        return {404, "User not found"};
                    }

                    return {200, "User: " + user->name};
                }

                if (method == HttpMethod::DELETE) {
                    if (!service.deleteUser(id)) {
                        return {404, "User not found"};
                    }

                    return {204, ""};
                }
            }

            return {405, "Method not supported"};

        } catch (const ValidationError& error) {
            return {400, error.what()};
        } catch (const std::exception&) {
            return {500, "Internal server error"};
        }
    }
};

// ============================================================
// 6. TEST RUNNER
// ============================================================

struct TestResult {
    std::string name;
    bool passed;
    std::string error;
};

class TestRunner {
private:
    std::vector<TestResult> results;

public:
    void run(
        const std::string& name,
        const std::function<void()>& test
    ) {
        try {
            test();

            results.push_back({
                name,
                true,
                ""
            });

            std::cout << "[PASS] " << name << '\n';

        } catch (const std::exception& error) {
            results.push_back({
                name,
                false,
                error.what()
            });

            std::cout << "[FAIL] " << name
                      << " | " << error.what() << '\n';
        }
    }

    bool report() const {
        const auto passed = std::count_if(
            results.begin(),
            results.end(),
            [](const TestResult& result) {
                return result.passed;
            }
        );

        std::cout << "\nTEST REPORT\n";
        std::cout << "===========\n";
        std::cout << "Total: " << results.size() << '\n';
        std::cout << "Passed: " << passed << '\n';
        std::cout << "Failed: "
                  << results.size() - passed << '\n';

        return passed == results.size();
    }
};

// ============================================================
// 7. UNIT TESTS
// ============================================================

void testUserCreation() {
    UserRepository repository;
    UserService service(repository);

    User user = service.createUser(
        "Atul",
        "atul@example.com"
    );

    expectEqual(user.id, 1, "First user ID");
    expectString(user.name, "Atul", "User name");
}

void testInvalidEmail() {
    UserRepository repository;
    UserService service(repository);

    bool rejected = false;

    try {
        service.createUser("Atul", "invalid");
    } catch (const ValidationError&) {
        rejected = true;
    }

    expectTrue(rejected, "Invalid email must be rejected");
}

void testDuplicateEmail() {
    UserRepository repository;
    UserService service(repository);

    service.createUser("Atul", "atul@example.com");

    bool rejected = false;

    try {
        service.createUser("Other", "atul@example.com");
    } catch (const ValidationError&) {
        rejected = true;
    }

    expectTrue(rejected, "Duplicate email must be rejected");
}

void testMissingUser() {
    UserRepository repository;
    UserService service(repository);

    expectTrue(
        service.getUser(999) == nullptr,
        "Missing user should return null"
    );
}

void testRepositoryDeletion() {
    UserRepository repository;
    UserService service(repository);

    User user = service.createUser(
        "Atul",
        "atul@example.com"
    );

    expectTrue(service.deleteUser(user.id), "Delete should succeed");
    expectTrue(service.getUser(user.id) == nullptr,
               "Deleted user should not exist");
}

// ============================================================
// 8. INTEGRATION TESTS
// ============================================================

void testCreateAndRetrieveEndpoint() {
    UserRepository repository;
    UserService service(repository);
    UserAPI api(service);

    ApiResponse created = api.handle(
        HttpMethod::POST,
        "/users",
        "Atul",
        "atul@example.com"
    );

    expectEqual(created.status, 201, "Create status");

    ApiResponse retrieved = api.handle(
        HttpMethod::GET,
        "/users/1"
    );

    expectEqual(retrieved.status, 200, "Retrieve status");
    expectString(retrieved.body, "User: Atul", "Retrieved user");
}

void testInvalidEndpointRequest() {
    UserRepository repository;
    UserService service(repository);
    UserAPI api(service);

    ApiResponse response = api.handle(
        HttpMethod::POST,
        "/users",
        "",
        "invalid"
    );

    expectEqual(response.status, 400, "Invalid request status");
}

void testMissingEndpointResource() {
    UserRepository repository;
    UserService service(repository);
    UserAPI api(service);

    ApiResponse response = api.handle(
        HttpMethod::GET,
        "/users/999"
    );

    expectEqual(response.status, 404, "Missing resource status");
}

void testUnsupportedEndpointMethod() {
    UserRepository repository;
    UserService service(repository);
    UserAPI api(service);

    ApiResponse response = api.handle(
        HttpMethod::PATCH,
        "/users"
    );

    expectEqual(response.status, 405, "Unsupported method status");
}

void testDeleteEndpoint() {
    UserRepository repository;
    UserService service(repository);
    UserAPI api(service);

    User user = service.createUser(
        "Atul",
        "atul@example.com"
    );

    ApiResponse deleted = api.handle(
        HttpMethod::DELETE,
        "/users/" + std::to_string(user.id)
    );

    expectEqual(deleted.status, 204, "Delete status");

    ApiResponse retrieved = api.handle(
        HttpMethod::GET,
        "/users/1"
    );

    expectEqual(retrieved.status, 404, "Deleted resource status");
}

// ============================================================
// 9. EXECUTION
// ============================================================

int main() {
    TestRunner runner;

    std::cout << "UNIT TESTS\n";
    std::cout << "==========\n";

    runner.run("User creation", testUserCreation);
    runner.run("Invalid email", testInvalidEmail);
    runner.run("Duplicate email", testDuplicateEmail);
    runner.run("Missing user", testMissingUser);
    runner.run("Repository deletion", testRepositoryDeletion);

    std::cout << "\nINTEGRATION TESTS\n";
    std::cout << "=================\n";

    runner.run(
        "Create and retrieve endpoint",
        testCreateAndRetrieveEndpoint
    );

    runner.run(
        "Invalid endpoint request",
        testInvalidEndpointRequest
    );

    runner.run(
        "Missing endpoint resource",
        testMissingEndpointResource
    );

    runner.run(
        "Unsupported endpoint method",
        testUnsupportedEndpointMethod
    );

    runner.run(
        "Delete endpoint",
        testDeleteEndpoint
    );

    return runner.report() ? 0 : 1;
}
