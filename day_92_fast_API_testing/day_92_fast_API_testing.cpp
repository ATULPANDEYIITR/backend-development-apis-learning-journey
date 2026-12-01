/*
 * FastAPI Testing: C++17 API Contract and Test Execution Engine
 *
 * Compile:
 *   g++ -std=c++17 -O2 -Wall -Wextra -pedantic fastapi_testing.cpp -o fastapi_testing
 *
 * Execute:
 *   ./fastapi_testing
 *
 * This standalone implementation models HTTP response validation,
 * authentication outcomes, authorization decisions, test cases,
 * and dependency-isolation behavior.
 *
 * It does not make network requests. The HTTP observations are
 * deterministic fixtures representing FastAPI endpoint behavior.
 */

#include <algorithm>
#include <chrono>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace std;

// ============================================================
// 1. DOMAIN TYPES
// ============================================================

enum class Role {
    USER,
    ADMIN
};

enum class TestStatus {
    PASSED,
    FAILED,
    SKIPPED
};

struct User {
    string username;
    Role role;
};

struct Item {
    int id;
    string name;
    double price;
};

struct HttpResponse {
    int status_code;
    string content_type;
    string body;
    map<string, string> headers;
};

struct TestResult {
    string name;
    TestStatus status;
    string message;
    double duration_ms;
};

// ============================================================
// 2. EXCEPTION TYPES
// ============================================================

class TestException : public runtime_error {
public:
    explicit TestException(const string& message)
        : runtime_error(message) {}
};

class ContractException : public TestException {
public:
    explicit ContractException(const string& message)
        : TestException(message) {}
};

// ============================================================
// 3. RESPONSE VALIDATION
// ============================================================

class ResponseValidator {
public:

    static void expectStatus(
        const HttpResponse& response,
        int expected
    ) {
        if (response.status_code != expected) {
            throw ContractException(
                "Expected HTTP " + to_string(expected) +
                ", received " + to_string(response.status_code)
            );
        }
    }

    static void expectJSON(const HttpResponse& response) {
        if (response.content_type.find("application/json")
            == string::npos) {
            throw ContractException(
                "Response is not JSON"
            );
        }
    }

    static void expectHeader(
        const HttpResponse& response,
        const string& name,
        const string& expected
    ) {
        auto it = response.headers.find(name);

        if (it == response.headers.end()) {
            throw ContractException(
                "Required response header is missing: " + name
            );
        }

        if (it->second != expected) {
            throw ContractException(
                "Unexpected response header: " + name
            );
        }
    }
};

// ============================================================
// 4. TEST AUTHENTICATION SERVICE
// ============================================================

class AuthenticationService {
private:
    map<string, User> token_registry;

public:

    AuthenticationService() {
        token_registry.emplace(
            "user-test-token",
            User{"test_user", Role::USER}
        );

        token_registry.emplace(
            "admin-test-token",
            User{"test_admin", Role::ADMIN}
        );
    }

    optional<User> authenticate(
        const string& authorization
    ) const {

        const string prefix = "Bearer ";

        if (authorization.compare(
            0,
            prefix.size(),
            prefix
        ) != 0) {
            return nullopt;
        }

        const string token = authorization.substr(
            prefix.size()
        );

        if (token.empty()) {
            return nullopt;
        }

        auto it = token_registry.find(token);

        if (it == token_registry.end()) {
            return nullopt;
        }

        return it->second;
    }

    bool authorized(
        const optional<User>& user,
        Role required_role
    ) const {

        if (!user.has_value()) {
            return false;
        }

        if (required_role == Role::USER) {
            return true;
        }

        return user->role == Role::ADMIN;
    }
};

// ============================================================
// 5. DEPENDENCY INJECTION SIMULATION
// ============================================================

class Repository {
private:
    vector<Item> items;
    int next_id = 1;

public:

    void add(const string& name, double price) {
        if (name.size() < 2 || name.size() > 100) {
            throw invalid_argument("Invalid item name");
        }

        if (price <= 0 || price > 1000000) {
            throw invalid_argument("Invalid item price");
        }

        items.push_back({
            next_id++,
            name,
            price
        });
    }

    const vector<Item>& getAll() const {
        return items;
    }

    size_t size() const {
        return items.size();
    }
};

