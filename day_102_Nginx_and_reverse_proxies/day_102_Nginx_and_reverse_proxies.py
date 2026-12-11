#!/usr/bin/env python3
"""
Nginx and Reverse Proxy Engineering
Features:
- Reverse proxy routing
- Round-robin and least-connections load balancing
- Upstream health management
- TLS termination
- Static file serving
- HTTP forwarding
- Request validation and logging
- Configuration validation
- Failure handling

Run:
    python reverse_proxy.py

Optional TLS:
    python reverse_proxy.py --tls-cert server.crt --tls-key server.key
"""

from __future__ import annotations

import argparse
import json
import logging
import mimetypes
import os
import ssl
import threading
import time
import urllib.error
import urllib.request

from dataclasses import dataclass, field
from enum import Enum
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Optional
from urllib.parse import urlsplit


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s"
)

LOGGER = logging.getLogger("reverse-proxy")

MAX_REQUEST_BODY = 2 * 1024 * 1024
MAX_RESPONSE_BODY = 8 * 1024 * 1024
REQUEST_TIMEOUT = 5
HEALTH_FAILURE_THRESHOLD = 3


class ProxyError(Exception):
    pass


class NoHealthyUpstream(ProxyError):
    pass


class LoadBalancingAlgorithm(Enum):
    ROUND_ROBIN = "round_robin"
    LEAST_CONNECTIONS = "least_connections"


class UpstreamState(Enum):
    HEALTHY = "healthy"
    UNHEALTHY = "unhealthy"


@dataclass
class Upstream:
    name: str
    url: str
    active_connections: int = 0
    consecutive_failures: int = 0
    state: UpstreamState = UpstreamState.HEALTHY
    total_requests: int = 0
    total_failures: int = 0
    lock: threading.Lock = field(default_factory=threading.Lock)

    def acquire(self) -> None:
        with self.lock:
            self.active_connections += 1
            self.total_requests += 1

    def release(self, success: bool) -> None:
        with self.lock:
            self.active_connections = max(
                0, self.active_connections - 1
            )

            if success:
                self.consecutive_failures = 0
                self.state = UpstreamState.HEALTHY
            else:
                self.consecutive_failures += 1
                self.total_failures += 1

                if self.consecutive_failures >= HEALTH_FAILURE_THRESHOLD:
                    self.state = UpstreamState.UNHEALTHY

    def snapshot(self) -> dict:
        with self.lock:
            return {
                "name": self.name,
                "url": self.url,
                "state": self.state.value,
                "active_connections": self.active_connections,
                "total_requests": self.total_requests,
                "total_failures": self.total_failures
            }


class LoadBalancer:
    def __init__(
        self,
        upstreams: list[Upstream],
        algorithm: LoadBalancingAlgorithm
    ):
        if not upstreams:
            raise ValueError("At least one upstream is required.")

        self.upstreams = upstreams
        self.algorithm = algorithm
        self.index = 0
        self.lock = threading.Lock()

    def select(self) -> Upstream:
        healthy = [
            upstream for upstream in self.upstreams
            if upstream.state == UpstreamState.HEALTHY
        ]

        if not healthy:
            raise NoHealthyUpstream("No healthy upstream servers.")

        if self.algorithm == LoadBalancingAlgorithm.LEAST_CONNECTIONS:
            return min(
                healthy,
                key=lambda server: (
                    server.active_connections,
                    server.total_requests
                )
            )

        with self.lock:
            selected = healthy[self.index % len(healthy)]
            self.index += 1
            return selected


@dataclass(frozen=True)
class ProxyConfig:
    host: str
    port: int
    static_directory: Path
    algorithm: LoadBalancingAlgorithm
    upstreams: tuple[tuple[str, str], ...]
    tls_cert: Optional[Path] = None
    tls_key: Optional[Path] = None

    def validate(self) -> None:
        if not 1 <= self.port <= 65535:
            raise ValueError("Invalid listening port.")

        if not self.upstreams:
            raise ValueError("No upstream servers configured.")

        if not self.static_directory.is_dir():
            raise ValueError("Static directory does not exist.")

        for name, url in self.upstreams:
            parsed = urlsplit(url)

            if not name or parsed.scheme not in ("http", "https"):
                raise ValueError(f"Invalid upstream: {name}")

            if not parsed.hostname or parsed.username or parsed.password:
                raise ValueError(f"Invalid upstream URL: {url}")

        if bool(self.tls_cert) != bool(self.tls_key):
            raise ValueError("Both TLS certificate and key are required.")

        if self.tls_cert and (
            not self.tls_cert.is_file() or not self.tls_key.is_file()
        ):
            raise ValueError("TLS certificate or key does not exist.")


