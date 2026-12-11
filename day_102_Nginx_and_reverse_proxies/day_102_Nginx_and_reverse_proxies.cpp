#include <algorithm>
#include <cassert>
#include <cctype>
#include <iomanip>
#include <iostream>
#include <map>
#include <numeric>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

/*
 * Nginx and Reverse Proxy Governance Engine
 *
 * Implements:
 * - Reverse proxy configuration
 * - Virtual host routing
 * - Upstream pools
 * - Round-robin load balancing
 * - Least-connections load balancing
 * - Weighted load balancing
 * - Health evaluation
 * - TLS termination policy
 * - Static resource routing
 * - Request validation
 * - Merge-free configuration validation
 * - Backend failure handling
 *
 * Compile:
 * g++ -std=c++17 -O2 -Wall -Wextra -pedantic reverse_proxy.cpp -o reverse_proxy
 *
 * Run:
 * ./reverse_proxy
 */

enum class Algorithm {
    ROUND_ROBIN,
    LEAST_CONNECTIONS,
    WEIGHTED_ROUND_ROBIN
};

enum class Protocol {
    HTTP,
    HTTPS
};

enum class BackendState {
    HEALTHY,
    UNHEALTHY,
    DRAINING
};

enum class RouteType {
    API,
    STATIC,
    HEALTH
};

struct Backend {
    string id;
    string address;
    int port;
    int weight;
    int activeConnections = 0;
    int totalRequests = 0;
    int failures = 0;
    int consecutiveFailures = 0;
    BackendState state = BackendState::HEALTHY;

    void acquire() {
        if (state != BackendState::HEALTHY) {
            throw runtime_error("Backend cannot accept connections.");
        }

        ++activeConnections;
        ++totalRequests;
    }

    void release(bool success, int threshold) {
        activeConnections = max(0, activeConnections - 1);

        if (success) {
            consecutiveFailures = 0;
            state = BackendState::HEALTHY;
        } else {
            ++failures;
            ++consecutiveFailures;

            if (consecutiveFailures >= threshold) {
                state = BackendState::UNHEALTHY;
            }
        }
    }

    bool valid() const {
        return !id.empty() &&
               !address.empty() &&
               port >= 1 &&
               port <= 65535 &&
               weight >= 1 &&
               weight <= 100;
    }
};

struct ProxyRequest {
    string host;
    string path;
    string method;
    Protocol protocol;
    size_t bodySize = 0;
};

struct ProxyRoute {
    string prefix;
    RouteType type;
    string target;
};

struct TLSConfiguration {
    bool enabled = false;
    string certificate;
    string privateKey;
    int minimumVersion = 12;
    bool redirectHTTP = true;
    bool validateCertificates = true;

    void validate() const {
        if (enabled) {
            if (certificate.empty() || privateKey.empty()) {
                throw invalid_argument(
                    "TLS requires a certificate and private key."
                );
            }

            if (minimumVersion < 12) {
                throw invalid_argument(
                    "TLS versions below 1.2 are prohibited."
                );
            }
        }
    }
};

struct ProxyPolicy {
    int failureThreshold = 3;
    size_t maximumBodySize = 2 * 1024 * 1024;
    bool rejectUnknownHosts = true;
    bool preserveHost = false;
    bool requireHealthyBackend = true;

    void validate() const {
        if (failureThreshold < 1 || failureThreshold > 100) {
            throw invalid_argument("Invalid failure threshold.");
        }

        if (maximumBodySize == 0) {
            throw invalid_argument("Body size limit must be positive.");
        }
    }
};

class LoadBalancer {
private:
    vector<Backend> backends;
    Algorithm algorithm;
    size_t nextIndex = 0;
    int weightedCursor = 0;

    vector<size_t> eligible() const {
        vector<size_t> result;

        for (size_t i = 0; i < backends.size(); ++i) {
            if (backends[i].state == BackendState::HEALTHY) {
                result.push_back(i);
            }
        }

        return result;
    }

public:
    LoadBalancer(vector<Backend> servers, Algorithm strategy)
        : backends(move(servers)), algorithm(strategy) {

        if (backends.empty()) {
            throw invalid_argument("Backend pool cannot be empty.");
        }

        set<string> identifiers;

        for (const auto& backend : backends) {
            if (!backend.valid()) {
                throw invalid_argument("Invalid backend configuration.");
            }

            if (!identifiers.insert(backend.id).second) {
                throw invalid_argument("Duplicate backend identifier.");
            }
        }
    }

