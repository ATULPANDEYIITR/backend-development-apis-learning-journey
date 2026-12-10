#!/usr/bin/env python3
"""
Linux for Backend Engineers
Topics: processes, permissions, services, logs, networking, shell scripting.

A self-contained Linux diagnostic and operations toolkit.
Uses Python standard library only.
"""

from __future__ import annotations

import argparse
import json
import logging
import os
import platform
import re
import shutil
import signal
import socket
import subprocess
import sys
import time
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Any


# ---------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------

APP_NAME = "linux-backend-toolkit"
LOG_DIRECTORY = Path.home() / ".linux-backend-toolkit"
LOG_FILE = LOG_DIRECTORY / "operations.log"

LOG_DIRECTORY.mkdir(parents=True, exist_ok=True)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
    handlers=[
        logging.StreamHandler(),
        logging.FileHandler(LOG_FILE, encoding="utf-8"),
    ],
)

logger = logging.getLogger(APP_NAME)


class OperationError(Exception):
    """Raised when a Linux operation cannot be completed safely."""


class ServiceState(str, Enum):
    ACTIVE = "active"
    INACTIVE = "inactive"
    FAILED = "failed"
    UNKNOWN = "unknown"


@dataclass
class ProcessInfo:
    pid: int
    name: str
    state: str
    parent_pid: int
    memory_kb: int


@dataclass
class FilePermission:
    path: str
    mode: str
    owner_uid: int
    group_gid: int
    readable: bool
    writable: bool
    executable: bool


@dataclass
class ServiceInfo:
    name: str
    state: str
    description: str


@dataclass
class NetworkInfo:
    hostname: str
    addresses: list[str]
    port: int
    reachable: bool
    latency_ms: float | None


# ---------------------------------------------------------------------
# Command execution
# ---------------------------------------------------------------------

class LinuxCommandRunner:
    """Executes explicitly permitted system commands."""

    ALLOWED_COMMANDS = {
        "ps",
        "id",
        "uname",
        "uptime",
        "df",
        "free",
        "ss",
        "systemctl",
        "journalctl",
        "ip",
        "getent",
        "whoami",
    }

    @classmethod
    def execute(
        cls,
        command: list[str],
        timeout: int = 10,
    ) -> subprocess.CompletedProcess[str]:
        if not command:
            raise OperationError("Command cannot be empty.")

        executable = Path(command[0]).name

        if executable not in cls.ALLOWED_COMMANDS:
            raise OperationError(f"Command is not allowed: {executable}")

        if not shutil.which(command[0]):
            raise OperationError(f"Executable not found: {command[0]}")

        if timeout < 1 or timeout > 120:
            raise ValueError("Timeout must be between 1 and 120 seconds.")

        try:
            result = subprocess.run(
                command,
                capture_output=True,
                text=True,
                timeout=timeout,
                check=False,
                shell=False,
            )
        except subprocess.TimeoutExpired as exc:
            raise OperationError("Command execution timed out.") from exc
        except OSError as exc:
            raise OperationError(f"Execution failed: {exc}") from exc

        if result.returncode != 0:
            logger.warning(
                "Command failed: %s; exit=%s; stderr=%s",
                executable,
                result.returncode,
                result.stderr.strip()[:500],
            )

        return result


# ---------------------------------------------------------------------
# Process management
# ---------------------------------------------------------------------