class ProxyApplication:
    def __init__(self, config: ProxyConfig):
        config.validate()
        self.config = config

        self.upstreams = [
            Upstream(name=name, url=url)
            for name, url in config.upstreams
        ]

        self.balancer = LoadBalancer(
            self.upstreams,
            config.algorithm
        )

        self.static_root = config.static_directory.resolve()

    def static_file(self, request_path: str) -> Optional[Path]:
        relative = urlsplit(request_path).path.lstrip("/")

        if not relative:
            relative = "index.html"

        candidate = (self.static_root / relative).resolve()

        try:
            candidate.relative_to(self.static_root)
        except ValueError:
            raise PermissionError("Static path traversal rejected.")

        if candidate.is_file():
            return candidate

        return None

    def forward(self, handler: BaseHTTPRequestHandler) -> None:
        upstream = self.balancer.select()
        upstream.acquire()
        success = False

        try:
            base = upstream.url.rstrip("/")
            path = handler.path

            target = base + path

            if len(target) > 8192:
                raise ValueError("Request target is too long.")

            headers = {}

            blocked = {
                "connection",
                "keep-alive",
                "proxy-authenticate",
                "proxy-authorization",
                "te",
                "trailer",
                "transfer-encoding",
                "upgrade",
                "host"
            }

            connection_tokens = {
                token.strip().lower()
                for token in handler.headers.get(
                    "Connection", ""
                ).split(",")
                if token.strip()
            }

            blocked.update(connection_tokens)

            for key, value in handler.headers.items():
                if key.lower() not in blocked:
                    headers[key] = value

            headers["Host"] = urlsplit(base).netloc
            headers["X-Forwarded-For"] = handler.client_address[0]
            headers["X-Forwarded-Proto"] = (
                "https" if isinstance(handler.connection, ssl.SSLSocket)
                else "http"
            )
            headers["X-Forwarded-Host"] = handler.headers.get(
                "Host", ""
            )

            body = None

            if handler.command in ("POST", "PUT", "PATCH"):
                length = int(handler.headers.get("Content-Length", "0"))

                if length < 0 or length > MAX_REQUEST_BODY:
                    handler.send_error(413, "Request body too large")
                    return

                body = handler.rfile.read(length)

            request = urllib.request.Request(
                target,
                data=body,
                headers=headers,
                method=handler.command
            )

            try:
                response = urllib.request.urlopen(
                    request,
                    timeout=REQUEST_TIMEOUT
                )
            except urllib.error.HTTPError as error:
                response = error

            with response:
                response_body = response.read(MAX_RESPONSE_BODY + 1)

                if len(response_body) > MAX_RESPONSE_BODY:
                    handler.send_error(502, "Upstream response too large")
                    return

                handler.send_response(response.code)

                excluded = {
                    "connection",
                    "transfer-encoding",
                    "keep-alive",
                    "proxy-authenticate",
                    "proxy-authorization",
                    "upgrade"
                }

                for key, value in response.headers.items():
                    if key.lower() not in excluded:
                        handler.send_header(key, value)

                handler.send_header(
                    "Content-Length",
                    str(len(response_body))
                )

                handler.end_headers()

                if handler.command != "HEAD":
                    handler.wfile.write(response_body)

                success = response.code < 500

        except (
            OSError,
            ValueError,
            urllib.error.URLError,
            NoHealthyUpstream
        ) as error:
            LOGGER.error("Proxy failure: %s", error)

            if not handler.wfile.closed:
                try:
                    handler.send_error(502, "Bad Gateway")
                except OSError:
                    pass

        finally:
            upstream.release(success)

    def handler_class(self):
        application = self

        class RequestHandler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def do_GET(self):
                self.process()

            def do_HEAD(self):
                self.process()

            def do_POST(self):
                self.process()

            def do_PUT(self):
                self.process()

            def do_PATCH(self):
                self.process()

            def do_DELETE(self):
                self.process()

            def process(self):
                if len(self.path) > 8192:
                    self.send_error(414)
                    return

                if self.path == "/health":
                    self.send_json({
                        "status": "running",
                        "upstreams": [
                            item.snapshot()
                            for item in application.upstreams
                        ]
                    })
                    return

                if self.path.startswith("/static/"):
                    self.serve_static()
                    return

                application.forward(self)

            def serve_static(self):
                try:
                    file_path = application.static_file(
                        self.path[len("/static/"):]
                    )

                    if file_path is None:
                        self.send_error(404)
                        return

                    if file_path.stat().st_size > MAX_RESPONSE_BODY:
                        self.send_error(413)
                        return

                    content = file_path.read_bytes()
                    content_type = (
                        mimetypes.guess_type(file_path.name)[0]
                        or "application/octet-stream"
                    )

                    self.send_response(200)
                    self.send_header("Content-Type", content_type)
                    self.send_header(
                        "Content-Length",
                        str(len(content))
                    )
                    self.send_header("X-Content-Type-Options", "nosniff")
                    self.end_headers()

                    if self.command != "HEAD":
                        self.wfile.write(content)

                except PermissionError:
                    self.send_error(403)
                except OSError:
                    self.send_error(500)

            def send_json(self, data):
                body = json.dumps(data).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, format_string, *args):
                LOGGER.info(
                    "%s - %s",
                    self.client_address[0],
                    format_string % args
                )

        return RequestHandler


