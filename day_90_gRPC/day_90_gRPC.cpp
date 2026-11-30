#include <algorithm>
#include <chrono>
#include <cstdint>
#include <functional>
#include <iostream>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using namespace std;

// ============================================================
// 1. RPC STATUS MODEL
// ============================================================

enum class StatusCode {
    OK = 0,
    CANCELLED = 1,
    INVALID_ARGUMENT = 3,
    DEADLINE_EXCEEDED = 4,
    NOT_FOUND = 5,
    PERMISSION_DENIED = 7,
    RESOURCE_EXHAUSTED = 8,
    UNIMPLEMENTED = 12,
    INTERNAL = 13,
    UNAVAILABLE = 14
};

class RpcException : public runtime_error {
private:
    StatusCode code_;

public:
    RpcException(StatusCode code, const string& message)
        : runtime_error(message), code_(code) {}

    StatusCode code() const noexcept {
        return code_;
    }
};

string statusName(StatusCode code) {
    switch (code) {
        case StatusCode::OK: return "OK";
        case StatusCode::CANCELLED: return "CANCELLED";
        case StatusCode::INVALID_ARGUMENT: return "INVALID_ARGUMENT";
        case StatusCode::DEADLINE_EXCEEDED: return "DEADLINE_EXCEEDED";
        case StatusCode::NOT_FOUND: return "NOT_FOUND";
        case StatusCode::PERMISSION_DENIED: return "PERMISSION_DENIED";
        case StatusCode::RESOURCE_EXHAUSTED: return "RESOURCE_EXHAUSTED";
        case StatusCode::UNIMPLEMENTED: return "UNIMPLEMENTED";
        case StatusCode::INTERNAL: return "INTERNAL";
        case StatusCode::UNAVAILABLE: return "UNAVAILABLE";
    }

    return "UNKNOWN";
}

// ============================================================
// 2. PROTOCOL BUFFER VARINT IMPLEMENTATION
// ============================================================

using Bytes = vector<uint8_t>;

Bytes encodeVarint(uint64_t value) {
    Bytes output;

    while (value > 127) {
        output.push_back(
            static_cast<uint8_t>((value & 127) | 128)
        );

        value >>= 7;
    }

    output.push_back(static_cast<uint8_t>(value));
    return output;
}

pair<uint64_t, size_t> decodeVarint(
    const Bytes& data,
    size_t offset
) {
    uint64_t result = 0;
    unsigned shift = 0;

    while (offset < data.size() && shift < 64) {
        uint8_t byte = data[offset++];

        result |=
            static_cast<uint64_t>(byte & 127) << shift;

        if ((byte & 128) == 0) {
            return {result, offset};
        }

        shift += 7;
    }

    throw runtime_error("Invalid or incomplete protobuf varint");
}

void appendBytes(Bytes& target, const Bytes& source) {
    target.insert(
        target.end(),
        source.begin(),
        source.end()
    );
}

void encodeInteger(
    Bytes& output,
    uint32_t field,
    uint64_t value
) {
    if (field == 0 || field > 536870911) {
        throw invalid_argument("Invalid protobuf field number");
    }

    appendBytes(output, encodeVarint(
        static_cast<uint64_t>(field) << 3
    ));

    appendBytes(output, encodeVarint(value));
}

void encodeString(
    Bytes& output,
    uint32_t field,
    const string& value
) {
    if (field == 0 || field > 536870911) {
        throw invalid_argument("Invalid protobuf field number");
    }

    appendBytes(output, encodeVarint(
        (static_cast<uint64_t>(field) << 3) | 2
    ));

    appendBytes(output, encodeVarint(value.size()));

    output.insert(
        output.end(),
        value.begin(),
        value.end()
    );
}

struct DecodedField {
    uint32_t number;
    uint8_t wireType;
    uint64_t integerValue;
    string stringValue;
};