class DependencyContainer {
private:
    Repository production_repository;
    Repository* active_repository;

public:

    DependencyContainer()
        : active_repository(&production_repository) {}

    void overrideRepository(Repository& replacement) {
        active_repository = &replacement;
    }

    void resetOverrides() {
        active_repository = &production_repository;
    }

    Repository& getRepository() {
        return *active_repository;
    }

    bool isOverridden() const {
        return active_repository != &production_repository;
    }
};

// ============================================================
// 6. FASTAPI BEHAVIOR SIMULATOR
// ============================================================

class FastAPIModel {
private:
    AuthenticationService authentication;
    DependencyContainer dependencies;

public:

    DependencyContainer& getDependencies() {
        return dependencies;
    }

    HttpResponse health() const {
        return {
            200,
            "application/json",
            R"({"status":"healthy"})",
            {}
        };
    }

    HttpResponse listItems(
        const string& authorization
    ) const {

        auto user = authentication.authenticate(
            authorization
        );

        if (!user.has_value()) {
            return {
                401,
                "application/json",
                R"({"detail":"Authentication required"})",
                {{"WWW-Authenticate", "Bearer"}}
            };
        }

        return {
            200,
            "application/json",
            R"({"items":[]})",
            {}
        };
    }

    HttpResponse adminDashboard(
        const string& authorization
    ) const {

        auto user = authentication.authenticate(
            authorization
        );

        if (!user.has_value()) {
            return {
                401,
                "application/json",
                R"({"detail":"Authentication required"})",
                {{"WWW-Authenticate", "Bearer"}}
            };
        }

        if (!authentication.authorized(user, Role::ADMIN)) {
            return {
                403,
                "application/json",
                R"({"detail":"Administrator access required"})",
                {}
            };
        }

        return {
            200,
            "application/json",
            R"({"message":"Administrator dashboard"})",
            {}
        };
    }

    HttpResponse createItem(
        const string& authorization,
        const string& name,
        double price
    ) {

        auto user = authentication.authenticate(
            authorization
        );

        if (!user.has_value()) {
            return {
                401,
                "application/json",
                R"({"detail":"Authentication required"})",
                {}
            };
        }

        if (!authentication.authorized(user, Role::ADMIN)) {
            return {
                403,
                "application/json",
                R"({"detail":"Administrator access required"})",
                {}
            };
        }

        try {
            dependencies.getRepository().add(name, price);

            return {
                201,
                "application/json",
                R"({"message":"Item created"})",
                {}
            };

        } catch (const invalid_argument&) {
            return {
                422,
                "application/json",
                R"({"detail":"Invalid item data"})",
                {}
            };
        }
    }
};

// ============================================================
// 7. TEST RUNNER
// ============================================================

class TestRunner {
private:
    vector<TestResult> results;

public:

    void run(
        const string& name,
        const function<void()>& test
    ) {
        const auto start = chrono::steady_clock::now();

        try {
            test();

            const auto end = chrono::steady_clock::now();

            double duration = chrono::duration<double, milli>(
                end - start
            ).count();

            results.push_back({
                name,
                TestStatus::PASSED,
                "",
                duration
            });

            cout << "[PASS] " << name << '\n';

        } catch (const exception& error) {

            const auto end = chrono::steady_clock::now();

            double duration = chrono::duration<double, milli>(
                end - start
            ).count();

            results.push_back({
                name,
                TestStatus::FAILED,
                error.what(),
                duration
            });

            cout << "[FAIL] " << name
                 << " : " << error.what() << '\n';
        }
    }

    void assertTrue(
        bool condition,
        const string& message
    ) const {
        if (!condition) {
            throw TestException(message);
        }
    }

    void report() const {
        int passed = 0;
        int failed = 0;

        cout << "\nTEST REPORT\n";
        cout << "----------------------------------------\n";

        for (const auto& result : results) {
            if (result.status == TestStatus::PASSED) {
                ++passed;
            } else if (result.status == TestStatus::FAILED) {
                ++failed;
            }

            cout << left << setw(38) << result.name
                 << right << fixed << setprecision(3)
                 << result.duration_ms << " ms\n";
        }

        cout << "----------------------------------------\n";
        cout << "Total:  " << results.size() << '\n';
        cout << "Passed: " << passed << '\n';
        cout << "Failed: " << failed << '\n';
    }