class ProcessManager:

    @staticmethod
    def read_process(pid: int) -> ProcessInfo:
        if pid <= 0:
            raise ValueError("PID must be positive.")

        process_directory = Path("/proc") / str(pid)

        if not process_directory.is_dir():
            raise OperationError(f"Process {pid} does not exist.")

        try:
            status = {}

            for line in (process_directory / "status").read_text().splitlines():
                if ":" in line:
                    key, value = line.split(":", 1)
                    status[key] = value.strip()

            name = status.get("Name", "unknown")
            state = status.get("State", "unknown").split()[0]
            parent_pid = int(status.get("PPid", "0"))
            memory_text = status.get("VmRSS", "0 kB").split()[0]
            memory_kb = int(memory_text)

            return ProcessInfo(
                pid=pid,
                name=name,
                state=state,
                parent_pid=parent_pid,
                memory_kb=memory_kb,
            )

        except (OSError, ValueError, IndexError) as exc:
            raise OperationError(
                f"Unable to inspect process {pid}: {exc}"
            ) from exc

    @staticmethod
    def list_processes(limit: int = 20) -> list[ProcessInfo]:
        if not 1 <= limit <= 1000:
            raise ValueError("Limit must be between 1 and 1000.")

        processes = []

        for entry in Path("/proc").iterdir():
            if not entry.name.isdigit():
                continue

            try:
                processes.append(
                    ProcessManager.read_process(int(entry.name))
                )
            except (OperationError, ValueError):
                # Processes can terminate while /proc is being inspected.
                continue

        return sorted(
            processes,
            key=lambda process: process.memory_kb,
            reverse=True,
        )[:limit]

    @staticmethod
    def send_signal(pid: int, sig: signal.Signals) -> None:
        """Send a signal without executing a shell command."""

        if pid <= 1:
            raise ValueError("PID 1 and invalid PIDs cannot be targeted.")

        if pid == os.getpid():
            raise OperationError("The toolkit cannot signal itself.")

        if not isinstance(sig, signal.Signals):
            raise ValueError("Invalid signal.")

        try:
            os.kill(pid, sig)
            logger.info("Signal %s sent to PID %s", sig.name, pid)
        except ProcessLookupError as exc:
            raise OperationError("Process no longer exists.") from exc
        except PermissionError as exc:
            raise OperationError("Insufficient permission.") from exc


# ---------------------------------------------------------------------
# File permissions
# ---------------------------------------------------------------------

class PermissionManager:

    @staticmethod
    def inspect(path: str) -> FilePermission:
        target = Path(path)

        try:
            metadata = target.stat()
        except OSError as exc:
            raise OperationError(f"Cannot inspect {path}: {exc}") from exc

        mode = metadata.st_mode

        return FilePermission(
            path=str(target.resolve()),
            mode=oct(mode & 0o7777),
            owner_uid=metadata.st_uid,
            group_gid=metadata.st_gid,
            readable=os.access(target, os.R_OK),
            writable=os.access(target, os.W_OK),
            executable=os.access(target, os.X_OK),
        )

    @staticmethod
    def change_mode(path: str, mode: str) -> None:
        """Accept only explicit octal permission values."""

        if not re.fullmatch(r"0?[0-7]{3,4}", mode):
            raise ValueError("Permissions must be a three or four digit octal mode.")

        numeric_mode = int(mode, 8)

        if numeric_mode > 0o7777:
            raise ValueError("Permission mode exceeds supported range.")

        target = Path(path)

        if target.is_symlink():
            raise OperationError("Changing permissions through symlinks is prohibited.")

        if not target.exists():
            raise OperationError("Target does not exist.")

        try:
            os.chmod(target, numeric_mode, follow_symlinks=False)
            logger.info("Changed permissions for %s to %s", path, mode)
        except OSError as exc:
            raise OperationError(f"Permission update failed: {exc}") from exc


# ---------------------------------------------------------------------
# Service management
# ---------------------------------------------------------------------

class ServiceManager:

    @staticmethod
    def inspect(service_name: str) -> ServiceInfo:
        if not re.fullmatch(r"[A-Za-z0-9_.@:-]{1,128}", service_name):
            raise ValueError("Invalid service name.")

        result = LinuxCommandRunner.execute(
            ["systemctl", "show", service_name,
             "--property=ActiveState,Description"],
            timeout=10,
        )

        if result.returncode != 0:
            return ServiceInfo(
                name=service_name,
                state=ServiceState.UNKNOWN.value,
                description=result.stderr.strip() or "Service unavailable",
            )

        properties = {}

        for line in result.stdout.splitlines():
            if "=" in line:
                key, value = line.split("=", 1)
                properties[key] = value

        state = properties.get("ActiveState", "unknown")

        if state not in {"active", "inactive", "failed", "activating", "deactivating"}:
            state = "unknown"

        return ServiceInfo(
            name=service_name,
            state=state,
            description=properties.get("Description", ""),
        )

    @staticmethod
    def perform(service_name: str, action: str) -> None:
        """Service changes require an explicit action."""

        if not re.fullmatch(r"[A-Za-z0-9_.@:-]{1,128}", service_name):
            raise ValueError("Invalid service name.")

        if action not in {"start", "stop", "restart", "reload"}:
            raise ValueError("Unsupported service operation.")

        result = LinuxCommandRunner.execute(
            ["systemctl", action, service_name],
            timeout=30,
        )

        if result.returncode != 0:
            raise OperationError(
                f"Service operation failed: {result.stderr.strip()}"
            )

        logger.info("Service %s operation completed: %s", service_name, action)