vector<DecodedField> decodeFields(const Bytes& data) {
    vector<DecodedField> fields;
    size_t offset = 0;

    while (offset < data.size()) {
        auto [key, next] = decodeVarint(data, offset);
        offset = next;

        uint32_t number = static_cast<uint32_t>(key >> 3);
        uint8_t wire = static_cast<uint8_t>(key & 7);

        if (number == 0 || number > 536870911) {
            throw runtime_error("Invalid protobuf field number");
        }

        DecodedField field{
            number,
            wire,
            0,
            ""
        };

        if (wire == 0) {
            auto [value, end] = decodeVarint(data, offset);
            field.integerValue = value;
            offset = end;
        } else if (wire == 2) {
            auto [length, end] = decodeVarint(data, offset);
            offset = end;

            if (length > data.size() - offset) {
                throw runtime_error("Truncated protobuf field");
            }

            field.stringValue.assign(
                data.begin() + static_cast<ptrdiff_t>(offset),
                data.begin() + static_cast<ptrdiff_t>(offset + length)
            );

            offset += static_cast<size_t>(length);
        } else {
            throw runtime_error("Unsupported protobuf wire type");
        }

        fields.push_back(move(field));
    }

    return fields;
}

// ============================================================
// 3. DOMAIN MESSAGES
// ============================================================

struct UserRequest {
    uint64_t userId;

    explicit UserRequest(uint64_t id) : userId(id) {
        if (id == 0) {
            throw invalid_argument("User ID must be positive");
        }
    }

    Bytes serialize() const {
        Bytes output;
        encodeInteger(output, 1, userId);
        return output;
    }

    static UserRequest deserialize(const Bytes& data) {
        auto fields = decodeFields(data);

        for (const auto& field : fields) {
            if (field.number == 1 && field.wireType == 0) {
                return UserRequest(field.integerValue);
            }
        }

        throw runtime_error("Missing user_id field");
    }
};

struct User {
    uint64_t userId;
    string name;
    string email;

    User(uint64_t id, string n, string e)
        : userId(id),
          name(move(n)),
          email(move(e)) {
        if (userId == 0) {
            throw invalid_argument("Invalid user ID");
        }

        if (name.empty()) {
            throw invalid_argument("Name cannot be empty");
        }

        if (email.find('@') == string::npos) {
            throw invalid_argument("Invalid email");
        }
    }

    Bytes serialize() const {
        Bytes output;

        encodeInteger(output, 1, userId);
        encodeString(output, 2, name);
        encodeString(output, 3, email);

        return output;
    }

    static User deserialize(const Bytes& data) {
        auto fields = decodeFields(data);

        optional<uint64_t> id;
        optional<string> name;
        optional<string> email;

        for (const auto& field : fields) {
            if (field.number == 1 && field.wireType == 0) {
                id = field.integerValue;
            } else if (
                field.number == 2 && field.wireType == 2
            ) {
                name = field.stringValue;
            } else if (
                field.number == 3 && field.wireType == 2
            ) {
                email = field.stringValue;
            }
        }

        if (!id || !name || !email) {
            throw runtime_error("Incomplete User message");
        }

        return User(*id, *name, *email);
    }
};

// ============================================================
// 4. RPC CONTEXT
// ============================================================

struct RpcContext {
    map<string, string> metadata;

    chrono::steady_clock::time_point deadline;

    bool cancelled = false;

    explicit RpcContext(
        chrono::milliseconds timeout = chrono::seconds(5)
    ) {
        if (timeout.count() <= 0) {
            throw invalid_argument("Timeout must be positive");
        }

        deadline = chrono::steady_clock::now() + timeout;
    }

    void checkActive() const {
        if (cancelled) {
            throw RpcException(
                StatusCode::CANCELLED,
                "Request cancelled"
            );
        }

        if (chrono::steady_clock::now() > deadline) {
            throw RpcException(
                StatusCode::DEADLINE_EXCEEDED,
                "RPC deadline exceeded"
            );
        }
    }
};

// ============================================================
// 5. RPC METHOD TYPES
// ============================================================

enum class RpcType {
    UNARY,
    SERVER_STREAMING,
    CLIENT_STREAMING,
    BIDI_STREAMING
};

string rpcTypeName(RpcType type) {
    switch (type) {
        case RpcType::UNARY: return "UNARY";
        case RpcType::SERVER_STREAMING: return "SERVER_STREAMING";
        case RpcType::CLIENT_STREAMING: return "CLIENT_STREAMING";
        case RpcType::BIDI_STREAMING: return "BIDI_STREAMING";
    }

    return "UNKNOWN";
}

// ============================================================
// 6. STREAMING DATA STRUCTURES
// ============================================================

