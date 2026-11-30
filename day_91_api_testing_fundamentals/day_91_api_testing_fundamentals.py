#!/usr/bin/env python3
"""
API TESTING FUNDAMENTALS
Unit tests, integration tests, endpoint testing, and test structure.

Uses only Python standard-library modules.
Run: python api_testing_fundamentals.py
"""

from __future__ import annotations

import json
import threading
import unittest
import urllib.error
import urllib.request

from dataclasses import dataclass, field
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Callable
from urllib.parse import urlparse
from uuid import uuid4


# ============================================================
# 1. DOMAIN MODELS
# ============================================================

@dataclass
class User:
    user_id: str
    name: str
    email: str
    active: bool = True

    def validate(self) -> None:
        if not self.name.strip():
            raise ValueError("Name cannot be empty")

        if "@" not in self.email:
            raise ValueError("Invalid email address")


@dataclass
class ApiResponse:
    status_code: int
    body: dict[str, Any]
    headers: dict[str, str] = field(default_factory=dict)


# ============================================================
# 2. APPLICATION SERVICE
# ============================================================

class UserService:
    """Business logic independent of HTTP infrastructure."""

    def __init__(self):
        self.users: dict[str, User] = {}

    def create_user(self, name: str, email: str) -> User:
        user = User(
            user_id=str(uuid4()),
            name=name.strip(),
            email=email.strip().lower()
        )
        user.validate()

        if any(existing.email == user.email
               for existing in self.users.values()):
            raise ValueError("Email already exists")

        self.users[user.user_id] = user
        return user

    def get_user(self, user_id: str) -> User | None:
        return self.users.get(user_id)

    def list_users(self) -> list[User]:
        return list(self.users.values())

    def delete_user(self, user_id: str) -> bool:
        return self.users.pop(user_id, None) is not None


# ============================================================
# 3. API ENDPOINT LAYER
# ============================================================

class UserAPI:

    def __init__(self, service: UserService):
        self.service = service

    def handle(
        self,
        method: str,
        path: str,
        payload: dict[str, Any] | None = None
    ) -> ApiResponse:

        payload = payload or {}
        path = urlparse(path).path

        try:
            if path == "/users" and method == "POST":
                name = payload.get("name")
                email = payload.get("email")

                if not isinstance(name, str) or not isinstance(email, str):
                    return ApiResponse(400, {
                        "error": "Name and email are required strings"
                    })

                user = self.service.create_user(name, email)

                return ApiResponse(201, {
                    "id": user.user_id,
                    "name": user.name,
                    "email": user.email
                })

            if path == "/users" and method == "GET":
                users = [
                    {
                        "id": user.user_id,
                        "name": user.name,
                        "email": user.email
                    }
                    for user in self.service.list_users()
                ]
                return ApiResponse(200, {"users": users})

            if path.startswith("/users/"):
                user_id = path.split("/")[-1]

                if not user_id:
                    return ApiResponse(400, {"error": "Invalid user ID"})

                if method == "GET":
                    user = self.service.get_user(user_id)

                    if user is None:
                        return ApiResponse(404, {
                            "error": "User not found"
                        })

                    return ApiResponse(200, {
                        "id": user.user_id,
                        "name": user.name,
                        "email": user.email
                    })

                if method == "DELETE":
                    deleted = self.service.delete_user(user_id)

                    if not deleted:
                        return ApiResponse(404, {
                            "error": "User not found"
                        })

                    return ApiResponse(204, {})

            return ApiResponse(405, {
                "error": "Method or endpoint not supported"
            })

        except ValueError as exc:
            return ApiResponse(400, {"error": str(exc)})


# ============================================================
# 4. HTTP ADAPTER
# ============================================================

service = UserService()
api = UserAPI(service)


class RequestHandler(BaseHTTPRequestHandler):

    def send_api_response(self, response: ApiResponse) -> None:
        self.send_response(response.status_code)

        for key, value in response.headers.items():
            self.send_header(key, value)

        if response.status_code != 204:
            self.send_header("Content-Type", "application/json")

        self.end_headers()

        if response.status_code != 204:
            self.wfile.write(
                json.dumps(response.body).encode("utf-8")
            )

    def process_request(self):
        try:
            content_length = int(self.headers.get("Content-Length", 0))

            if content_length > 1_000_000:
                self.send_api_response(
                    ApiResponse(413, {"error": "Request too large"})
                )
                return

            if content_length < 0:
                raise ValueError("Invalid content length")

            payload = {}

            if content_length:
                raw = self.rfile.read(content_length)
                payload = json.loads(raw.decode("utf-8"))

                if not isinstance(payload, dict):
                    raise ValueError("JSON object required")

            response = api.handle(
                self.command,
                self.path,
                payload
            )
            self.send_api_response(response)

        except (ValueError, UnicodeDecodeError, json.JSONDecodeError):
            self.send_api_response(
                ApiResponse(400, {"error": "Invalid request body"})
            )

    def do_GET(self):
        self.process_request()

    def do_POST(self):
        self.process_request()

    def do_DELETE(self):
        self.process_request()

    def log_message(self, format_string, *args):
        pass


# ============================================================
# 5. UNIT TESTS
# ============================================================

