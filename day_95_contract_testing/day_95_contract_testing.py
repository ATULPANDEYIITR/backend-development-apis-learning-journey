#!/usr/bin/env python3
"""
Contract Testing: API Contracts, Consumer-Driven Contracts,
Provider Verification, and Compatibility Testing.

Runtime: Python 3.10+
Dependencies: Python standard library only.
"""

from __future__ import annotations

import json
import logging
import re
import unittest

from dataclasses import dataclass, field
from enum import Enum
from typing import Any, Callable


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)
logger = logging.getLogger("contract-testing")


# ============================================================
# 1. Domain types
# ============================================================

class ContractError(Exception):
    """Base exception for contract testing."""


class ValidationError(ContractError):
    """Raised when a contract is invalid."""


class CompatibilityError(ContractError):
    """Raised when provider behavior violates a contract."""


class ContractStatus(Enum):
    DRAFT = "draft"
    PUBLISHED = "published"
    VERIFIED = "verified"
    FAILED = "failed"


class ChangeType(Enum):
    ADDITIVE = "additive"
    BREAKING = "breaking"
    PATCH = "patch"


@dataclass(frozen=True)
class FieldSpec:
    name: str
    data_type: str
    required: bool = True
    nullable: bool = False
    enum_values: tuple[str, ...] = ()

    def __post_init__(self):
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", self.name):
            raise ValidationError(f"Invalid field name: {self.name}")

        if self.data_type not in {
            "string", "integer", "number", "boolean", "object", "array"
        }:
            raise ValidationError(f"Unsupported type: {self.data_type}")

        if self.enum_values and self.data_type != "string":
            raise ValidationError("Enums are supported only for strings.")


@dataclass(frozen=True)
class APIContract:
    contract_id: str
    consumer: str
    provider: str
    endpoint: str
    method: str
    version: str
    request_fields: tuple[FieldSpec, ...]
    response_fields: tuple[FieldSpec, ...]
    expected_status: int = 200

    def __post_init__(self):
        if not self.contract_id.strip():
            raise ValidationError("Contract ID cannot be empty.")

        if not self.consumer.strip() or not self.provider.strip():
            raise ValidationError("Consumer and provider are required.")

        if not self.endpoint.startswith("/"):
            raise ValidationError("Endpoint must start with '/'.")

        if self.method not in {"GET", "POST", "PUT", "PATCH", "DELETE"}:
            raise ValidationError("Unsupported HTTP method.")

        if not re.fullmatch(r"\d+\.\d+\.\d+", self.version):
            raise ValidationError("Version must use MAJOR.MINOR.PATCH.")

        if not 100 <= self.expected_status <= 599:
            raise ValidationError("Invalid HTTP status.")

        for fields in (self.request_fields, self.response_fields):
            names = [item.name for item in fields]
            if len(names) != len(set(names)):
                raise ValidationError("Duplicate field definitions.")


@dataclass
class VerificationResult:
    contract_id: str
    passed: bool
    errors: list[str] = field(default_factory=list)
    checked_fields: int = 0

    def report(self) -> dict[str, Any]:
        return {
            "contract_id": self.contract_id,
            "passed": self.passed,
            "checked_fields": self.checked_fields,
            "errors": self.errors,
        }


# ============================================================
# 2. Data type validation
# ============================================================

def matches_type(value: Any, expected: str) -> bool:
    """Avoid Python's bool-is-an-int inheritance problem."""

    if expected == "string":
        return isinstance(value, str)

    if expected == "integer":
        return isinstance(value, int) and not isinstance(value, bool)

    if expected == "number":
        return (
            isinstance(value, (int, float))
            and not isinstance(value, bool)
        )

    if expected == "boolean":
        return isinstance(value, bool)

    if expected == "object":
        return isinstance(value, dict)

    if expected == "array":
        return isinstance(value, list)

    return False