    bool successful() const {
        return all_of(
            results.begin(),
            results.end(),
            [](const TestResult& result) {
                return result.status != TestStatus::FAILED;
            }
        );
    }
};

// ============================================================
// 8. ASSERTION FUNCTIONS
// ============================================================

void expectStatus(
    const HttpResponse& response,
    int expected
) {
    ResponseValidator::expectStatus(response, expected);
}

void expectJSON(const HttpResponse& response) {
    ResponseValidator::expectJSON(response);
}

// ============================================================
// 9. APPLICATION TESTS
// ============================================================

void registerTests(
    TestRunner& runner,
    FastAPIModel& api
) {

    runner.run(
        "Health endpoint",
        [&]() {
            auto response = api.health();

            expectStatus(response, 200);
            expectJSON(response);
        }
    );

    runner.run(
        "Missing authentication",
        [&]() {
            auto response = api.listItems("");

            expectStatus(response, 401);

            ResponseValidator::expectHeader(
                response,
                "WWW-Authenticate",
                "Bearer"
            );
        }
    );

    runner.run(
        "Invalid authentication",
        [&]() {
            auto response = api.listItems(
                "Bearer invalid-token"
            );

            expectStatus(response, 401);
        }
    );

    runner.run(
        "Valid user authentication",
        [&]() {
            auto response = api.listItems(
                "Bearer user-test-token"
            );

            expectStatus(response, 200);
            expectJSON(response);
        }
    );

    runner.run(
        "Valid administrator authentication",
        [&]() {
            auto response = api.adminDashboard(
                "Bearer admin-test-token"
            );

            expectStatus(response, 200);
        }
    );

    runner.run(
        "Regular user denied admin access",
        [&]() {
            auto response = api.adminDashboard(
                "Bearer user-test-token"
            );

            expectStatus(response, 403);
        }
    );

    runner.run(
        "Regular user cannot create item",
        [&]() {
            auto response = api.createItem(
                "Bearer user-test-token",
                "Keyboard",
                2500
            );

            expectStatus(response, 403);
        }
    );

    runner.run(
        "Administrator creates valid item",
        [&]() {
            Repository test_repository;

            api.getDependencies().overrideRepository(
                test_repository
            );

            auto response = api.createItem(
                "Bearer admin-test-token",
                "Keyboard",
                2500
            );

            expectStatus(response, 201);

            if (test_repository.size() != 1) {
                throw TestException(
                    "Expected exactly one created item"
                );
            }

            api.getDependencies().resetOverrides();
        }
    );

    runner.run(
        "Invalid item price is rejected",
        [&]() {
            Repository test_repository;

            api.getDependencies().overrideRepository(
                test_repository
            );

            auto response = api.createItem(
                "Bearer admin-test-token",
                "Keyboard",
                -500
            );

            expectStatus(response, 422);

            if (test_repository.size() != 0) {
                throw TestException(
                    "Invalid item was persisted"
                );
            }

            api.getDependencies().resetOverrides();
        }
    );

    runner.run(
        "Empty test repository is isolated",
        [&]() {
            Repository first;
            Repository second;

            first.add("Keyboard", 2500);

            if (first.size() != 1 || second.size() != 0) {
                throw TestException(
                    "Repository isolation failed"
                );
            }
        }
    );

    runner.run(
        "Dependency override can be reset",
        [&]() {
            Repository replacement;

            api.getDependencies().overrideRepository(
                replacement
            );

            if (!api.getDependencies().isOverridden()) {
                throw TestException(
                    "Dependency override was not activated"
                );
            }

            api.getDependencies().resetOverrides();

            if (api.getDependencies().isOverridden()) {
                throw TestException(
                    "Dependency override was not cleared"
                );
            }
        }
    );
}

// ============================================================
// 10. MAIN
// ============================================================

int main() {
    cout << "FASTAPI TESTING ENGINE\n";
    cout << "C++17 Contract and Dependency Testing\n";
    cout << "========================================\n\n";

    FastAPIModel api;
    TestRunner runner;

    registerTests(runner, api);

    runner.report();

    return runner.successful() ? 0 : 1;
}