template<typename T>
class RpcStream {
private:
    vector<T> messages_;
    size_t position_ = 0;
    bool closed_ = false;

public:
    explicit RpcStream(vector<T> messages)
        : messages_(move(messages)) {}

    optional<T> read(RpcContext& context) {
        context.checkActive();

        if (position_ >= messages_.size()) {
            closed_ = true;
            return nullopt;
        }

        return messages_[position_++];
    }

    void close() {
        closed_ = true;
    }

    bool closed() const {
        return closed_;
    }

    size_t remaining() const {
        return messages_.size() - position_;
    }
};

// ============================================================
// 7. SERVICE IMPLEMENTATION
// ============================================================

class UserService {
private:
    map<uint64_t, User> users_;

public:
    UserService() {
        users_.emplace(
            1,
            User(1, "Alice", "alice@example.com")
        );

        users_.emplace(
            2,
            User(2, "Bob", "bob@example.com")
        );

        users_.emplace(
            3,
            User(3, "Charlie", "charlie@example.com")
        );

        users_.emplace(
            4,
            User(4, "Diana", "diana@example.com")
        );
    }

    User getUser(
        const UserRequest& request,
        RpcContext& context
    ) const {
        context.checkActive();

        auto iterator = users_.find(request.userId);

        if (iterator == users_.end()) {
            throw RpcException(
                StatusCode::NOT_FOUND,
                "User not found"
            );
        }

        return iterator->second;
    }

    RpcStream<User> listUsers(
        RpcContext& context
    ) const {
        context.checkActive();

        vector<User> output;

        for (const auto& entry : users_) {
            output.push_back(entry.second);
        }

        return RpcStream<User>(move(output));
    }

    size_t uploadUsers(
        RpcStream<User>& stream,
        RpcContext& context
    ) const {
        set<uint64_t> seen;
        size_t count = 0;

        while (true) {
            auto message = stream.read(context);

            if (!message) {
                break;
            }

            if (!seen.insert(message->userId).second) {
                throw RpcException(
                    StatusCode::INVALID_ARGUMENT,
                    "Duplicate user in upload stream"
                );
            }

            ++count;
        }

        return count;
    }

    RpcStream<User> synchronizeUsers(
        RpcStream<UserRequest>& requests,
        RpcContext& context
    ) const {
        vector<User> responses;

        while (true) {
            auto request = requests.read(context);

            if (!request) {
                break;
            }

            responses.push_back(getUser(*request, context));
        }

        return RpcStream<User>(move(responses));
    }
};

// ============================================================
// 8. SERVICE REGISTRY
// ============================================================

struct MethodDescriptor {
    string name;
    RpcType type;
};

class RpcServer {
private:
    map<string, MethodDescriptor> methods_;
    bool running_ = false;

public:
    void registerMethod(
        const string& name,
        RpcType type
    ) {
        if (name.empty()) {
            throw invalid_argument("Method name is required");
        }

        if (methods_.count(name)) {
            throw invalid_argument("Duplicate method registration");
        }

        methods_.emplace(
            name,
            MethodDescriptor{name, type}
        );
    }

    void start() {
        running_ = true;
        cout << "RPC server started\n";
    }

    void stop() {
        running_ = false;
        cout << "RPC server stopped\n";
    }

    void validateInvocation(
        const string& method,
        RpcType expected
    ) const {
        if (!running_) {
            throw RpcException(
                StatusCode::UNAVAILABLE,
                "Server unavailable"
            );
        }

        auto iterator = methods_.find(method);

        if (iterator == methods_.end()) {
            throw RpcException(
                StatusCode::UNIMPLEMENTED,
                "Unknown RPC method"
            );
        }

        if (iterator->second.type != expected) {
            throw RpcException(
                StatusCode::INVALID_ARGUMENT,
                "RPC method type mismatch"
            );
        }
    }
};

// ============================================================
// 9. GENERATED-STUB STYLE CLIENT
// ============================================================

class UserServiceStub {
private:
    RpcServer& server_;
    UserService& service_;

public:
    UserServiceStub(
        RpcServer& server,
        UserService& service
    ) : server_(server), service_(service) {}

    User getUser(uint64_t id) {
        server_.validateInvocation(
            "GetUser",
            RpcType::UNARY
        );

        RpcContext context;

        UserRequest request(id);

        // Serialize at the client boundary and deserialize at the server.
        UserRequest serverRequest =
            UserRequest::deserialize(request.serialize());

        User response = service_.getUser(
            serverRequest,
            context
        );

        return User::deserialize(response.serialize());
    }

