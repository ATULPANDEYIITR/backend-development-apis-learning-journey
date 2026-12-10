#include <algorithm>
#include <chrono>
#include <cctype>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <map>
#include <optional>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

/*
 * Linux for Backend Engineers
 *
 * Repository-independent Linux operational governance engine.
 * Models processes, access permissions, services, logs, network
 * dependencies, operational checks and deployment eligibility.
 *
 * C++17. No external libraries.
 */

namespace linux_backend {

// ------------------------------------------------------------------
// Domain types
// ------------------------------------------------------------------

enum class ServiceState {
    Active,
    Inactive,
    Failed,
    Unknown
};

enum class CheckState {
    Passed,
    Failed,
    Pending
};

enum class Severity {
    Info,
    Warning,
    Critical
};

enum class PermissionAction {
    Read,
    Write,
    Execute
};

enum class OperationStatus {
    Allowed,
    Denied,
    Pending
};

std::string to_string(ServiceState state) {
    switch (state) {
        case ServiceState::Active: return "ACTIVE";
        case ServiceState::Inactive: return "INACTIVE";
        case ServiceState::Failed: return "FAILED";
        default: return "UNKNOWN";
    }
}

std::string to_string(CheckState state) {
    switch (state) {
        case CheckState::Passed: return "PASSED";
        case CheckState::Failed: return "FAILED";
        default: return "PENDING";
    }
}

std::string to_string(OperationStatus status) {
    switch (status) {
        case OperationStatus::Allowed: return "ALLOWED";
        case OperationStatus::Denied: return "DENIED";
        default: return "PENDING";
    }
}

// ------------------------------------------------------------------
// Process domain
// ------------------------------------------------------------------

struct Process {
    int pid;
    int parent_pid;
    std::string name;
    std::string state;
    std::uint64_t memory_kb;
    std::uint64_t open_file_descriptors;
};

class ProcessRegistry {
private:
    std::unordered_map<int, Process> processes;

public:
    void add(Process process) {
        if (process.pid <= 1) {
            throw std::invalid_argument("Invalid process PID.");
        }

        if (process.parent_pid < 0 ||
            process.memory_kb > 1024ULL * 1024 * 1024) {
            throw std::invalid_argument("Invalid process attributes.");
        }

        if (process.name.empty() || process.name.size() > 256) {
            throw std::invalid_argument("Invalid process name.");
        }

        processes[process.pid] = std::move(process);
    }

    std::optional<Process> find(int pid) const {
        auto iterator = processes.find(pid);

        if (iterator == processes.end()) {
            return std::nullopt;
        }

        return iterator->second;
    }

    std::vector<Process> largest_memory_consumers(
        std::size_t limit
    ) const {
        std::vector<Process> result;

        for (const auto& entry : processes) {
            result.push_back(entry.second);
        }

        std::sort(
            result.begin(),
            result.end(),
            [](const Process& left, const Process& right) {
                return left.memory_kb > right.memory_kb;
            }
        );

        if (result.size() > limit) {
            result.resize(limit);
        }

        return result;
    }

    std::uint64_t total_memory_kb() const {
        std::uint64_t total = 0;

        for (const auto& entry : processes) {
            if (entry.second.memory_kb >
                UINT64_MAX - total) {
                throw std::overflow_error("Memory aggregation overflow.");
            }

            total += entry.second.memory_kb;
        }

        return total;
    }

    std::size_t size() const {
        return processes.size();
    }
};

// ------------------------------------------------------------------
// Permission model
// ------------------------------------------------------------------

struct PermissionSet {
    bool owner_read = false;
    bool owner_write = false;
    bool owner_execute = false;

    bool group_read = false;
    bool group_write = false;
    bool group_execute = false;

    bool other_read = false;
    bool other_write = false;
    bool other_execute = false;

