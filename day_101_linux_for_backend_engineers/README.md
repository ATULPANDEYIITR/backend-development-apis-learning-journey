# Linux for Backend Engineers

## 1. Linux operating environment

Linux is an operating system widely used to run backend applications, databases, reverse proxies, message brokers, containers, and infrastructure services.

Backend engineers interact with Linux through the shell, system utilities, system calls, configuration files, service managers, and network interfaces.

The Linux implementations in this project cover six connected operational areas:

| Area | Engineering responsibility |
|---|---|
| Processes | Inspect and understand running applications |
| Permissions | Control access to files and directories |
| Services | Manage long-running application processes |
| Logs | Investigate application and system failures |
| Networking | Diagnose communication between services |
| Shell scripting | Automate repeatable operational tasks |

The five implementations approach these responsibilities differently:

- Python provides a structured operational diagnostics toolkit.
- JavaScript provides asynchronous monitoring and event-driven operations.
- C++17 implements a resource and operational-governance engine.
- Java 17 models enterprise infrastructure and policy evaluation.
- PostgreSQL provides persistent infrastructure inventory, operational history, and reporting.

## 2. Linux architecture and backend execution

A Linux backend application interacts with several operating-system components.

`
Backend Application
        |
        v
System Calls and Runtime
        |
        v
Linux Kernel
        |
        +---- Process Scheduler
        |
        +---- Virtual Memory
        |
        +---- File Systems
        |
        +---- Network Stack
        |
        +---- Device Drivers
        |
        v
Hardware


The kernel manages system resources. User-space programs request operating-system services through system calls.

Examples include:
Operation	Linux mechanism
Create a process	fork, clone, execve
Terminate a process	exit, kill
Read a file	open, read
Change permissions	chmod
Create a network connection	socket, connect
Wait for process completion	wait, waitpid

Backend engineers generally interact with these mechanisms through language runtimes and system utilities rather than directly issuing system calls.
Linux filesystem structure
Directory	Purpose
/etc	System and application configuration
/var	Variable data, logs, and application state
/var/log	System and application logs
/home	User home directories
/tmp	Temporary files
/usr/bin	User commands
/usr/sbin	Administrative commands
/proc	Process and kernel information
/sys	Kernel device and subsystem information
/run	Runtime state and sockets
/opt	Optional application installations

The /proc filesystem exposes kernel-maintained information through virtual files. It is not an ordinary persistent filesystem.

The Python and JavaScript implementations use /proc to inspect process information.
3. Process management
3.1 Process fundamentals
A process is an executing program with its own process context.

Important process attributes include:
- PID: Process identifier.
- PPID: Parent process identifier.
- UID: User identity.
- GID: Group identity.
- State: Current execution state.
- Memory: Resident and virtual memory usage.
- File descriptors: Open files, sockets, pipes, and other resources.
- Threads: Execution units within the process.
Linux assigns a PID to each process within its PID namespace.

A process can have multiple threads, and multiple processes can execute the same application.
3.2 Process lifecycle
Process Creation
       |
       v
     Ready
       |
       v
    Running
       |
       +------> Sleeping
       |            |
       |            v
       +<------- Running
       |
       +------> Stopped
       |
       +------> Terminated
                    |
                    v
                  Zombie
                    |
                    v
                 Reaped


A zombie process has terminated but still has an entry in the process table because its parent has not collected its exit status.

A process in an uninterruptible sleep state is commonly waiting for kernel operations, often involving I/O.
3.3 Process inspection commands
Command	Purpose
ps aux	Display running processes
ps -ef	Display processes in full format
top	Interactive process monitoring
htop	Enhanced process monitoring, when installed
pgrep nginx	Find process IDs by name
pstree	Display process hierarchy
pidof nginx	Find process IDs by executable name
free -h	Display memory information
uptime	Display system uptime and load averages
lsof -p 1234	Inspect files opened by a process
lsof -i	Inspect network-related open files

3.4 Signals
Signals provide a mechanism for communicating with processes.
Signal	Purpose
SIGTERM	Request graceful termination
SIGKILL	Force termination
SIGHUP	Conventionally request configuration reload
SIGINT	Interrupt a process
SIGSTOP	Stop a process
SIGCONT	Resume a stopped process

SIGKILL cannot be caught or ignored.

Graceful termination should generally be attempted before forced termination.

A backend service should handle termination signals by stopping incoming work, completing or cancelling outstanding requests, releasing resources, and exiting within its shutdown deadline.
3.5 Process implementation decisions
Python

ProcessManager reads /proc/<pid>/status and extracts process attributes. It tolerates processes disappearing during inspection because process termination can occur between directory enumeration and file reading.

Its memory report uses resident memory in kilobytes.

send_signal() uses Python's operating-system interface rather than constructing a shell command.

JavaScript

ProcessMonitor uses asynchronous file operations and Promise.allSettled() to collect process information.

allSettled() is useful because a process may disappear during a monitoring cycle. One unavailable process does not invalidate the entire report.

C++17

ProcessRegistry stores process records in an unordered map. PID lookup has average constant-time complexity.

The memory-consumer report sorts records by resident memory. Its sorting complexity is \(O(n\log n)\).

Java 17

ProcessRepository uses a synchronized, ordered map to provide consistent process inventory operations.

Its memory aggregation uses stream operations and overflow-aware arithmetic.
4. Linux permissions and ownership
4.1 Unix permission model
Linux permissions determine which operations users can perform on filesystem objects.

The traditional permission categories are:
1. Owner
2. Group
3. Others
Each category has three basic permission bits:
- Read (r)
- Write (w)
- Execute (x)
Example:

-rwxr-xr--

This represents:
Category	Permission
Owner	Read, write, execute
Group	Read, execute
Others	Read only

4.2 Octal permissions
Permissions are commonly represented using octal notation.
Permission	Numeric value
Read	4
Write	2
Execute	1
Read + write	6
Read + execute	5
Read + write + execute	7

Common permission modes:
Mode	Meaning
600	Owner read and write
640	Owner read/write, group read
644	Owner read/write, others read
700	Owner full access
750	Owner full access, group read/execute
755	Owner full access, group and others read/execute
770	Owner and group full access
777	Everyone full access

The first three digits represent owner, group, and others.

A fourth digit, when present, represents special permission bits.
4.3 Special permission bits
Bit	Name	Purpose
4000	SUID	Execute using the file owner's effective identity
2000	SGID	Group-related execution or directory inheritance behavior
1000	Sticky	Restricts deletion and renaming in shared directories

The sticky bit is commonly used on shared temporary directories.
4.4 Ownership commands
Command	Purpose
whoami	Display current username
id	Display user and group identities
groups	Display group memberships
stat file.txt	Inspect file metadata
ls -l	Display permissions and ownership
chmod 640 file.txt	Change permissions
chown user file.txt	Change owner
chgrp group file.txt	Change group
umask	Display or change default permission mask
getfacl file.txt	Inspect access-control lists

4.5 Permission evaluation
For ordinary Unix discretionary access control, the kernel evaluates the applicable owner, group, or other permission class.

The owner class takes precedence over the group class.

A user's supplementary group memberships can grant access through a file's group permissions.

The C++17 implementation models supplementary groups explicitly. The Java implementation models principal identities and POSIX permission categories.

The SQL permission function deliberately implements a simplified owner, primary-group, and others model. It does not evaluate supplementary groups, ACLs, capabilities, SELinux, or AppArmor.
4.6 Backend security implications
Configuration files containing credentials should not be readable by unrelated users.

A common permission choice is 600 for sensitive files owned by the application account.

Directories require execute permission for traversal. A user may therefore be unable to access a file even when that file's own permission bits appear sufficient.

Permission checks should account for:
- Ownership.
- Primary and supplementary groups.
- Directory traversal.
- Symbolic links.
- ACLs.
- Effective user identity.
- SELinux or AppArmor restrictions.
The Python and JavaScript implementations reject symbolic-link targets during their permission-changing operations to reduce unsafe path handling.
5. Linux services and systemd
5.1 What is a service?
A service is a background application or system component that provides functionality independently of an interactive terminal session.

Examples include:
- Nginx reverse proxy.
- PostgreSQL database.
- Redis cache.
- Backend API.
- SSH server.
- Background job workers.
A service may run as one process or manage multiple processes.
5.2 systemd
systemd is a system and service manager used by many Linux distributions.

It manages service startup, shutdown, dependencies, execution environments, and service state.

Service definitions are generally stored in unit files.

Common locations include:
- /etc/systemd/system
- /usr/lib/systemd/system
- /lib/systemd/system
5.3 Service commands
Command	Operation
systemctl status nginx	Inspect service
systemctl start nginx	Start service
systemctl stop nginx	Stop service
systemctl restart nginx	Restart service
systemctl reload nginx	Request configuration reload
systemctl enable nginx	Enable startup at boot
systemctl disable nginx	Disable startup at boot
systemctl is-active nginx	Check active state
systemctl list-units --type=service	List service units
systemctl daemon-reload	Reload unit definitions

5.4 Service states
State	Meaning
Active	Service is running
Inactive	Service is not running
Failed	Service entered a failure state
Activating	Service is starting
Deactivating	Service is stopping

An enabled service is configured to start automatically under the relevant boot target or dependency conditions.

Enabled and active are different properties. A service can be enabled but currently inactive.
5.5 Service dependencies
Backend services often depend on other services.

Example:
Backend API
    |
    +---- PostgreSQL
    |
    +---- Redis
    |
    +---- Nginx


If PostgreSQL is unavailable, the backend application may be unable to process database-dependent requests.

The C++ and Java implementations model dependencies explicitly and evaluate whether required dependencies are active.

The PostgreSQL implementation stores dependency relationships in service_dependencies.

The database trigger prevents a dependency relationship from connecting services belonging to different hosts.
5.6 Service lifecycle and production behavior
A production service should have:
- A dedicated execution identity.
- Restricted filesystem permissions.
- Defined startup dependencies.
- Appropriate restart behavior.
- Resource limits.
- Structured logs.
- Health checks.
- Graceful shutdown behavior.
A successful systemctl start operation does not necessarily establish application readiness. Application-level health checks are still required.
6. Linux logging and troubleshooting
6.1 Why logs matter
Logs provide evidence about application behavior and infrastructure failures.

Backend engineers use them to investigate:
- Application exceptions.
- Authentication failures.
- Database connection failures.
- Network timeouts.
- Memory exhaustion.
- Service startup failures.
- Configuration errors.
- Permission problems.
6.2 Linux logging systems
Two common logging mechanisms are:

systemd journal

The systemd journal collects structured system and service logs.

Traditional log files

Applications and system services may write logs into files under /var/log.

Common files include:
File	Typical purpose
/var/log/syslog	General system messages on some distributions
/var/log/messages	General system messages on some distributions
/var/log/auth.log	Authentication activity on some distributions
/var/log/secure	Security-related events on some distributions
/var/log/kern.log	Kernel messages on some distributions

File locations depend on the Linux distribution and logging configuration.
6.3 journalctl commands
Command	Purpose
journalctl	Display journal
journalctl -u nginx	Display service logs
journalctl -f	Follow new entries
journalctl -n 100	Display recent entries
journalctl -p err	Filter by error priority
journalctl --since today	Filter by time
journalctl -b	Display current boot logs
journalctl -u nginx -f	Follow a service's logs

6.4 Log severity
Severity	Meaning
DEBUG	Detailed diagnostic information
INFO	Normal application activity
WARNING	Unexpected but potentially recoverable condition
ERROR	Failed operation
CRITICAL	Serious failure requiring immediate attention

A useful structured log record contains:
- Timestamp.
- Service name.
- Severity.
- Message.
- Request or trace identifier.
- Error code.
- Relevant operational context.
Sensitive credentials, access tokens, private keys, and session cookies should never be written to logs.
6.5 Log analysis implementation
The Python and JavaScript implementations search for common failure patterns and return a bounded sample of matching entries.

They read a limited portion of a log file to avoid uncontrolled memory consumption.

The C++ implementation stores structured log events and calculates:
- Events per service.
- Critical-event count.
- Warning and critical-event collections.
The Java implementation uses immutable log records and stream-based aggregation.

PostgreSQL stores log events in log_events and provides log_severity_report for aggregation.

For high-volume production environments, log retention, partitioning, indexing, ingestion throughput, and access control must be considered.
7. Linux networking
7.1 Backend networking fundamentals
A backend application communicates with other components using network protocols.

A typical request path is:
Client
  |
  v
DNS Resolution
  |
  v
Network Interface
  |
  v
TCP Connection
  |
  v
Nginx
  |
  v
Backend API
  |
  v
PostgreSQL


Important concepts include:
- IP address.
- Subnet.
- Default gateway.
- DNS.
- TCP.
- UDP.
- Port.
- Socket.
- Listening socket.
- Firewall.
- Routing table.
- Connection timeout.
7.2 Common network commands
Command	Purpose
ip addr	Display network interfaces and addresses
ip route	Display routing information
ip link	Display network interfaces
ss -lntup	Inspect listening sockets
ss -ant	Display TCP connections
ping hostname	Test ICMP reachability
getent hosts hostname	Resolve host information
dig hostname	Perform DNS queries, when installed
curl -I URL	Inspect HTTP response headers
traceroute hostname	Inspect network path, when installed
nc -vz host 5432	Test TCP connectivity, when installed

7.3 DNS resolution
DNS maps domain names to network addresses.

A backend service might use:

database.internal

The application resolves this hostname before attempting a network connection.

DNS failures and TCP failures are different problems.

A hostname may resolve correctly while the destination port is unreachable.
7.4 TCP connectivity
A TCP connection requires a successful connection establishment between the client and server.

Common failure conditions include:
Failure	Possible cause
Connection refused	No listener or explicit rejection
Connection timed out	Firewall, routing, or unreachable destination
DNS failure	Name resolution problem
Network unreachable	Routing or interface problem
Permission denied	Local security or privilege restriction

A successful TCP connection does not establish that an HTTP endpoint or database is functioning correctly.

Application-level checks should follow transport-level checks.
7.5 Socket monitoring
A socket is an operating-system communication endpoint.

ss -lntup helps identify listening TCP and UDP sockets and, when permitted, their associated processes.

The JavaScript implementation uses Node.js networking APIs for DNS resolution and TCP connection checks.

The C++ and Java implementations maintain network endpoint observations and use them as inputs to operational policy evaluation.

The PostgreSQL implementation stores endpoint configuration and historical network-check results.
8. Shell scripting and automation
8.1 Shell fundamentals
A shell is a command interpreter that provides an interface between users, applications, and operating-system services.

Bash is widely used for Linux administration and backend automation.

A shell script can automate:
- Service health checks.
- Log collection.
- Backup operations.
- Deployment preparation.
- Disk monitoring.
- Application startup.
- Scheduled maintenance.
- Failure notifications.
8.2 Essential shell concepts
Concept	Purpose
Variables	Store values
Positional parameters	Receive script arguments
Functions	Organize reusable logic
Conditions	Control execution
Loops	Repeat operations
Exit codes	Communicate success or failure
Pipes	Connect command output
Redirection	Control input and output
Environment variables	Configure processes
Traps	Handle signals and cleanup

8.3 Exit codes
Conventionally, exit code 0 indicates success.

A nonzero exit code indicates an unsuccessful operation or another condition defined by the application.

Shell automation should check command results rather than assuming successful execution.
8.4 Strict shell execution
The scripts generated by the Python, JavaScript, and Java implementations use:
- set -e: Exit when an unhandled command failure occurs.
- set -u: Treat unset variables as errors.
- set -o pipefail: Preserve pipeline failures.
- set -E: Improve error-trap inheritance behavior.
Together, set -Eeuo pipefail provides stricter failure handling.

It does not eliminate the need for explicit checks. Some commands are expected to return nonzero status during normal operation, so those commands should be handled deliberately.
8.5 Shell script security
Operational scripts should:
- Quote variable expansions.
- Avoid constructing commands from untrusted input.
- Validate user-supplied arguments.
- Avoid unnecessary root execution.
- Use restrictive file permissions.
- Handle signals and temporary files.
- Avoid printing credentials.
- Return meaningful exit codes.
Shell commands should not be assembled by concatenating untrusted input into command strings.
9. Python implementation architecture
The Python application uses standard-library modules and a class-based architecture.
Component	Responsibility
LinuxCommandRunner	Validated system command execution
ProcessManager	Process inspection and signal delivery
PermissionManager	Filesystem permission inspection and updates
ServiceManager	systemd service inspection and operations
LogAnalyzer	Log-file and journal analysis
NetworkManager	DNS and TCP connectivity
SystemDiagnostics	System-level information
ShellScriptManager	Creation of health-check scripts

The CLI uses argparse to provide distinct operational commands.

Error handling uses a custom OperationError exception.

The toolkit also includes assertions for basic validation tests.
Python design considerations
- /proc is treated as dynamic data.
- Processes may terminate during inspection.
- Command execution uses argument arrays.
- Shell execution is disabled.
- Log reading has a configurable size limit.
- Permission updates reject symbolic links.
- Network checks use connection timeouts.
The script is designed as an operational learning toolkit, not a replacement for a complete production monitoring agent.
10. JavaScript implementation architecture
The JavaScript implementation emphasizes asynchronous operations and event-driven monitoring.
Component	Responsibility
CommandExecutor	Safe subprocess execution
OperationsBus	Event distribution
ProcessMonitor	Asynchronous process inspection
PermissionInspector	Permission inspection and updates
ServiceManager	systemd operations
LogProcessor	Log analysis
NetworkInspector	DNS, TCP, and listening-socket inspection
SystemInformation	Host information
ShellScriptBuilder	Health-check script creation
InteractiveConsole	Interactive operations

Event-driven architecture
The OperationsBus publishes operational events.

The implemented event categories include:
- service:changed
- process:inspected
- network:checked
- operation:failed
This separates operational work from event reporting.
Asynchronous execution
Node.js uses promises for filesystem, process, and network operations.

Promise.allSettled() allows multiple process inspections to complete independently.

A failure affecting one process does not automatically terminate the entire monitoring operation.

The subprocess implementation uses spawn() with shell: false, a restricted executable list, and bounded execution time.
11. C++17 operational governance architecture
The C++ implementation uses explicit domain objects and a policy-evaluation engine.
Component	Responsibility
ProcessRegistry	Process inventory and memory aggregation
PermissionEngine	User and file permission evaluation
ServiceRegistry	Service state and dependencies
LogAnalyzer	Structured log analysis
NetworkRegistry	Network dependency observations
GovernanceEngine	Operational eligibility
ShellScriptPolicy	Basic shell-script validation

Domain modeling
The implementation uses enumerations for:
- Service state.
- Check state.
- Severity.
- Permission action.
- Operational status.
The registries maintain operational state separately from policy evaluation.
Eligibility evaluation
The governance engine checks:
1. Service availability.
2. Service dependency health.
3. Process memory consumption.
4. Required network endpoint availability.
5. Critical log events.
Each condition creates an individual operational check.

The final result is allowed only when all required conditions pass.
Complexity
Operation	Expected complexity
Process lookup	Average \(O(1)\)
Process registration	Average \(O(1)\)
Top process sorting	\(O(n\log n)\)
Memory aggregation	\(O(n)\)
Service lookup	\(O(\log n)\)
Log aggregation	\(O(n\log k)\) with ordered-map grouping
Governance evaluation	\(O(p+s+d+l+e)\)

Here:
- \(p\) = process count.
- \(s\) = service count.
- \(d\) = dependency count.
- \(l\) = log-event count.
- \(e\) = network endpoint count.
The in-memory model is useful for operational reasoning but does not communicate with the actual Linux kernel.
12. Java 17 enterprise architecture
The Java implementation uses records, enums, immutable collections, services, and explicit state transitions.
Domain model
Component	Responsibility
ProcessRecord	Immutable process information
ServiceRecord	Service configuration and state
LogRecord	Structured log event
NetworkEndpoint	Network dependency
FileSecurity	File permission information
Principal	User and group identity
OperationalCheck	Individual policy result
GovernanceResult	Final eligibility decision

Service transitions
The ServiceRegistry checks dependencies before allowing a service to transition to the active state.

This prevents the modeled application service from becoming active while required dependencies are unavailable.
Immutable data
Java records provide compact immutable domain structures.

List.copyOf() and Set.copyOf() prevent callers from modifying collections through returned references.
Concurrency
The process, service, and log repositories synchronize their shared-state operations.

The network service also exposes an asynchronous TCP-check method using CompletableFuture.

The synchronization model is intentionally simple. A large-scale monitoring platform would need more advanced concurrency, batching, backpressure, and persistence strategies.
13. PostgreSQL infrastructure data model
The database implementation provides a relational representation of Linux infrastructure.
Entity relationships
Hosts
 |
 +---- System Users
 |        |
 |        +---- User Group Memberships
 |
 +---- Processes
 |        |
 |        +---- Process Snapshots
 |
 +---- Filesystem Objects
 |        |
 |        +---- Permission Audit
 |
 +---- Services
 |        |
 |        +---- Service Dependencies
 |        |
 |        +---- Service State History
 |
 +---- Log Events
 |
 +---- Network Endpoints
 |        |
 |        +---- Network Checks
 |
 +---- Shell Scripts
 |        |
 |        +---- Script Executions
 |
 +---- Operational Evaluations


Database table responsibilities
Table	Responsibility
hosts	Linux machine inventory
system_users	User identities
system_groups	Group identities
user_group_memberships	Supplementary group relationships
processes	Process inventory
process_snapshots	Resource observations
filesystem_objects	File metadata and permissions
permission_audit	Access-decision history
services	systemd service inventory
service_dependencies	Service dependency relationships
service_state_history	State transition history
log_events	Structured operational logs
network_endpoints	Network dependency configuration
network_checks	Connectivity history
shell_scripts	Script inventory and approval
script_executions	Script execution audit
operational_policies	Operational evaluation rules
operational_evaluations	Eligibility results

Database integrity
Primary keys identify individual records.

Foreign keys maintain relationships between infrastructure entities.

Unique constraints prevent duplicate hostnames, process identifiers within a host, service names within a host, and filesystem paths within a host.

Check constraints validate numeric ranges and supported operational states.

Indexes support frequently used host, timestamp, severity, process-memory, and service-state queries.
Historical process observations
The processes table contains the current process inventory.

The process_snapshots table stores resource measurements over time.

This separation avoids overwriting historical observations when new measurements arrive.

The process_memory_report view retrieves the most recent measurement for each process.
Service history
The record_service_state_change() trigger records changes in service state.

The service_state_history table preserves previous and current states.

This provides an audit trail without requiring every application operation to manually insert a history record.
Operational eligibility
The evaluate_host() function evaluates a host against a selected operational policy.

It considers:
- Service states.
- Failed-service limits.
- Recent critical logs.
- Required network connectivity.
- Latest process memory measurements.
The function stores its evaluation result and supporting measurements in operational_evaluations.

The JSONB report preserves structured evaluation details.
Transaction management
The SQL script demonstrates:
- Transaction boundaries.
- Savepoints.
- Commit.
- Rollback.
Transactions are important when multiple database changes represent one logical operational action.

A rollback reverses database changes within the transaction. It cannot reverse an external Linux operation that has already occurred.
14. Operational workflows
Workflow A: Investigating a slow backend service
Application latency increases
          |
          v
Inspect running processes
          |
          v
Check CPU and memory
          |
          v
Inspect service state
          |
          v
Read application logs
          |
          v
Check database connectivity
          |
          v
Identify failure source


The process, service, log, and network modules provide separate diagnostic observations.

No single measurement establishes the cause of an application performance problem.
Workflow B: Investigating a permission failure
Application cannot read configuration
          |
          v
Inspect file metadata
          |
          v
Identify process UID and groups
          |
          v
Evaluate applicable permission class
          |
          v
Check directory traversal permissions
          |
          v
Check ACL and security policies
          |
          v
Correct access configuration


Permission changes should follow an explicit access requirement rather than granting broad access.
Workflow C: Diagnosing database connectivity
Backend API
     |
     v
Resolve database hostname
     |
     v
Check destination IP
     |
     v
Test TCP port 5432
     |
     v
Inspect database service
     |
     v
Inspect database logs
     |
     v
Test application authentication
     |
     v
Verify query execution


DNS resolution, transport connectivity, service health, authentication, and query execution are separate diagnostic stages.
Workflow D: Automated health checks
Scheduled Execution
        |
        v
Run Shell Script
        |
        v
Check systemd service
        |
        v
Inspect filesystem capacity
        |
        v
Record exit status
        |
        v
Store execution audit
        |
        v
Evaluate operational policy


The shell implementations provide service and filesystem checks. The PostgreSQL schema provides the corresponding script-execution audit structure.
15. Operational security considerations
Linux operational tooling often runs with access to sensitive system information.

The following controls are important:
Risk	Control
Unauthorized process termination	Restrict signal operations
Excessive privileges	Use dedicated service accounts
Exposed credentials	Restrict configuration permissions
Command injection	Avoid shell-based command construction
Log data leakage	Redact secrets
Unrestricted file modifications	Validate paths and permission modes
Resource exhaustion	Bound timeouts and output sizes
Unauthorized service changes	Restrict systemd administration
Network exposure	Restrict listening interfaces and firewall rules
Audit manipulation	Restrict database modification privileges

The command allowlists in the implementations reduce accidental execution of unrelated commands.

They do not replace operating-system authorization, mandatory access controls, or administrative privilege restrictions.

The database schema is an operational data model. Its tables and functions require appropriate PostgreSQL roles and grants before use in a multi-user production environment.
16. Important technical limitations
Implementation	Limitation
Python	Uses Linux-specific /proc and systemd interfaces
JavaScript	Depends on Node.js and Linux utilities
C++17	Uses modeled operational records instead of live kernel collection
Java 17	Uses modeled infrastructure records and simplified identity handling
PostgreSQL	Stores observations but does not independently collect Linux metrics

Other limitations include:
- Process IDs can be reused.
- Process inspection is subject to race conditions.
- CPU utilization requires measurements over time.
- A process's resident memory is not the same as its total virtual memory.
- Unix permission bits do not represent every access-control mechanism.
- Service activation does not guarantee application readiness.
- A successful TCP connection does not guarantee application correctness.
- Log pattern matching can produce false positives and false negatives.
- Network observations can become stale.
- Operational eligibility is only as reliable as the underlying observations.
The PostgreSQL permission evaluator does not model supplementary groups or extended ACLs. Its root-user shortcut is simplified and should not be interpreted as a complete implementation of Linux access-control semantics.

The Java permission-inspection record also uses simplified numeric ownership values. Its permission representation is suitable for illustrating POSIX permission categories, not for establishing authoritative numeric ownership.
17. Execution and verification
Python
Requirements: Python 3.10 or later on Linux.

The script uses only standard-library modules.

Supported operations include:
- system
- processes
- process
- permissions
- service
- logs
- journal
- network
- shell-script
- test
JavaScript
Requirements: Node.js 20 or later on Linux.

The application uses CommonJS modules and Node.js standard libraries.

Supported operations include:
- system
- processes
- process
- permissions
- chmod
- service
- service-action
- logs
- journal
- network
- sockets
- shell-script
- console
- test
C++17
Requirements: A C++17-compatible compiler.

The program provides two execution modes:
- Default demonstration.
- test for automated assertions.
The demonstration models process resource usage, file permissions, service dependencies, network availability, log events, and operational eligibility.
Java 17
Requirements: Java 17 or later.

The program provides:
- Default enterprise operations demonstration.
- test for domain and state-transition assertions.
The implementation uses only standard Java libraries.
PostgreSQL
Requirements: PostgreSQL 15 or later.

The SQL script creates the linux_ops schema, its data model, constraints, indexes, triggers, functions, views, and sample operational records.

The evaluation function should be executed against hosts with complete operational observations. Missing process snapshots are treated as zero memory in the supplied model, so production ingestion must enforce snapshot freshness and completeness before relying on an eligibility decision.

The SQL script is intended for a dedicated learning database. Its schema creation, sample data, and operational functions should be reviewed before adaptation to an existing production database.