def validate_fields(
    actual: dict[str, Any],
    expected_fields: tuple[FieldSpec, ...],
    context: str
) -> list[str]:

    errors = []

    if not isinstance(actual, dict):
        return [f"{context}: expected an object."]

    for spec in expected_fields:
        if spec.name not in actual:
            if spec.required:
                errors.append(f"{context}: missing required field '{spec.name}'.")
            continue

        value = actual[spec.name]

        if value is None:
            if not spec.nullable:
                errors.append(f"{context}: '{spec.name}' cannot be null.")
            continue

        if not matches_type(value, spec.data_type):
            errors.append(
                f"{context}: '{spec.name}' expected "
                f"{spec.data_type}, received {type(value).__name__}."
            )
            continue

        if spec.enum_values and value not in spec.enum_values:
            errors.append(
                f"{context}: '{spec.name}' has unsupported value '{value}'."
            )

    return errors


# ============================================================
# 3. Consumer-driven contract registry
# ============================================================

class ContractRegistry:

    def __init__(self):
        self.contracts: dict[str, APIContract] = {}
        self.statuses: dict[str, ContractStatus] = {}

    def register(self, contract: APIContract) -> None:
        if contract.contract_id in self.contracts:
            raise ValidationError("Contract ID already exists.")

        self.contracts[contract.contract_id] = contract
        self.statuses[contract.contract_id] = ContractStatus.DRAFT

    def publish(self, contract_id: str) -> None:
        self._require(contract_id)
        self.statuses[contract_id] = ContractStatus.PUBLISHED

    def _require(self, contract_id: str) -> APIContract:
        try:
            return self.contracts[contract_id]
        except KeyError:
            raise ValidationError(f"Unknown contract: {contract_id}") from None

    def get_for_provider(self, provider: str) -> list[APIContract]:
        return [
            contract
            for contract in self.contracts.values()
            if contract.provider == provider
            and self.statuses[contract.contract_id]
            != ContractStatus.DRAFT
        ]


# ============================================================
# 4. Provider implementation
# ============================================================

class UserAPI:

    def __init__(self):
        self.users = {
            101: {
                "id": 101,
                "name": "Ananya Sharma",
                "email": "ananya@example.com",
                "status": "active",
            },
            102: {
                "id": 102,
                "name": "Rahul Verma",
                "email": "rahul@example.com",
                "status": "inactive",
            },
        }

    def handle(self, method: str, endpoint: str, body: dict) -> tuple[int, dict]:

        if method == "GET" and endpoint.startswith("/users/"):
            try:
                user_id = int(endpoint.split("/")[-1])
            except ValueError:
                return 400, {"error": "Invalid user identifier"}

            user = self.users.get(user_id)

            if user is None:
                return 404, {"error": "User not found"}

            return 200, user.copy()

        if method == "POST" and endpoint == "/users":
            if not isinstance(body, dict):
                return 400, {"error": "Invalid request"}

            name = body.get("name")
            email = body.get("email")

            if not isinstance(name, str) or not name.strip():
                return 400, {"error": "Name is required"}

            if not isinstance(email, str) or not re.fullmatch(
                r"[^@\s]+@[^@\s]+\.[^@\s]+", email
            ):
                return 400, {"error": "Valid email is required"}

            new_id = max(self.users, default=100) + 1

            user = {
                "id": new_id,
                "name": name,
                "email": email,
                "status": "active",
            }

            self.users[new_id] = user

            return 201, user.copy()

        return 404, {"error": "Endpoint not found"}


# ============================================================
# 5. Contract verification engine
# ============================================================

class ContractVerifier:

    def verify(
        self,
        contract: APIContract,
        provider: UserAPI,
        request_body: dict[str, Any] | None = None
    ) -> VerificationResult:

        errors = []
        checked_fields = 0
        body = request_body or {}

        errors.extend(
            validate_fields(
                body,
                contract.request_fields,
                "Request"
            )
        )

        try:
            status, response = provider.handle(
                contract.method,
                contract.endpoint,
                body
            )
        except Exception as exc:
            return VerificationResult(
                contract.contract_id,
                False,
                [f"Provider execution failed: {type(exc).__name__}"],
                0
            )

        if status != contract.expected_status:
            errors.append(
                f"Expected HTTP {contract.expected_status}, received {status}."
            )

        if status == contract.expected_status:
            errors.extend(
                validate_fields(
                    response,
                    contract.response_fields,
                    "Response"
                )
            )
            checked_fields = len(contract.response_fields)

        return VerificationResult(
            contract_id=contract.contract_id,
            passed=not errors,
            errors=errors,
            checked_fields=checked_fields
        )


