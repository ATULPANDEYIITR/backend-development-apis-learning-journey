#include <algorithm>
#include <cctype>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using namespace std;

// ============================================================
// 1. Domain types
// ============================================================

enum class ReviewState {
    Approved,
    ChangesRequested,
    Commented
};

enum class CheckState {
    Pending,
    Passed,
    Failed
};

enum class ChangeType {
    Compatible,
    Breaking
};

struct Field {
    string name;
    string type;
    bool required = true;
    bool nullable = false;
    set<string> allowedValues;
};

struct Contract {
    string id;
    string consumer;
    string provider;
    string endpoint;
    string method;
    string version;
    vector<Field> requestFields;
    vector<Field> responseFields;
    int expectedStatus = 200;
};

struct Review {
    string reviewer;
    ReviewState state;
    bool dismissed = false;
};

struct StatusCheck {
    string name;
    CheckState state;
};

struct CompatibilityResult {
    ChangeType classification;
    vector<string> reasons;
};

struct EligibilityResult {
    bool eligible;
    vector<string> failures;
};

// ============================================================
// 2. Validation utilities
// ============================================================

bool validIdentifier(const string& value) {
    if (value.empty()) return false;

    if (!(isalpha(static_cast<unsigned char>(value[0])) ||
          value[0] == '_')) {
        return false;
    }

    return all_of(value.begin(), value.end(), [](unsigned char c) {
        return isalnum(c) || c == '_';
    });
}

bool validVersion(const string& version) {
    size_t first = version.find('.');
    size_t second = version.find('.', first == string::npos ? first : first + 1);

    if (first == string::npos || second == string::npos) {
        return false;
    }

    if (version.find('.', second + 1) != string::npos) {
        return false;
    }

    string parts[] = {
        version.substr(0, first),
        version.substr(first + 1, second - first - 1),
        version.substr(second + 1)
    };

    for (const auto& part : parts) {
        if (part.empty()) return false;

        if (!all_of(part.begin(), part.end(), [](unsigned char c) {
            return isdigit(c);
        })) {
            return false;
        }
    }

    return true;
}

void validateFields(const vector<Field>& fields) {
    unordered_set<string> names;

    for (const auto& field : fields) {
        if (!validIdentifier(field.name)) {
            throw invalid_argument("Invalid field name: " + field.name);
        }

        if (!names.insert(field.name).second) {
            throw invalid_argument("Duplicate field: " + field.name);
        }

        static const set<string> types = {
            "string", "integer", "number",
            "boolean", "object", "array"
        };

        if (!types.count(field.type)) {
            throw invalid_argument("Unsupported field type.");
        }

        if (!field.allowedValues.empty() && field.type != "string") {
            throw invalid_argument("Enums require string fields.");
        }
    }
}

// ============================================================
// 3. Contract registry
// ============================================================

class ContractRegistry {
private:
    unordered_map<string, Contract> contracts;

public:
    void registerContract(const Contract& contract) {
        if (contract.id.empty() ||
            contract.consumer.empty() ||
            contract.provider.empty()) {
            throw invalid_argument("Incomplete contract identity.");
        }

        if (contract.endpoint.empty() ||
            contract.endpoint.front() != '/') {
            throw invalid_argument("Invalid endpoint.");
        }

        static const set<string> methods = {
            "GET", "POST", "PUT", "PATCH", "DELETE"
        };

        if (!methods.count(contract.method)) {
            throw invalid_argument("Unsupported HTTP method.");
        }

        if (!validVersion(contract.version)) {
            throw invalid_argument("Invalid contract version.");
        }

        if (contract.expectedStatus < 100 ||
            contract.expectedStatus > 599) {
            throw invalid_argument("Invalid HTTP status.");
        }

        validateFields(contract.requestFields);
        validateFields(contract.responseFields);

        if (contracts.count(contract.id)) {
            throw invalid_argument("Duplicate contract identifier.");
        }

        contracts.emplace(contract.id, contract);
    }

    const Contract& get(const string& id) const {
        auto it = contracts.find(id);

        if (it == contracts.end()) {
            throw out_of_range("Contract not found.");
        }

        return it->second;
    }