class UserServiceUnitTests(unittest.TestCase):

    def setUp(self):
        self.service = UserService()

    def test_create_user(self):
        user = self.service.create_user(
            "Atul Pandey",
            "atul@example.com"
        )

        self.assertEqual(user.name, "Atul Pandey")
        self.assertEqual(user.email, "atul@example.com")

    def test_email_normalization(self):
        user = self.service.create_user(
            "Atul",
            "ATUL@EXAMPLE.COM"
        )

        self.assertEqual(user.email, "atul@example.com")

    def test_duplicate_email(self):
        self.service.create_user("Atul", "atul@example.com")

        with self.assertRaises(ValueError):
            self.service.create_user("Other", "ATUL@example.com")

    def test_invalid_email(self):
        with self.assertRaises(ValueError):
            self.service.create_user("Atul", "invalid-email")

    def test_empty_name(self):
        with self.assertRaises(ValueError):
            self.service.create_user("", "atul@example.com")

    def test_get_missing_user(self):
        self.assertIsNone(self.service.get_user("unknown"))

    def test_delete_user(self):
        user = self.service.create_user(
            "Atul",
            "atul@example.com"
        )

        self.assertTrue(self.service.delete_user(user.user_id))
        self.assertIsNone(self.service.get_user(user.user_id))


# ============================================================
# 6. INTEGRATION TESTS
# ============================================================

class UserAPIIntegrationTests(unittest.TestCase):

    def setUp(self):
        self.service = UserService()
        self.api = UserAPI(self.service)

    def test_create_and_retrieve_user(self):
        created = self.api.handle(
            "POST",
            "/users",
            {
                "name": "Atul",
                "email": "atul@example.com"
            }
        )

        self.assertEqual(created.status_code, 201)

        user_id = created.body["id"]

        retrieved = self.api.handle(
            "GET",
            f"/users/{user_id}"
        )

        self.assertEqual(retrieved.status_code, 200)
        self.assertEqual(retrieved.body["email"], "atul@example.com")

    def test_duplicate_request(self):
        payload = {
            "name": "Atul",
            "email": "atul@example.com"
        }

        first = self.api.handle("POST", "/users", payload)
        second = self.api.handle("POST", "/users", payload)

        self.assertEqual(first.status_code, 201)
        self.assertEqual(second.status_code, 400)

    def test_missing_resource(self):
        response = self.api.handle(
            "GET",
            "/users/nonexistent"
        )

        self.assertEqual(response.status_code, 404)

    def test_unsupported_method(self):
        response = self.api.handle(
            "PATCH",
            "/users"
        )

        self.assertEqual(response.status_code, 405)

    def test_delete_workflow(self):
        created = self.api.handle(
            "POST",
            "/users",
            {
                "name": "Test User",
                "email": "test@example.com"
            }
        )

        user_id = created.body["id"]

        deleted = self.api.handle(
            "DELETE",
            f"/users/{user_id}"
        )

        self.assertEqual(deleted.status_code, 204)

        retrieved = self.api.handle(
            "GET",
            f"/users/{user_id}"
        )

        self.assertEqual(retrieved.status_code, 404)


# ============================================================
# 7. LIVE ENDPOINT TESTS
# ============================================================

class LiveEndpointTests(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.server = ThreadingHTTPServer(
            ("127.0.0.1", 0),
            RequestHandler
        )

        cls.port = cls.server.server_address[1]
        cls.base_url = f"http://127.0.0.1:{cls.port}"

        cls.thread = threading.Thread(
            target=cls.server.serve_forever,
            daemon=True
        )
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join(timeout=3)

    def request(
        self,
        method: str,
        path: str,
        payload: dict | None = None
    ):
        data = None

        if payload is not None:
            data = json.dumps(payload).encode("utf-8")

        request = urllib.request.Request(
            self.base_url + path,
            data=data,
            method=method,
            headers={"Content-Type": "application/json"}
        )

        try:
            with urllib.request.urlopen(
                request,
                timeout=3
            ) as response:

                body = response.read()

                return response.status, (
                    json.loads(body) if body else {}
                )

        except urllib.error.HTTPError as error:
            body = error.read()
            return error.code, (
                json.loads(body) if body else {}
            )

    def test_live_create_endpoint(self):
        status, body = self.request(
            "POST",
            "/users",
            {
                "name": "Endpoint Tester",
                "email": "endpoint@example.com"
            }
        )

        self.assertEqual(status, 201)
        self.assertIn("id", body)

    def test_live_invalid_endpoint_request(self):
        status, body = self.request(
            "POST",
            "/users",
            {
                "name": "",
                "email": "invalid"
            }
        )

        self.assertEqual(status, 400)
        self.assertIn("error", body)

    def test_live_get_users(self):
        status, body = self.request("GET", "/users")

        self.assertEqual(status, 200)
        self.assertIn("users", body)


# ============================================================
# 8. TEST RUNNER
# ============================================================

def run_test_suites():
    loader = unittest.TestLoader()

    suites = [
        loader.loadTestsFromTestCase(UserServiceUnitTests),
        loader.loadTestsFromTestCase(UserAPIIntegrationTests),
        loader.loadTestsFromTestCase(LiveEndpointTests)
    ]

    combined = unittest.TestSuite(suites)

    runner = unittest.TextTestRunner(
        verbosity=2
    )

    result = runner.run(combined)

    print("\nTEST EXECUTION REPORT")
    print("=====================")
    print(f"Tests executed: {result.testsRun}")
    print(f"Failures: {len(result.failures)}")
    print(f"Errors: {len(result.errors)}")
    print(f"Successful: {result.wasSuccessful()}")

    return result.wasSuccessful()


if __name__ == "__main__":
    success = run_test_suites()

    if not success:
        raise SystemExit(1)
