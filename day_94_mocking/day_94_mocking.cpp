#include <algorithm>
#include <chrono>
#include <cmath>
#include <functional>
#include <iostream>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace std;

// ---------------------------------------------------------
// Domain definitions
// ---------------------------------------------------------

enum class ApiStatus {
    Success,
    Failure,
    Timeout,
    RateLimited
};

enum class Environment {
    Production,
    Testing
};

struct ApiResponse {
    ApiStatus status;
    int statusCode;
    string transactionId;
    string message;
};

struct PaymentRequest {
    string customerId;
    double amount;
};

struct RecordedCall {
    string operation;
    PaymentRequest request;
    size_t sequence;
};

class ApiException : public runtime_error {
public:
    explicit ApiException(const string& message)
        : runtime_error(message) {}
};

class ValidationException : public invalid_argument {
public:
    explicit ValidationException(const string& message)
        : invalid_argument(message) {}
};

// ---------------------------------------------------------
// Gateway abstraction
// ---------------------------------------------------------

class IPaymentGateway {
public:
    virtual ~IPaymentGateway() = default;

    virtual ApiResponse charge(
        const PaymentRequest& request
    ) = 0;
};

// ---------------------------------------------------------
// Production gateway boundary
// ---------------------------------------------------------

class ProductionGateway : public IPaymentGateway {

private:
    string endpoint;
    string apiKey;

public:
    ProductionGateway(
        string endpoint,
        string apiKey
    ) : endpoint(move(endpoint)), apiKey(move(apiKey)) {

        if (this->endpoint.rfind("https://", 0) != 0) {
            throw ValidationException("HTTPS is required");
        }

        if (this->apiKey.empty()) {
            throw ValidationException("API key is required");
        }
    }

    ApiResponse charge(
        const PaymentRequest&
    ) override {

        throw ApiException(
            "Production HTTP transport is not configured"
        );
    }
};

// ---------------------------------------------------------
// Stub implementation
// ---------------------------------------------------------

class PaymentStub : public IPaymentGateway {

private:
    ApiResponse response;

public:
    explicit PaymentStub(ApiResponse response)
        : response(move(response)) {}

    ApiResponse charge(
        const PaymentRequest&
    ) override {
        return response;
    }
};

// ---------------------------------------------------------
// Mock implementation
// ---------------------------------------------------------

class PaymentMock : public IPaymentGateway {

private:
    vector<ApiResponse> responses;
    vector<RecordedCall> calls;

public:
    explicit PaymentMock(vector<ApiResponse> responses)
        : responses(move(responses)) {

        if (this->responses.empty()) {
            throw ValidationException(
                "Mock requires at least one response"
            );
        }
    }

    ApiResponse charge(
        const PaymentRequest& request
    ) override {

        calls.push_back({
            "charge",
            request,
            calls.size() + 1
        });

        size_t index = min(
            calls.size() - 1,
            responses.size() - 1
        );

        return responses[index];
    }

    size_t callCount() const {
        return calls.size();
    }

    const vector<RecordedCall>& getCalls() const {
        return calls;
    }

    bool wasCalledWith(
        const string& customerId,
        double amount
    ) const {

        return any_of(
            calls.begin(),
            calls.end(),
            [&](const RecordedCall& call) {
                return call.request.customerId == customerId
                    && abs(call.request.amount - amount) < 0.000001;
            }
        );
    }
};

// ---------------------------------------------------------
// Payment service
// ---------------------------------------------------------

class PaymentService {

private:
    shared_ptr<IPaymentGateway> gateway;
    double maximumAmount;

public:
    explicit PaymentService(
        shared_ptr<IPaymentGateway> gateway,
        double maximumAmount = 100000.0
    ) : gateway(move(gateway)),
        maximumAmount(maximumAmount) {

        if (!this->gateway) {
            throw ValidationException("Gateway is required");
        }

        if (!isfinite(maximumAmount) || maximumAmount <= 0) {
            throw ValidationException("Invalid payment limit");
        }
    }

    string process(const PaymentRequest& request) const {

        if (request.customerId.empty()) {
            throw ValidationException("Customer ID is required");
        }

        if (
            !isfinite(request.amount) ||
            request.amount <= 0 ||
            request.amount > maximumAmount
        ) {
            throw ValidationException("Invalid payment amount");
        }

        ApiResponse response = gateway->charge(request);

        if (response.status == ApiStatus::Timeout) {
            throw ApiException("Payment gateway timeout");
        }

        if (response.status != ApiStatus::Success) {
            throw ApiException(
                "Payment rejected: " + response.message
            );
        }

        if (response.transactionId.empty()) {
            throw ApiException("Missing transaction identifier");
        }

        return response.transactionId;
    }
};

// ---------------------------------------------------------
// Patch mechanism using scoped RAII
// ---------------------------------------------------------

class ScopedPatch {

private:
    function<ApiResponse(const PaymentRequest&)> original;
    function<ApiResponse(const PaymentRequest&)>& target;

public:
    ScopedPatch(
        function<ApiResponse(const PaymentRequest&)>& target,
        function<ApiResponse(const PaymentRequest&)> replacement
    ) : original(target), target(target) {

        if (!replacement) {
            throw ValidationException("Invalid replacement");
        }

        target = move(replacement);
    }

    ScopedPatch(const ScopedPatch&) = delete;
    ScopedPatch& operator=(const ScopedPatch&) = delete;