    bool setuid = false;
    bool setgid = false;
    bool sticky = false;
};

struct Principal {
    int uid;
    int primary_gid;
    std::set<int> supplementary_groups;
    bool privileged = false;
};

struct FileObject {
    std::string path;
    int owner_uid;
    int group_gid;
    bool directory;
    PermissionSet permissions;
};

class PermissionEngine {
public:
    static bool allowed(
        const Principal& principal,
        const FileObject& file,
        PermissionAction action
    ) {
        if (principal.uid < 0 || principal.primary_gid < 0) {
            throw std::invalid_argument("Invalid principal.");
        }

        if (file.path.empty()) {
            throw std::invalid_argument("Invalid file path.");
        }

        if (principal.privileged) {
            return true;
        }

        const bool owner = principal.uid == file.owner_uid;

        const bool group =
            principal.primary_gid == file.group_gid ||
            principal.supplementary_groups.count(file.group_gid) > 0;

        if (owner) {
            switch (action) {
                case PermissionAction::Read:
                    return file.permissions.owner_read;
                case PermissionAction::Write:
                    return file.permissions.owner_write;
                case PermissionAction::Execute:
                    return file.permissions.owner_execute;
            }
        }

        if (group) {
            switch (action) {
                case PermissionAction::Read:
                    return file.permissions.group_read;
                case PermissionAction::Write:
                    return file.permissions.group_write;
                case PermissionAction::Execute:
                    return file.permissions.group_execute;
            }
        }

        switch (action) {
            case PermissionAction::Read:
                return file.permissions.other_read;
            case PermissionAction::Write:
                return file.permissions.other_write;
            case PermissionAction::Execute:
                return file.permissions.other_execute;
        }

        return false;
    }

    static unsigned int to_octal(const PermissionSet& p) {
        unsigned int mode = 0;

        mode |= p.owner_read ? 0400 : 0;
        mode |= p.owner_write ? 0200 : 0;
        mode |= p.owner_execute ? 0100 : 0;

        mode |= p.group_read ? 0040 : 0;
        mode |= p.group_write ? 0020 : 0;
        mode |= p.group_execute ? 0010 : 0;

        mode |= p.other_read ? 0004 : 0;
        mode |= p.other_write ? 0002 : 0;
        mode |= p.other_execute ? 0001 : 0;

        mode |= p.setuid ? 04000 : 0;
        mode |= p.setgid ? 02000 : 0;
        mode |= p.sticky ? 01000 : 0;

        return mode;
    }
};

// ------------------------------------------------------------------
// Service model
// ------------------------------------------------------------------

struct Service {
    std::string name;
    ServiceState state;
    bool enabled_at_boot;
    std::vector<std::string> dependencies;
    std::string description;
};

class ServiceRegistry {
private:
    std::map<std::string, Service> services;

public:
    void register_service(Service service) {
        if (service.name.empty() || service.name.size() > 128) {
            throw std::invalid_argument("Invalid service name.");
        }

        if (services.count(service.name)) {
            throw std::invalid_argument("Duplicate service.");
        }

        services.emplace(service.name, std::move(service));
    }

    const Service& get(const std::string& name) const {
        auto iterator = services.find(name);

        if (iterator == services.end()) {
            throw std::out_of_range("Service does not exist.");
        }

        return iterator->second;
    }

    void change_state(
        const std::string& name,
        ServiceState state
    ) {
        auto iterator = services.find(name);

        if (iterator == services.end()) {
            throw std::out_of_range("Service does not exist.");
        }

        iterator->second.state = state;
    }

    bool dependencies_active(const std::string& name) const {
        const Service& service = get(name);

        for (const std::string& dependency : service.dependencies) {
            if (get(dependency).state != ServiceState::Active) {
                return false;
            }
        }

        return true;
    }