def run_tests() -> None:
    servers = [
        Upstream("api-1", "http://127.0.0.1:8001"),
        Upstream("api-2", "http://127.0.0.1:8002")
    ]

    balancer = LoadBalancer(
        servers,
        LoadBalancingAlgorithm.ROUND_ROBIN
    )

    assert balancer.select().name == "api-1"
    assert balancer.select().name == "api-2"

    least = LoadBalancer(
        servers,
        LoadBalancingAlgorithm.LEAST_CONNECTIONS
    )

    servers[0].acquire()
    assert least.select().name == "api-2"
    servers[0].release(True)

    servers[0].release(False)
    servers[0].release(False)
    servers[0].release(False)

    assert servers[0].state == UpstreamState.UNHEALTHY

    try:
        balancer.select()
        raise AssertionError("Expected selection of healthy upstream.")
    except NoHealthyUpstream:
        pass

    LOGGER.info("All tests passed.")


def main() -> None:
    parser = argparse.ArgumentParser()

    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("--static", default="public")
    parser.add_argument("--algorithm", choices=[
        item.value for item in LoadBalancingAlgorithm
    ], default="round_robin")
    parser.add_argument("--tls-cert")
    parser.add_argument("--tls-key")
    parser.add_argument("--test", action="store_true")

    args = parser.parse_args()

    if args.test:
        run_tests()
        return

    config = ProxyConfig(
        host=args.host,
        port=args.port,
        static_directory=Path(args.static),
        algorithm=LoadBalancingAlgorithm(args.algorithm),
        upstreams=(
            ("api-1", "http://127.0.0.1:8001"),
            ("api-2", "http://127.0.0.1:8002")
        ),
        tls_cert=Path(args.tls_cert) if args.tls_cert else None,
        tls_key=Path(args.tls_key) if args.tls_key else None
    )

    application = ProxyApplication(config)

    server = ThreadingHTTPServer(
        (config.host, config.port),
        application.handler_class()
    )

    if config.tls_cert:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.minimum_version = ssl.TLSVersion.TLSv1_2
        context.load_cert_chain(
            str(config.tls_cert),
            str(config.tls_key)
        )
        server.socket = context.wrap_socket(
            server.socket,
            server_side=True
        )

    LOGGER.info(
        "Reverse proxy listening on %s:%s",
        config.host,
        config.port
    )

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        LOGGER.info("Shutting down.")
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