# ============================================================
# 6. Compatibility analysis
# ============================================================

def classify_compatibility(
    old: APIContract,
    new: APIContract
) -> tuple[ChangeType, list[str]]:

    reasons = []

    if (
        old.endpoint != new.endpoint
        or old.method != new.method
        or old.expected_status != new.expected_status
    ):
        reasons.append("Endpoint, method, or expected status changed.")

    old_response = {f.name: f for f in old.response_fields}
    new_response = {f.name: f for f in new.response_fields}

    for name, previous in old_response.items():
        current = new_response.get(name)

        if current is None:
            reasons.append(f"Response field '{name}' was removed.")
            continue

        if current.data_type != previous.data_type:
            reasons.append(f"Response field '{name}' changed type.")

        if previous.nullable is False and current.nullable is True:
            reasons.append(f"Response field '{name}' became nullable.")

        if previous.required is False and current.required is True:
            reasons.append(f"Response field '{name}' became required.")

        if previous.enum_values and not set(previous.enum_values).issubset(
            set(current.enum_values)
        ):
            reasons.append(f"Response enum values were removed for '{name}'.")

    for name, current in new_response.items():
        if name not in old_response and current.required:
            reasons.append(
                f"New required response field '{name}' may break consumers."
            )

    if reasons:
        return ChangeType.BREAKING, reasons

    old_request = {f.name: f for f in old.request_fields}

    for current in new.request_fields:
        previous = old_request.get(current.name)

        if previous is None and current.required:
            reasons.append(
                f"New required request field '{current.name}'."
            )
        elif previous and previous.data_type != current.data_type:
            reasons.append(
                f"Request field '{current.name}' changed type."
            )

    if reasons:
        return ChangeType.BREAKING, reasons

    if len(old_response) != len(new_response):
        return ChangeType.ADDITIVE, ["Optional response fields were added."]

    return ChangeType.PATCH, ["No detected breaking schema changes."]


# ============================================================
# 7. Pull Request integration and merge policy
# ============================================================

@dataclass
class PullRequest:
    number: int
    source_branch: str
    target_branch: str
    draft: bool = False
    contract_results: list[VerificationResult] = field(default_factory=list)
    approved_by: set[str] = field(default_factory=set)
    required_approvals: int = 1
    conversations_resolved: bool = True

    def merge_eligible(self) -> tuple[bool, list[str]]:
        failures = []

        if self.draft:
            failures.append("Draft Pull Requests cannot be merged.")

        if not self.contract_results:
            failures.append("No contract verification results.")

        if any(not result.passed for result in self.contract_results):
            failures.append("At least one contract test failed.")

        if len(self.approved_by) < self.required_approvals:
            failures.append("Insufficient eligible approvals.")

        if not self.conversations_resolved:
            failures.append("Unresolved review conversations.")

        return not failures, failures


# ============================================================
# 8. Demonstration
# ============================================================

def create_contract() -> APIContract:

    return APIContract(
        contract_id="USER-API-001",
        consumer="OrderService",
        provider="UserService",
        endpoint="/users/101",
        method="GET",
        version="1.0.0",
        request_fields=(),
        response_fields=(
            FieldSpec("id", "integer"),
            FieldSpec("name", "string"),
            FieldSpec("email", "string"),
            FieldSpec(
                "status",
                "string",
                enum_values=("active", "inactive")
            ),
        ),
    )