    std::vector<Service> all() const {
        std::vector<Service> result;

        for (const auto& entry : services) {
            result.push_back(entry.second);
        }

        return result;
    }
};

// ------------------------------------------------------------------
// Log event processing
// ------------------------------------------------------------------

struct LogEvent {
    std::chrono::system_clock::time_point timestamp;
    std::string service;
    Severity severity;
    std::string message;
};

class LogAnalyzer {
private:
    std::vector<LogEvent> events;

public:
    void ingest(LogEvent event) {
        if (event.service.empty() ||
            event.message.empty() ||
            event.message.size() > 8192) {
            throw std::invalid_argument("Invalid log event.");
        }

        events.push_back(std::move(event));
    }

    std::map<std::string, std::size_t> count_by_service() const {
        std::map<std::string, std::size_t> counts;

        for (const auto& event : events) {
            ++counts[event.service];
        }

        return counts;
    }

    std::size_t critical_count() const {
        return std::count_if(
            events.begin(),
            events.end(),
            [](const LogEvent& event) {
                return event.severity == Severity::Critical;
            }
        );
    }

    std::vector<LogEvent> failures() const {
        std::vector<LogEvent> result;

        std::copy_if(
            events.begin(),
            events.end(),
            std::back_inserter(result),
            [](const LogEvent& event) {
                return event.severity == Severity::Critical ||
                       event.severity == Severity::Warning;
            }
        );

        return result;
    }
};

// ------------------------------------------------------------------
// Network dependencies
// ------------------------------------------------------------------

struct NetworkEndpoint {
    std::string hostname;
    std::uint16_t port;
    bool dns_resolved;
    bool tcp_reachable;
    double latency_ms;
};

class NetworkRegistry {
private:
    std::map<std::string, NetworkEndpoint> endpoints;

    static std::string key(
        const std::string& hostname,
        std::uint16_t port
    ) {
        return hostname + ":" + std::to_string(port);
    }

public:
    void record(NetworkEndpoint endpoint) {
        if (endpoint.hostname.empty() ||
            endpoint.hostname.size() > 253 ||
            endpoint.port == 0 ||
            endpoint.latency_ms < 0) {
            throw std::invalid_argument("Invalid endpoint.");
        }

        endpoints[key(endpoint.hostname, endpoint.port)] =
            std::move(endpoint);
    }

    bool available(
        const std::string& hostname,
        std::uint16_t port
    ) const {
        auto iterator = endpoints.find(key(hostname, port));

        return iterator != endpoints.end() &&
               iterator->second.dns_resolved &&
               iterator->second.tcp_reachable;
    }