    vector<Contract> contractsForProvider(
        const string& provider
    ) const {
        vector<Contract> result;

        for (const auto& entry : contracts) {
            if (entry.second.provider == provider) {
                result.push_back(entry.second);
            }
        }

        return result;
    }

    size_t size() const {
        return contracts.size();
    }
};

// ============================================================
// 4. Simplified typed API values
// ============================================================

struct Value {
    string type;
    string data;
};

using Payload = map<string, Value>;

bool validatePayload(
    const Payload& payload,
    const vector<Field>& fields,
    vector<string>& errors,
    const string& context
) {
    bool valid = true;

    for (const auto& field : fields) {
        auto it = payload.find(field.name);

        if (it == payload.end()) {
            if (field.required) {
                errors.push_back(
                    context + ": missing field " + field.name
                );
                valid = false;
            }
            continue;
        }

        const Value& value = it->second;

        if (value.type == "null") {
            if (!field.nullable) {
                errors.push_back(
                    context + ": null not allowed for " + field.name
                );
                valid = false;
            }
            continue;
        }

        if (value.type != field.type) {
            errors.push_back(
                context + ": incorrect type for " + field.name
            );
            valid = false;
            continue;
        }

        if (!field.allowedValues.empty() &&
            !field.allowedValues.count(value.data)) {
            errors.push_back(
                context + ": invalid enum value for " + field.name
            );
            valid = false;
        }
    }

    return valid;
}

// ============================================================
// 5. Provider service
// ============================================================

struct APIResponse {
    int status;
    Payload body;
};

class UserProvider {
private:
    unordered_map<int, Payload> users;

public:
    UserProvider() {
        users[101] = {
            {"id", {"integer", "101"}},
            {"name", {"string", "Ananya Sharma"}},
            {"email", {"string", "ananya@example.com"}},
            {"status", {"string", "active"}}
        };
    }

    APIResponse execute(
        const string& method,
        const string& endpoint,
        const Payload& request
    ) const {
        if (method == "GET" &&
            endpoint.rfind("/users/", 0) == 0) {

            string idText = endpoint.substr(7);

            if (idText.empty() ||
                !all_of(idText.begin(), idText.end(), [](unsigned char c) {
                    return isdigit(c);
                })) {
                return {400, {{"error", {"string", "Invalid identifier"}}}};
            }

            int id = stoi(idText);
            auto it = users.find(id);

            if (it == users.end()) {
                return {404, {{"error", {"string", "Not found"}}}};
            }

            return {200, it->second};
        }

        if (method == "POST" && endpoint == "/users") {
            auto name = request.find("name");
            auto email = request.find("email");

            if (name == request.end() ||
                email == request.end() ||
                name->second.type != "string" ||
                email->second.type != "string" ||
                name->second.data.empty() ||
                email->second.data.find('@') == string::npos) {
                return {
                    400,
                    {{"error", {"string", "Invalid registration"}}}
                };
            }

            return {
                201,
                {
                    {"id", {"integer", "103"}},
                    {"name", name->second},
                    {"email", email->second},
                    {"status", {"string", "active"}}
                }
            };
        }

        return {404, {{"error", {"string", "Endpoint not found"}}}};
    }
};

// ============================================================
// 6. Contract verification
// ============================================================

class ContractVerifier {
public:
    bool verify(
        const Contract& contract,
        const UserProvider& provider,
        const Payload& request,
        vector<string>& errors
    ) const {
        validatePayload(
            request,
            contract.requestFields,
            errors,
            "Request"
        );

        if (!errors.empty()) {
            return false;
        }

        APIResponse response = provider.execute(
            contract.method,
            contract.endpoint,
            request
        );

        if (response.status != contract.expectedStatus) {
            errors.push_back(
                "Expected status " +
                to_string(contract.expectedStatus) +
                ", received " + to_string(response.status)
            );

            return false;
        }

        validatePayload(
            response.body,
            contract.responseFields,
            errors,
            "Response"
        );

        return errors.empty();
    }
};

// ============================================================
// 7. Compatibility analysis
// ============================================================