    ~ScopedPatch() {
        target = move(original);
    }
};

// ---------------------------------------------------------
// Deterministic assertions
// ---------------------------------------------------------

void require(
    bool condition,
    const string& message
) {
    if (!condition) {
        throw runtime_error("Assertion failed: " + message);
    }
}

// ---------------------------------------------------------
// Test scenarios
// ---------------------------------------------------------

void testStub() {

    auto stub = make_shared<PaymentStub>(
        ApiResponse{
            ApiStatus::Success,
            200,
            "STUB-001",
            "Approved"
        }
    );

    PaymentService service(stub);

    string result = service.process({"C101", 500});

    require(result == "STUB-001", "Stub response");
}

void testMock() {

    auto mock = make_shared<PaymentMock>(
        vector<ApiResponse>{
            {
                ApiStatus::Success,
                200,
                "MOCK-001",
                "Approved"
            }
        }
    );

    PaymentService service(mock);

    service.process({"C102", 750});

    require(mock->callCount() == 1, "Mock call count");

    require(
        mock->wasCalledWith("C102", 750),
        "Mock arguments"
    );
}

void testFailure() {

    auto stub = make_shared<PaymentStub>(
        ApiResponse{
            ApiStatus::Failure,
            503,
            "",
            "Service unavailable"
        }
    );

    PaymentService service(stub);

    bool failed = false;

    try {
        service.process({"C103", 100});
    } catch (const ApiException&) {
        failed = true;
    }

    require(failed, "Provider failure must propagate");
}

void testValidation() {

    auto stub = make_shared<PaymentStub>(
        ApiResponse{
            ApiStatus::Success,
            200,
            "TX-001",
            "Approved"
        }
    );

    PaymentService service(stub);

    bool rejected = false;

    try {
        service.process({"C104", -10});
    } catch (const ValidationException&) {
        rejected = true;
    }

    require(rejected, "Negative amount must be rejected");
}

void testTimeout() {

    auto stub = make_shared<PaymentStub>(
        ApiResponse{
            ApiStatus::Timeout,
            504,
            "",
            "Timeout"
        }
    );

    PaymentService service(stub);

    bool rejected = false;

    try {
        service.process({"C105", 100});
    } catch (const ApiException&) {
        rejected = true;
    }

    require(rejected, "Timeout must be detected");
}

void testPatch() {

    function<ApiResponse(const PaymentRequest&)> operation =
        [](const PaymentRequest&) {
            return ApiResponse{
                ApiStatus::Failure,
                503,
                "",
                "Original implementation"
            };
        };

    ApiResponse patched;

    {
        ScopedPatch patch(
            operation,
            [](const PaymentRequest&) {
                return ApiResponse{
                    ApiStatus::Success,
                    200,
                    "PATCH-001",
                    "Patched implementation"
                };
            }
        );

        patched = operation({"C106", 200});

        require(
            patched.transactionId == "PATCH-001",
            "Patched response"
        );
    }

    ApiResponse restored = operation({"C106", 200});

    require(
        restored.status == ApiStatus::Failure,
        "Original behavior restored"
    );
}

void testRetry() {

    auto mock = make_shared<PaymentMock>(
        vector<ApiResponse>{
            {
                ApiStatus::Timeout,
                504,
                "",
                "Temporary timeout"
            },
            {
                ApiStatus::Success,
                200,
                "RETRY-001",
                "Approved"
            }
        }
    );

    PaymentService service(mock);

    bool completed = false;

    for (int attempt = 0; attempt < 2; ++attempt) {

        try {
            string result = service.process({"C107", 900});

            require(result == "RETRY-001", "Retry result");
            completed = true;
            break;

        } catch (const ApiException&) {
            if (attempt == 1) {
                throw;
            }
        }
    }

    require(completed, "Retry should succeed");
    require(mock->callCount() == 2, "Two attempts recorded");
}

// ---------------------------------------------------------
// Main
// ---------------------------------------------------------

int main() {

    try {

        cout << "MOCKING AND API SIMULATION\n";
        cout << "==========================\n\n";

        vector<pair<string, function<void()>>> tests = {
            {"Stub response", testStub},
            {"Mock interaction", testMock},
            {"Provider failure", testFailure},
            {"Input validation", testValidation},
            {"Timeout handling", testTimeout},
            {"Scoped patch restoration", testPatch},
            {"Retry simulation", testRetry}
        };

        int passed = 0;

        for (const auto& test : tests) {

            test.second();

            cout << "[PASS] " << test.first << '\n';
            ++passed;
        }

        cout << "\nTests passed: " << passed
             << "/" << tests.size() << '\n';

        // Inspect recorded interactions.
        auto gateway = make_shared<PaymentMock>(
            vector<ApiResponse>{
                {
                    ApiStatus::Success,
                    200,
                    "TX-REPORT-001",
                    "Approved"
                }
            }
        );

        PaymentService service(gateway);
        service.process({"CUSTOMER-001", 1500});

        cout << "\nRecorded calls:\n";

        for (const auto& call : gateway->getCalls()) {

            cout << call.sequence
                 << " | " << call.operation
                 << " | " << call.request.customerId
                 << " | " << call.request.amount
                 << '\n';
        }

    } catch (const exception& error) {

        cerr << "Execution error: "
             << error.what() << '\n';

        return 1;
    }

    return 0;
}