    Backend& select() {
        vector<size_t> candidates = eligible();

        if (candidates.empty()) {
            throw runtime_error("No healthy backend available.");
        }

        size_t selected = candidates.front();

        if (algorithm == Algorithm::ROUND_ROBIN) {
            selected = candidates[nextIndex % candidates.size()];
            ++nextIndex;
        }

        if (algorithm == Algorithm::LEAST_CONNECTIONS) {
            selected = *min_element(
                candidates.begin(),
                candidates.end(),
                [&](size_t a, size_t b) {
                    if (backends[a].activeConnections !=
                        backends[b].activeConnections) {
                        return backends[a].activeConnections <
                               backends[b].activeConnections;
                    }

                    return backends[a].totalRequests <
                           backends[b].totalRequests;
                }
            );
        }

        if (algorithm == Algorithm::WEIGHTED_ROUND_ROBIN) {
            int totalWeight = 0;

            for (size_t index : candidates) {
                totalWeight += backends[index].weight;
            }

            int position = weightedCursor++ % totalWeight;

            for (size_t index : candidates) {
                if (position < backends[index].weight) {
                    selected = index;
                    break;
                }

                position -= backends[index].weight;
            }
        }

        return backends[selected];
    }

    void recordResult(const string& id, bool success, int threshold) {
        auto found = find_if(
            backends.begin(),
            backends.end(),
            [&](const Backend& backend) {
                return backend.id == id;
            }
        );

        if (found == backends.end()) {
            throw invalid_argument("Unknown backend.");
        }

        found->release(success, threshold);
    }

    void drain(const string& id) {
        auto found = find_if(
            backends.begin(),
            backends.end(),
            [&](const Backend& backend) {
                return backend.id == id;
            }
        );

        if (found == backends.end()) {
            throw invalid_argument("Unknown backend.");
        }

        found->state = BackendState::DRAINING;
    }

    void recover(const string& id) {
        auto found = find_if(
            backends.begin(),
            backends.end(),
            [&](const Backend& backend) {
                return backend.id == id;
            }
        );

        if (found == backends.end()) {
            throw invalid_argument("Unknown backend.");
        }

        found->consecutiveFailures = 0;
        found->state = BackendState::HEALTHY;
    }

    const vector<Backend>& getBackends() const {
        return backends;
    }
};

class ReverseProxyEngine {
private:
    map<string, vector<ProxyRoute>> virtualHosts;
    set<string> knownHosts;
    TLSConfiguration tls;
    ProxyPolicy policy;
    LoadBalancer balancer;

    static bool startsWith(
        const string& value,
        const string& prefix
    ) {
        return value.compare(0, prefix.size(), prefix) == 0;
    }

    static bool validHost(const string& host) {
        if (host.empty() || host.size() > 253) {
            return false;
        }

        if (host.find_first_of("/\\ \r\n\t") != string::npos) {
            return false;
        }

        return true;
    }

    static bool validPath(const string& path) {
        if (path.empty() || path.front() != '/') {
            return false;
        }

        if (path.find('\0') != string::npos ||
            path.find('\\') != string::npos ||
            path.find_first_of("\r\n") != string::npos) {
            return false;
        }

        size_t position = 0;

        while (position < path.size()) {
            size_t end = path.find('/', position);

            if (end == string::npos) {
                end = path.size();
            }

            if (path.substr(position, end - position) == "..") {
                return false;
            }

            position = end + 1;
        }

        return true;
    }

public:
    ReverseProxyEngine(
        TLSConfiguration tlsConfig,
        ProxyPolicy proxyPolicy,
        vector<Backend> backends,
        Algorithm algorithm
    )
        : tls(move(tlsConfig)),
          policy(move(proxyPolicy)),
          balancer(move(backends), algorithm) {

        tls.validate();
        policy.validate();
    }

    void registerHost(
        const string& hostname,
        vector<ProxyRoute> routes
    ) {
        if (!validHost(hostname)) {
            throw invalid_argument("Invalid virtual host.");
        }

        if (routes.empty()) {
            throw invalid_argument("Virtual host requires routes.");
        }

        if (virtualHosts.count(hostname)) {
            throw invalid_argument("Virtual host already exists.");
        }

        for (const auto& route : routes) {
            if (route.prefix.empty() ||
                route.prefix.front() != '/' ||
                route.target.empty()) {
                throw invalid_argument("Invalid route definition.");
            }
        }

        sort(
            routes.begin(),
            routes.end(),
            [](const ProxyRoute& a, const ProxyRoute& b) {
                return a.prefix.size() > b.prefix.size();
            }
        );

        knownHosts.insert(hostname);
        virtualHosts.emplace(hostname, move(routes));
    }