# ---------------------------------------------------------------------
# Log analysis
# ---------------------------------------------------------------------

class LogAnalyzer:

    FAILURE_PATTERNS = (
        re.compile(r"\bERROR\b", re.IGNORECASE),
        re.compile(r"\bCRITICAL\b", re.IGNORECASE),
        re.compile(r"\bFAILED\b", re.IGNORECASE),
        re.compile(r"\bFATAL\b", re.IGNORECASE),
        re.compile(r"permission denied", re.IGNORECASE),
        re.compile(r"connection refused", re.IGNORECASE),
    )

    @classmethod
    def analyze_file(cls, path: str, max_bytes: int = 5_000_000) -> dict[str, Any]:
        target = Path(path)

        if max_bytes < 1 or max_bytes > 50_000_000:
            raise ValueError("Invalid log size limit.")

        try:
            with target.open("rb") as file:
                file.seek(0, os.SEEK_END)
                size = file.tell()

                if size > max_bytes:
                    file.seek(-max_bytes, os.SEEK_END)
                else:
                    file.seek(0)

                content = file.read(max_bytes).decode(
                    "utf-8",
                    errors="replace",
                )

        except OSError as exc:
            raise OperationError(f"Log access failed: {exc}") from exc

        lines = content.splitlines()

        failures = [
            line[:1000]
            for line in lines
            if any(pattern.search(line) for pattern in cls.FAILURE_PATTERNS)
        ]

        return {
            "path": str(target.resolve()),
            "total_lines": len(lines),
            "failure_count": len(failures),
            "failure_samples": failures[:20],
            "truncated": size > max_bytes,
        }

    @staticmethod
    def journal(service: str, lines: int = 50) -> str:
        if not re.fullmatch(r"[A-Za-z0-9_.@:-]{1,128}", service):
            raise ValueError("Invalid service name.")

        if not 1 <= lines <= 1000:
            raise ValueError("Line count must be between 1 and 1000.")

        result = LinuxCommandRunner.execute(
            [
                "journalctl",
                "-u", service,
                "-n", str(lines),
                "--no-pager",
                "-o", "short-iso",
            ],
            timeout=15,
        )

        if result.returncode != 0:
            raise OperationError(result.stderr.strip())

        return result.stdout


# ---------------------------------------------------------------------
# Networking
# ---------------------------------------------------------------------

class NetworkManager:

    @staticmethod
    def inspect(host: str, port: int, timeout: float = 3.0) -> NetworkInfo:
        if not 1 <= port <= 65535:
            raise ValueError("Port must be between 1 and 65535.")

        if not 0.1 <= timeout <= 30:
            raise ValueError("Timeout must be between 0.1 and 30 seconds.")

        if not host or len(host) > 253:
            raise ValueError("Invalid hostname.")

        start = time.perf_counter()

        try:
            addresses = sorted({
                item[4][0]
                for item in socket.getaddrinfo(
                    host,
                    port,
                    type=socket.SOCK_STREAM,
                )
            })

            with socket.create_connection(
                (host, port),
                timeout=timeout,
            ):
                latency = (time.perf_counter() - start) * 1000

            return NetworkInfo(
                hostname=host,
                addresses=addresses,
                port=port,
                reachable=True,
                latency_ms=round(latency, 2),
            )

        except socket.gaierror as exc:
            raise OperationError(f"DNS resolution failed: {exc}") from exc
        except (TimeoutError, OSError):
            return NetworkInfo(
                hostname=host,
                addresses=[],
                port=port,
                reachable=False,
                latency_ms=None,
            )


# ---------------------------------------------------------------------
# System diagnostics
# ---------------------------------------------------------------------

class SystemDiagnostics:

    @staticmethod
    def collect() -> dict[str, Any]:
        return {
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "hostname": socket.gethostname(),
            "platform": platform.platform(),
            "kernel": platform.release(),
            "python_version": platform.python_version(),
            "uid": os.getuid() if hasattr(os, "getuid") else None,
            "cpu_count": os.cpu_count(),
            "disk_usage": {
                "total_bytes": shutil.disk_usage("/").total,
                "used_bytes": shutil.disk_usage("/").used,
                "free_bytes": shutil.disk_usage("/").free,
            },
        }


# ---------------------------------------------------------------------
# Shell script generation
# ---------------------------------------------------------------------