CompatibilityResult analyzeCompatibility(
    const Contract& oldContract,
    const Contract& newContract
) {
    CompatibilityResult result{
        ChangeType::Compatible,
        {}
    };

    if (oldContract.endpoint != newContract.endpoint ||
        oldContract.method != newContract.method ||
        oldContract.expectedStatus != newContract.expectedStatus) {
        result.reasons.push_back("Endpoint or response semantics changed.");
    }

    unordered_map<string, Field> oldFields;
    unordered_map<string, Field> newFields;

    for (const auto& field : oldContract.responseFields) {
        oldFields.emplace(field.name, field);
    }

    for (const auto& field : newContract.responseFields) {
        newFields.emplace(field.name, field);
    }

    for (const auto& [name, oldField] : oldFields) {
        auto it = newFields.find(name);

        if (it == newFields.end()) {
            result.reasons.push_back("Removed response field: " + name);
            continue;
        }

        const Field& current = it->second;

        if (oldField.type != current.type) {
            result.reasons.push_back("Changed response type: " + name);
        }

        if (!oldField.nullable && current.nullable) {
            result.reasons.push_back("New nullable response field: " + name);
        }

        if (!oldField.required && current.required) {
            result.reasons.push_back("New required response field: " + name);
        }

        if (!oldField.allowedValues.empty() &&
            !includes(
                current.allowedValues.begin(),
                current.allowedValues.end(),
                oldField.allowedValues.begin(),
                oldField.allowedValues.end()
            )) {
            result.reasons.push_back("Narrowed response enum: " + name);
        }
    }

    for (const auto& [name, current] : newFields) {
        if (!oldFields.count(name) && current.required) {
            result.reasons.push_back("New required response field: " + name);
        }
    }

    unordered_map<string, Field> oldRequest;

    for (const auto& field : oldContract.requestFields) {
        oldRequest.emplace(field.name, field);
    }

    for (const auto& current : newContract.requestFields) {
        auto it = oldRequest.find(current.name);

        if (it == oldRequest.end() && current.required) {
            result.reasons.push_back(
                "New required request field: " + current.name
            );
        } else if (
            it != oldRequest.end() &&
            it->second.type != current.type
        ) {
            result.reasons.push_back(
                "Changed request type: " + current.name
            );
        }
    }

    if (!result.reasons.empty()) {
        result.classification = ChangeType::Breaking;
    }

    return result;
}

// ============================================================
// 8. Branch protection and merge eligibility
// ============================================================

struct BranchProtection {
    string branch;
    int requiredApprovals = 1;
    set<string> requiredChecks;
    bool requireResolvedConversations = true;
    bool prohibitDirectPush = true;
    bool prohibitForcePush = true;
    bool prohibitDeletion = true;
    bool requireLinearHistory = false;
};

struct PullRequest {
    int number;
    string sourceBranch;
    string targetBranch;
    bool draft = false;
    bool open = true;
    bool conversationsResolved = true;
    bool linearHistory = true;
    vector<Review> reviews;
    vector<StatusCheck> checks;
};

class GovernanceEngine {
public:
    EligibilityResult evaluate(
        const PullRequest& pr,
        const BranchProtection& policy
    ) const {
        EligibilityResult result{true, {}};

        if (!pr.open) {
            result.failures.push_back("Pull Request is closed.");
        }

        if (pr.draft) {
            result.failures.push_back("Draft Pull Request cannot merge.");
        }

        if (pr.sourceBranch.empty() ||
            pr.targetBranch != policy.branch ||
            pr.sourceBranch == pr.targetBranch) {
            result.failures.push_back("Invalid branch relationship.");
        }

        set<string> eligibleApprovers;

        for (const auto& review : pr.reviews) {
            if (review.dismissed) continue;

            if (review.state == ReviewState::ChangesRequested) {
                result.failures.push_back(
                    "An active reviewer requested changes."
                );
            }

            if (review.state == ReviewState::Approved) {
                eligibleApprovers.insert(review.reviewer);
            }
        }

        if (static_cast<int>(eligibleApprovers.size()) <
            policy.requiredApprovals) {
            result.failures.push_back("Insufficient approvals.");
        }

        unordered_map<string, CheckState> checkStates;

        for (const auto& check : pr.checks) {
            checkStates[check.name] = check.state;
        }

        for (const auto& required : policy.requiredChecks) {
            auto it = checkStates.find(required);

            if (it == checkStates.end() ||
                it->second != CheckState::Passed) {
                result.failures.push_back(
                    "Required status check failed or missing: " + required
                );
            }
        }

        if (policy.requireResolvedConversations &&
            !pr.conversationsResolved) {
            result.failures.push_back("Unresolved conversations.");
        }

        if (policy.requireLinearHistory && !pr.linearHistory) {
            result.failures.push_back("Linear history is required.");
        }

        result.eligible = result.failures.empty();

        return result;
    }
};