def run_demo() -> None:

    registry = ContractRegistry()
    provider = UserAPI()
    verifier = ContractVerifier()

    contract = create_contract()

    registry.register(contract)
    registry.publish(contract.contract_id)

    result = verifier.verify(contract, provider)

    print("\nCONTRACT VERIFICATION")
    print(json.dumps(result.report(), indent=2))

    # Test a second contract for resource creation.
    create_contract_spec = APIContract(
        contract_id="USER-API-002",
        consumer="RegistrationService",
        provider="UserService",
        endpoint="/users",
        method="POST",
        version="1.0.0",
        request_fields=(
            FieldSpec("name", "string"),
            FieldSpec("email", "string"),
        ),
        response_fields=(
            FieldSpec("id", "integer"),
            FieldSpec("name", "string"),
            FieldSpec("email", "string"),
            FieldSpec("status", "string"),
        ),
        expected_status=201,
    )

    registry.register(create_contract_spec)
    registry.publish(create_contract_spec.contract_id)

    create_result = verifier.verify(
        create_contract_spec,
        provider,
        {"name": "Meera Singh", "email": "meera@example.com"}
    )

    print("\nCONSUMER CREATION CONTRACT")
    print(json.dumps(create_result.report(), indent=2))

    # Simulate a failing provider response.
    incompatible_provider = UserAPI()
    incompatible_provider.users[101]["id"] = "101"

    failure = verifier.verify(contract, incompatible_provider)

    print("\nINCOMPATIBLE PROVIDER")
    print(json.dumps(failure.report(), indent=2))

    # Compatibility comparison.
    changed_contract = APIContract(
        contract_id="USER-API-003",
        consumer="OrderService",
        provider="UserService",
        endpoint="/users/101",
        method="GET",
        version="2.0.0",
        request_fields=(),
        response_fields=(
            FieldSpec("id", "integer"),
            FieldSpec("name", "string"),
        ),
    )

    change_type, reasons = classify_compatibility(
        contract,
        changed_contract
    )

    print("\nCOMPATIBILITY ANALYSIS")
    print("Classification:", change_type.value)

    for reason in reasons:
        print("-", reason)

    # Contract testing becomes a mandatory repository merge gate.
    pull_request = PullRequest(
        number=42,
        source_branch="feature/user-api-v2",
        target_branch="main",
        contract_results=[result, create_result, failure],
        approved_by={"reviewer-1"},
        required_approvals=1,
    )

    eligible, failures = pull_request.merge_eligible()

    print("\nPULL REQUEST MERGE ELIGIBILITY")
    print("Eligible:", eligible)

    for failure_message in failures:
        print("-", failure_message)


# ============================================================
# 9. Automated tests
# ============================================================

class ContractTestingTests(unittest.TestCase):

    def setUp(self):
        self.provider = UserAPI()
        self.verifier = ContractVerifier()
        self.contract = create_contract()

    def test_valid_provider(self):
        result = self.verifier.verify(self.contract, self.provider)
        self.assertTrue(result.passed)

    def test_wrong_response_type(self):
        self.provider.users[101]["id"] = "101"
        result = self.verifier.verify(self.contract, self.provider)
        self.assertFalse(result.passed)

    def test_missing_resource(self):
        contract = APIContract(
            "USER-404",
            "OrderService",
            "UserService",
            "/users/999",
            "GET",
            "1.0.0",
            (),
            (FieldSpec("id", "integer"),),
        )
        result = self.verifier.verify(contract, self.provider)
        self.assertFalse(result.passed)

    def test_missing_required_field(self):
        errors = validate_fields(
            {},
            (FieldSpec("id", "integer"),),
            "Response"
        )
        self.assertTrue(errors)

    def test_boolean_is_not_integer(self):
        self.assertFalse(matches_type(True, "integer"))

    def test_compatible_optional_field_addition(self):
        original = self.contract

        updated = APIContract(
            "USER-NEW",
            "OrderService",
            "UserService",
            "/users/101",
            "GET",
            "2.0.0",
            (),
            original.response_fields + (
                FieldSpec("nickname", "string", required=False),
            ),
        )

        classification, _ = classify_compatibility(original, updated)
        self.assertEqual(classification, ChangeType.ADDITIVE)

    def test_removed_response_field(self):
        original = self.contract

        updated = APIContract(
            "USER-NEW",
            "OrderService",
            "UserService",
            "/users/101",
            "GET",
            "2.0.0",
            (),
            (FieldSpec("id", "integer"),),
        )

        classification, _ = classify_compatibility(original, updated)
        self.assertEqual(classification, ChangeType.BREAKING)

    def test_merge_requires_passing_contracts(self):
        pr = PullRequest(
            10,
            "feature",
            "main",
            contract_results=[
                VerificationResult("C1", False, ["Failure"])
            ],
            approved_by={"reviewer"},
        )

        eligible, _ = pr.merge_eligible()
        self.assertFalse(eligible)


if __name__ == "__main__":
    run_demo()

    print("\nAUTOMATED TESTS")
    unittest.main(argv=["contract_testing.py"], exit=False)