class ShellScriptManager:

    @staticmethod
    def create_health_check(path: str) -> None:
        target = Path(path)

        if target.suffix != ".sh":
            raise ValueError("Health-check script must use .sh extension.")

        if target.exists():
            raise OperationError("Refusing to overwrite an existing script.")

        script = """#!/usr/bin/env bash
set -Eeuo pipefail

readonly SERVICE="${1:-nginx}"

log() {
    printf '[%s] %s\\n' "$(date -Is)" "$*"
}

if ! command -v systemctl >/dev/null 2>&1; then
    log "ERROR: systemctl is unavailable"
    exit 2
fi

if systemctl is-active --quiet "$SERVICE"; then
    log "Service $SERVICE is active"
else
    log "ERROR: Service $SERVICE is not active"
    exit 1
fi

if ! command -v df >/dev/null 2>&1; then
    log "ERROR: df is unavailable"
    exit 2
fi

df -h /
log "Health check completed"
"""

        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
        flags |= getattr(os, "O_NOFOLLOW", 0)

        descriptor = os.open(target, flags, 0o700)

        try:
            with os.fdopen(descriptor, "w", encoding="utf-8") as file:
                file.write(script)
                file.flush()
                os.fsync(file.fileno())
        except Exception:
            target.unlink(missing_ok=True)
            raise

        logger.info("Created shell script: %s", target)


# ---------------------------------------------------------------------
# Reporting
# ---------------------------------------------------------------------

def print_json(data: Any) -> None:
    print(json.dumps(data, indent=2, default=str))


def run_self_tests() -> None:
    assert ProcessManager.read_process(os.getpid()).pid == os.getpid()

    try:
        PermissionManager.change_mode("/nonexistent-toolkit-file", "888")
        raise AssertionError("Invalid permissions should fail.")
    except ValueError:
        pass

    try:
        NetworkManager.inspect("localhost", 70000)
        raise AssertionError("Invalid port should fail.")
    except ValueError:
        pass

    print("All self-tests passed.")


# ---------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------

def main() -> int:
    parser = argparse.ArgumentParser(
        description="Linux backend engineering diagnostics toolkit"
    )

    subparsers = parser.add_subparsers(dest="operation", required=True)

    subparsers.add_parser("system")
    subparsers.add_parser("processes")
    subparsers.add_parser("test")

    process_parser = subparsers.add_parser("process")
    process_parser.add_argument("pid", type=int)

    permission_parser = subparsers.add_parser("permissions")
    permission_parser.add_argument("path")

    permission_parser.add_argument("--chmod")

    service_parser = subparsers.add_parser("service")
    service_parser.add_argument("name")
    service_parser.add_argument(
        "--action",
        choices=["start", "stop", "restart", "reload"],
    )

    log_parser = subparsers.add_parser("logs")
    log_parser.add_argument("path")

    journal_parser = subparsers.add_parser("journal")
    journal_parser.add_argument("service")
    journal_parser.add_argument("--lines", type=int, default=50)

    network_parser = subparsers.add_parser("network")
    network_parser.add_argument("host")
    network_parser.add_argument("port", type=int)

    shell_parser = subparsers.add_parser("shell-script")
    shell_parser.add_argument("path")

    args = parser.parse_args()

    try:
        if args.operation == "system":
            print_json(SystemDiagnostics.collect())

        elif args.operation == "processes":
            print_json([asdict(item) for item in ProcessManager.list_processes()])

        elif args.operation == "process":
            print_json(asdict(ProcessManager.read_process(args.pid)))

        elif args.operation == "permissions":
            if args.chmod:
                PermissionManager.change_mode(args.path, args.chmod)
            print_json(asdict(PermissionManager.inspect(args.path)))

        elif args.operation == "service":
            if args.action:
                ServiceManager.perform(args.name, args.action)
            print_json(asdict(ServiceManager.inspect(args.name)))

        elif args.operation == "logs":
            print_json(LogAnalyzer.analyze_file(args.path))

        elif args.operation == "journal":
            print(LogAnalyzer.journal(args.service, args.lines))

        elif args.operation == "network":
            print_json(asdict(
                NetworkManager.inspect(args.host, args.port)
            ))

        elif args.operation == "shell-script":
            ShellScriptManager.create_health_check(args.path)

        elif args.operation == "test":
            run_self_tests()

        return 0

    except (OperationError, ValueError, OSError) as exc:
        logger.error("%s", exc)
        return 1


if __name__ == "__main__":
    if not sys.platform.startswith("linux"):
        print("This toolkit requires Linux.", file=sys.stderr)
        sys.exit(2)

    sys.exit(main())