// ============================================================
// 9. Executable scenario
// ============================================================

int main() {
    try {
        Contract userContract{
            "USER-001",
            "OrderService",
            "UserService",
            "/users/101",
            "GET",
            "1.0.0",
            {},
            {
                {"id", "integer", true, false, {}},
                {"name", "string", true, false, {}},
                {"email", "string", true, false, {}},
                {"status", "string", true, false,
                    {"active", "inactive"}}
            },
            200
        };

        ContractRegistry registry;
        registry.registerContract(userContract);

        cout << "Registered contracts: "
             << registry.size() << '\n';

        UserProvider provider;
        ContractVerifier verifier;

        vector<string> errors;

        bool passed = verifier.verify(
            userContract,
            provider,
            {},
            errors
        );

        cout << "\nCONTRACT VERIFICATION\n";
        cout << "Passed: " << boolalpha << passed << '\n';

        for (const auto& error : errors) {
            cout << "Failure: " << error << '\n';
        }

        Contract updated = userContract;
        updated.id = "USER-002";
        updated.version = "2.0.0";

        updated.responseFields.erase(
            remove_if(
                updated.responseFields.begin(),
                updated.responseFields.end(),
                [](const Field& field) {
                    return field.name == "email";
                }
            ),
            updated.responseFields.end()
        );

        auto compatibility = analyzeCompatibility(
            userContract,
            updated
        );

        cout << "\nCOMPATIBILITY\n";
        cout << (
            compatibility.classification == ChangeType::Compatible
                ? "Compatible"
                : "Breaking"
        ) << '\n';

        for (const auto& reason : compatibility.reasons) {
            cout << "- " << reason << '\n';
        }

        BranchProtection protection{
            "main",
            2,
            {"contract-tests", "security-tests"},
            true,
            true,
            true,
            true,
            true
        };

        PullRequest pr{
            42,
            "feature/user-api",
            "main",
            false,
            true,
            true,
            true,
            {
                {"reviewer-1", ReviewState::Approved, false},
                {"reviewer-2", ReviewState::Approved, false}
            },
            {
                {"contract-tests", CheckState::Passed},
                {"security-tests", CheckState::Passed}
            }
        };

        GovernanceEngine engine;
        auto eligibility = engine.evaluate(pr, protection);

        cout << "\nMERGE ELIGIBILITY\n";
        cout << "Eligible: " << eligibility.eligible << '\n';

        for (const auto& failure : eligibility.failures) {
            cout << "- " << failure << '\n';
        }

        // A failed automated check prevents merging.
        pr.checks[0].state = CheckState::Failed;

        auto failedEligibility = engine.evaluate(pr, protection);

        if (failedEligibility.eligible) {
            throw runtime_error("Failed check incorrectly permitted merge.");
        }

        cout << "\nNEGATIVE GOVERNANCE TEST PASSED\n";

        // A dismissed approval must not count.
        pr.checks[0].state = CheckState::Passed;
        pr.reviews[0].dismissed = true;

        auto dismissedApproval = engine.evaluate(pr, protection);

        if (dismissedApproval.eligible) {
            throw runtime_error("Dismissed approval incorrectly counted.");
        }

        cout << "DISMISSED APPROVAL TEST PASSED\n";

    } catch (const exception& error) {
        cerr << "Execution error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