    std::vector<NetworkEndpoint> all() const {
        std::vector<NetworkEndpoint> result;

        for (const auto& entry : endpoints) {
            result.push_back(entry.second);
        }

        return result;
    }
};

// ------------------------------------------------------------------
// Operational checks and governance
// ------------------------------------------------------------------

struct OperationalCheck {
    std::string name;
    CheckState state;
    std::string details;
};

struct DeploymentPolicy {
    bool require_all_services_active = true;
    bool require_network_available = true;
    bool require_no_critical_logs = true;
    bool require_process_capacity = true;
    std::uint64_t maximum_memory_kb = 2ULL * 1024 * 1024;
};

struct DeploymentResult {
    OperationStatus status;
    std::vector<OperationalCheck> checks;
};

class GovernanceEngine {
public:
    static DeploymentResult evaluate(
        const ProcessRegistry& processes,
        const ServiceRegistry& services,
        const NetworkRegistry& network,
        const LogAnalyzer& logs,
        const DeploymentPolicy& policy,
        const std::string& required_endpoint,
        std::uint16_t required_port
    ) {
        DeploymentResult result{
            OperationStatus::Allowed,
            {}
        };

        auto add_check = [&result](
            std::string name,
            bool passed,
            std::string details
        ) {
            result.checks.push_back({
                std::move(name),
                passed ? CheckState::Passed : CheckState::Failed,
                std::move(details)
            });

            if (!passed) {
                result.status = OperationStatus::Denied;
            }
        };

        bool services_ok = true;

        for (const Service& service : services.all()) {
            if (policy.require_all_services_active &&
                service.state != ServiceState::Active) {
                services_ok = false;
            }

            if (!services.dependencies_active(service.name)) {
                services_ok = false;
            }
        }

        add_check(
            "service_health",
            services_ok,
            services_ok
                ? "All registered services and dependencies are active."
                : "One or more services or dependencies are unhealthy."
        );

        const bool memory_ok =
            processes.total_memory_kb() <= policy.maximum_memory_kb;

        add_check(
            "process_memory",
            !policy.require_process_capacity || memory_ok,
            "Observed process memory: " +
                std::to_string(processes.total_memory_kb()) + " kB"
        );

        const bool network_ok =
            network.available(required_endpoint, required_port);

        add_check(
            "network_connectivity",
            !policy.require_network_available || network_ok,
            network_ok
                ? "Required endpoint is reachable."
                : "Required endpoint is unavailable."
        );

        const bool logs_ok = logs.critical_count() == 0;

        add_check(
            "critical_logs",
            !policy.require_no_critical_logs || logs_ok,
            "Critical log events: " +
                std::to_string(logs.critical_count())
        );

        return result;
    }
};

// ------------------------------------------------------------------
// Shell automation representation
// ------------------------------------------------------------------

class ShellScriptPolicy {
public:
    static bool validate(const std::string& script) {
        if (script.empty() || script.size() > 100000) {
            return false;
        }

        const std::vector<std::string> required = {
            "#!/usr/bin/env bash",
            "set -Eeuo pipefail"
        };

        for (const auto& marker : required) {
            if (script.find(marker) == std::string::npos) {
                return false;
            }
        }

        return true;
    }
};

// ------------------------------------------------------------------
// Demonstration
// ------------------------------------------------------------------

void run_demo() {
    ProcessRegistry processes;

    processes.add({
        101, 1, "nginx", "S", 85000, 24
    });

    processes.add({
        202, 1, "postgres", "S", 320000, 38
    });

    processes.add({
        303, 202, "postgres-worker", "R", 95000, 16
    });

    ServiceRegistry services;

    services.register_service({
        "postgresql",
        ServiceState::Active,
        true,
        {},
        "PostgreSQL database service"
    });

    services.register_service({
        "nginx",
        ServiceState::Active,
        true,
        {},
        "HTTP reverse proxy"
    });

    services.register_service({
        "backend-api",
        ServiceState::Active,
        true,
        {"postgresql", "nginx"},
        "Backend application"
    });

    PermissionSet file_permissions;
    file_permissions.owner_read = true;
    file_permissions.owner_write = true;
    file_permissions.group_read = true;

    FileObject application_config{
        "/etc/backend/application.conf",
        1000,
        2000,
        false,
        file_permissions
    };

    Principal backend_user{
        1000,
        2000,
        {},
        false
    };

    Principal unauthorized_user{
        2001,
        3000,
        {},
        false
    };

    std::cout << "Linux Backend Operations Engine\n\n";

    std::cout << "Process count: " << processes.size() << '\n';
    std::cout << "Total memory: "
              << processes.total_memory_kb() << " kB\n";

    std::cout << "\nTop processes:\n";

    for (const auto& process :
         processes.largest_memory_consumers(3)) {
        std::cout << process.pid << " "
                  << process.name << " "
                  << process.memory_kb << " kB\n";
    }

    std::cout << "\nPermissions:\n";

    std::cout << "Mode: "
              << std::oct
              << PermissionEngine::to_octal(file_permissions)
              << std::dec << '\n';

    std::cout << "Backend user can write: "
              << std::boolalpha
              << PermissionEngine::allowed(
                    backend_user,
                    application_config,
                    PermissionAction::Write
                 ) << '\n';

    std::cout << "Unauthorized user can write: "
              << PermissionEngine::allowed(
                    unauthorized_user,
                    application_config,
                    PermissionAction::Write
                 ) << '\n';

    NetworkRegistry network;

    network.record({
        "database.internal",
        5432,
        true,
        true,
        2.45
    });

    network.record({
        "cache.internal",
        6379,
        true,
        false,
        0
    });

    LogAnalyzer logs;

    const auto now = std::chrono::system_clock::now();

    logs.ingest({
        now,
        "backend-api",
        Severity::Info,
        "Application started."
    });

    logs.ingest({
        now,
        "backend-api",
        Severity::Critical,
        "Database connection pool exhausted."
    });

    DeploymentPolicy policy;

    DeploymentResult result = GovernanceEngine::evaluate(
        processes,
        services,
        network,
        logs,
        policy,
        "database.internal",
        5432
    );

    std::cout << "\nDeployment eligibility: "
              << to_string(result.status) << '\n';

    for (const auto& check : result.checks) {
        std::cout << check.name << ": "
                  << to_string(check.state)
                  << " - " << check.details << '\n';
    }

    std::cout << "\nLog events by service:\n";

    for (const auto& entry : logs.count_by_service()) {
        std::cout << entry.first << ": "
                  << entry.second << '\n';
    }

    std::cout << "\nCritical log count: "
              << logs.critical_count() << '\n';

    std::cout << "\nNetwork endpoint availability:\n";

    for (const auto& endpoint : network.all()) {
        std::cout << endpoint.hostname << ":"
                  << endpoint.port << " "
                  << (endpoint.tcp_reachable ? "REACHABLE" : "UNREACHABLE")
                  << '\n';
    }

    const std::string valid_script =
        "#!/usr/bin/env bash\n"
        "set -Eeuo pipefail\n"
        "echo health-check\n";

    std::cout << "\nShell script policy: "
              << (ShellScriptPolicy::validate(valid_script)
                    ? "VALID" : "INVALID")
              << '\n';
}

// ------------------------------------------------------------------
// Tests
// ------------------------------------------------------------------

void run_tests() {
    ProcessRegistry registry;

    registry.add({
        100, 1, "test-service", "S", 1000, 5
    });

    if (!registry.find(100).has_value()) {
        throw std::runtime_error("Process lookup test failed.");
    }

    if (registry.total_memory_kb() != 1000) {
        throw std::runtime_error("Memory aggregation test failed.");
    }

    PermissionSet permissions;
    permissions.owner_read = true;

    FileObject file{
        "/tmp/test",
        1000,
        1000,
        false,
        permissions
    };

    Principal user{
        1000,
        1000,
        {},
        false
    };

    if (!PermissionEngine::allowed(
            user, file, PermissionAction::Read)) {
        throw std::runtime_error("Permission test failed.");
    }

    if (PermissionEngine::allowed(
            user, file, PermissionAction::Write)) {
        throw std::runtime_error("Permission denial test failed.");
    }

    LogAnalyzer analyzer;

    analyzer.ingest({
        std::chrono::system_clock::now(),
        "test",
        Severity::Critical,
        "Failure"
    });

    if (analyzer.critical_count() != 1) {
        throw std::runtime_error("Log analysis test failed.");
    }

    if (ShellScriptPolicy::validate("echo invalid")) {
        throw std::runtime_error("Shell validation test failed.");
    }

    std::cout << "All C++17 tests passed.\n";
}

} // namespace linux_backend

// ------------------------------------------------------------------
// Entry point
// ------------------------------------------------------------------

int main(int argc, char* argv[]) {
    try {
        if (argc > 1 && std::string(argv[1]) == "test") {
            linux_backend::run_tests();
        } else {
            linux_backend::run_demo();
        }

        return 0;
    } catch (const std::exception& error) {
        std::cerr << "Operational error: "
                  << error.what() << '\n';

        return 1;
    }
}