    RpcStream<User> listUsers() {
        server_.validateInvocation(
            "ListUsers",
            RpcType::SERVER_STREAMING
        );

        RpcContext context;

        return service_.listUsers(context);
    }

    size_t uploadUsers(vector<User> users) {
        server_.validateInvocation(
            "UploadUsers",
            RpcType::CLIENT_STREAMING
        );

        RpcContext context;

        RpcStream<User> requestStream(move(users));

        return service_.uploadUsers(
            requestStream,
            context
        );
    }

    RpcStream<User> synchronizeUsers(
        vector<UserRequest> requests
    ) {
        server_.validateInvocation(
            "SynchronizeUsers",
            RpcType::BIDI_STREAMING
        );

        RpcContext context;

        RpcStream<UserRequest> requestStream(move(requests));

        return service_.synchronizeUsers(
            requestStream,
            context
        );
    }
};

// ============================================================
// 10. VALIDATION AND TESTING
// ============================================================

void runTests() {
    User original(
        10,
        "Test User",
        "test@example.com"
    );

    User decoded = User::deserialize(original.serialize());

    if (
        decoded.userId != original.userId ||
        decoded.name != original.name ||
        decoded.email != original.email
    ) {
        throw runtime_error("User serialization test failed");
    }

    UserRequest request(20);

    UserRequest decodedRequest =
        UserRequest::deserialize(request.serialize());

    if (decodedRequest.userId != 20) {
        throw runtime_error("Request serialization test failed");
    }

    auto encoded = encodeVarint(300);

    if (decodeVarint(encoded, 0).first != 300) {
        throw runtime_error("Varint test failed");
    }

    try {
        User invalid(0, "Invalid", "invalid@example.com");
        throw runtime_error("Invalid user accepted");
    } catch (const invalid_argument&) {
        // Expected validation failure.
    }

    try {
        decodeFields(Bytes{0x0A, 0x05, 0x01});
        throw runtime_error("Malformed message accepted");
    } catch (const runtime_error&) {
        // Expected malformed payload failure.
    }

    cout << "All C++17 tests passed\n";
}

// ============================================================
// 11. APPLICATION ENTRY POINT
// ============================================================

int main() {
    try {
        runTests();

        UserService service;
        RpcServer server;

        server.registerMethod(
            "GetUser",
            RpcType::UNARY
        );

        server.registerMethod(
            "ListUsers",
            RpcType::SERVER_STREAMING
        );

        server.registerMethod(
            "UploadUsers",
            RpcType::CLIENT_STREAMING
        );

        server.registerMethod(
            "SynchronizeUsers",
            RpcType::BIDI_STREAMING
        );

        server.start();

        UserServiceStub stub(server, service);

        cout << "\nUNARY RPC\n";

        User user = stub.getUser(1);

        cout << user.userId << " "
             << user.name << " "
             << user.email << "\n";

        cout << "\nSERVER STREAMING RPC\n";

        auto responseStream = stub.listUsers();
        RpcContext context;

        while (auto response = responseStream.read(context)) {
            cout << response->userId << " "
                 << response->name << "\n";
        }

        cout << "\nCLIENT STREAMING RPC\n";

        vector<User> uploaded{
            User(10, "Emma", "emma@example.com"),
            User(11, "Frank", "frank@example.com")
        };

        cout << "Received messages: "
             << stub.uploadUsers(move(uploaded))
             << "\n";

        cout << "\nBIDIRECTIONAL STREAMING RPC\n";

        vector<UserRequest> requests{
            UserRequest(1),
            UserRequest(2),
            UserRequest(3)
        };

        auto synchronized = stub.synchronizeUsers(
            move(requests)
        );

        RpcContext bidiContext;

        while (auto response = synchronized.read(bidiContext)) {
            cout << response->userId << " "
                 << response->name << "\n";
        }

        cout << "\nERROR HANDLING\n";

        try {
            stub.getUser(999);
        } catch (const RpcException& error) {
            cout << statusName(error.code())
                 << ": " << error.what() << "\n";
        }

        server.stop();

    } catch (const exception& error) {
        cerr << "Application error: "
             << error.what() << "\n";

        return 1;
    }

    return 0;
}