    string route(const ProxyRequest& request) {
        if (!validHost(request.host) ||
            !validPath(request.path)) {
            throw invalid_argument("Invalid request target.");
        }

        if (policy.rejectUnknownHosts &&
            !knownHosts.count(request.host)) {
            throw runtime_error("Unknown virtual host.");
        }

        static const set<string> methods = {
            "GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"
        };

        if (!methods.count(request.method)) {
            throw invalid_argument("Unsupported HTTP method.");
        }

        if (request.bodySize > policy.maximumBodySize) {
            throw runtime_error("Request body exceeds configured limit.");
        }

        if (tls.enabled && tls.redirectHTTP &&
            request.protocol == Protocol::HTTP) {
            return "REDIRECT_HTTPS";
        }

        if (request.path == "/health") {
            return "LOCAL_HEALTH_ENDPOINT";
        }

        auto host = virtualHosts.find(request.host);

        if (host == virtualHosts.end()) {
            throw runtime_error("No virtual host configuration.");
        }

        for (const auto& candidate : host->second) {
            if (startsWith(request.path, candidate.prefix)) {
                if (candidate.type == RouteType::STATIC) {
                    return "STATIC:" + candidate.target;
                }

                if (candidate.type == RouteType::HEALTH) {
                    return "LOCAL_HEALTH_ENDPOINT";
                }

                Backend& backend = balancer.select();
                backend.acquire();

                return "UPSTREAM:" + backend.id;
            }
        }

        throw runtime_error("No matching route.");
    }

    void completeRequest(
        const string& backend,
        bool success
    ) {
        balancer.recordResult(
            backend,
            success,
            policy.failureThreshold
        );
    }

    void printStatus() const {
        cout << "\nUPSTREAM STATUS\n";

        for (const auto& backend : balancer.getBackends()) {
            cout << left << setw(12) << backend.id
                 << " active=" << backend.activeConnections
                 << " requests=" << backend.totalRequests
                 << " failures=" << backend.failures
                 << " state=";

            switch (backend.state) {
                case BackendState::HEALTHY:
                    cout << "HEALTHY";
                    break;
                case BackendState::UNHEALTHY:
                    cout << "UNHEALTHY";
                    break;
                case BackendState::DRAINING:
                    cout << "DRAINING";
                    break;
            }

            cout << '\n';
        }
    }

    void test() {
        ProxyRequest request{
            "api.example.com",
            "/api/v1/users",
            "GET",
            Protocol::HTTPS,
            0
        };

        string first = route(request);
        assert(first.find("UPSTREAM:") == 0);

        string backend = first.substr(9);
        completeRequest(backend, true);

        ProxyRequest staticRequest{
            "api.example.com",
            "/static/index.html",
            "GET",
            Protocol::HTTPS,
            0
        };

        assert(
            route(staticRequest).find("STATIC:") == 0
        );

        ProxyRequest healthRequest{
            "api.example.com",
            "/health",
            "GET",
            Protocol::HTTPS,
            0
        };

        assert(route(healthRequest) == "LOCAL_HEALTH_ENDPOINT");

        ProxyRequest oversized = request;
        oversized.bodySize = policy.maximumBodySize + 1;

        bool rejected = false;

        try {
            route(oversized);
        } catch (const runtime_error&) {
            rejected = true;
        }

        assert(rejected);

        ProxyRequest unknown = request;
        unknown.host = "malicious.example.net";

        rejected = false;

        try {
            route(unknown);
        } catch (const runtime_error&) {
            rejected = true;
        }

        assert(rejected);

        cout << "\nAll C++ governance tests passed.\n";
    }
};

int main() {
    try {
        TLSConfiguration tls;
        tls.enabled = true;
        tls.certificate = "server.crt";
        tls.privateKey = "server.key";
        tls.minimumVersion = 12;

        ProxyPolicy policy;
        policy.failureThreshold = 3;
        policy.maximumBodySize = 2 * 1024 * 1024;
        policy.rejectUnknownHosts = true;

        vector<Backend> backends = {
            {"api-1", "10.0.0.11", 8001, 3},
            {"api-2", "10.0.0.12", 8002, 2},
            {"api-3", "10.0.0.13", 8003, 1}
        };

        ReverseProxyEngine engine(
            tls,
            policy,
            backends,
            Algorithm::WEIGHTED_ROUND_ROBIN
        );

        engine.registerHost(
            "api.example.com",
            {
                {"/", RouteType::API, "api-pool"},
                {"/static/", RouteType::STATIC, "/srv/www"},
                {"/health", RouteType::HEALTH, "local"}
            }
        );

        engine.test();

        engine.printStatus();

        cout << "\nROUTE SIMULATION\n";

        vector<ProxyRequest> requests = {
            {
                "api.example.com",
                "/api/v1/products",
                "GET",
                Protocol::HTTPS,
                0
            },
            {
                "api.example.com",
                "/api/v1/orders",
                "POST",
                Protocol::HTTPS,
                512
            },
            {
                "api.example.com",
                "/static/app.css",
                "GET",
                Protocol::HTTPS,
                0
            },
            {
                "api.example.com",
                "/api/v1/users",
                "GET",
                Protocol::HTTP,
                0
            }
        };

        for (const auto& request : requests) {
            try {
                cout << request.method << " "
                     << request.path << " -> "
                     << engine.route(request) << '\n';
            } catch (const exception& error) {
                cout << "REJECTED: " << error.what() << '\n';
            }
        }

        engine.printStatus();

    } catch (const exception& error) {
        cerr << "Fatal error: " << error.what() << '\n';
        return 1;
    }

    return 0;
}
