"""
Mocking, Stubs, Patching, and External API Simulation
Python 3.10+

Demonstrates:
- Real dependencies and dependency injection
- Stubs for deterministic responses
- Mocks for interaction verification
- Patching for temporary dependency replacement
- External API simulation
- Call recording and argument validation
- Failure simulation, retries, and timeouts
- Unit testing without network access
"""

from __future__ import annotations

import json
import logging
import time
import unittest

from dataclasses import dataclass, field
from enum import Enum
from typing import Any, Callable, Protocol
from unittest.mock import Mock, patch


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

logger = logging.getLogger("mocking")


# ---------------------------------------------------------
# 1. Domain models
# ---------------------------------------------------------

class ApiStatus(Enum):
    SUCCESS = "success"
    FAILURE = "failure"
    TIMEOUT = "timeout"
    RATE_LIMITED = "rate_limited"


@dataclass(frozen=True)
class ApiResponse:
    status: ApiStatus
    status_code: int
    data: dict[str, Any]
    elapsed_ms: float = 0.0


@dataclass
class RecordedCall:
    operation: str
    arguments: dict[str, Any]
    sequence: int


class ExternalApiError(Exception):
    pass


class ExternalApiTimeout(ExternalApiError):
    pass


class ValidationError(ValueError):
    pass


# ---------------------------------------------------------
# 2. Dependency interface
# ---------------------------------------------------------

class PaymentGateway(Protocol):
    def charge(
        self,
        customer_id: str,
        amount: float
    ) -> ApiResponse:
        ...


# ---------------------------------------------------------
# 3. Realistic external API client
# ---------------------------------------------------------

class PaymentApiClient:

    def __init__(
        self,
        base_url: str,
        api_key: str,
        timeout: float = 3.0
    ):
        if not base_url.startswith("https://"):
            raise ValidationError("HTTPS is required")

        if not api_key:
            raise ValidationError("API key is required")

        if timeout <= 0:
            raise ValidationError("Timeout must be positive")

        self.base_url = base_url.rstrip("/")
        self.api_key = api_key
        self.timeout = timeout

    def charge(
        self,
        customer_id: str,
        amount: float
    ) -> ApiResponse:
        """Production network access is intentionally isolated."""

        raise NotImplementedError(
            "Connect an approved HTTP transport for production use"
        )


# ---------------------------------------------------------
# 4. Deterministic stub
# ---------------------------------------------------------

class PaymentStub:

    def __init__(
        self,
        response: ApiResponse | None = None
    ):
        self.response = response or ApiResponse(
            status=ApiStatus.SUCCESS,
            status_code=200,
            data={"transaction_id": "STUB-001"}
        )

    def charge(
        self,
        customer_id: str,
        amount: float
    ) -> ApiResponse:
        return self.response


# ---------------------------------------------------------
# 5. Configurable mock with call recording
# ---------------------------------------------------------

class MockPaymentGateway:

    def __init__(
        self,
        responses: list[ApiResponse]
    ):
        if not responses:
            raise ValidationError("At least one response is required")

        self.responses = list(responses)
        self.calls: list[RecordedCall] = []

    def charge(
        self,
        customer_id: str,
        amount: float
    ) -> ApiResponse:

        if not customer_id:
            raise ValidationError("Customer ID is required")

        if amount <= 0:
            raise ValidationError("Amount must be positive")

        sequence = len(self.calls) + 1

        self.calls.append(
            RecordedCall(
                operation="charge",
                arguments={
                    "customer_id": customer_id,
                    "amount": amount
                },
                sequence=sequence
            )
        )

        index = min(sequence - 1, len(self.responses) - 1)
        return self.responses[index]


# ---------------------------------------------------------
# 6. Business service using dependency injection
# ---------------------------------------------------------

class PaymentService:

    def __init__(
        self,
        gateway: PaymentGateway,
        maximum_amount: float = 100000.0
    ):
        if maximum_amount <= 0:
            raise ValidationError("Maximum amount must be positive")

        self.gateway = gateway
        self.maximum_amount = maximum_amount

    def process_payment(
        self,
        customer_id: str,
        amount: float
    ) -> dict[str, Any]:

        if not customer_id.strip():
            raise ValidationError("Customer ID cannot be empty")

        if not isinstance(amount, (int, float)) or isinstance(amount, bool):
            raise ValidationError("Amount must be numeric")

        if amount <= 0 or amount > self.maximum_amount:
            raise ValidationError("Amount outside permitted range")

        response = self.gateway.charge(customer_id, float(amount))

        if response.status == ApiStatus.TIMEOUT:
            raise ExternalApiTimeout("Payment provider timed out")

        if response.status != ApiStatus.SUCCESS:
            raise ExternalApiError(
                f"Payment failed: HTTP {response.status_code}"
            )

        return {
            "customer_id": customer_id,
            "amount": float(amount),
            "transaction_id": response.data.get("transaction_id"),
            "status": "completed"
        }


# ---------------------------------------------------------
# 7. Retry mechanism
# ---------------------------------------------------------

def execute_with_retry(
    operation: Callable[[], Any],
    attempts: int = 3,
    delay: float = 0.0
) -> Any:

    if attempts < 1 or delay < 0:
        raise ValidationError("Invalid retry configuration")

    last_error = None

    for attempt in range(attempts):
        try:
            return operation()

        except ExternalApiTimeout as error:
            last_error = error

            if attempt < attempts - 1 and delay:
                time.sleep(delay)

    raise ExternalApiTimeout(
        f"Operation failed after {attempts} attempts"
    ) from last_error


# ---------------------------------------------------------
# 8. Demonstrations and tests
# ---------------------------------------------------------

class MockingTests(unittest.TestCase):

    def test_stub(self):
        gateway = PaymentStub()
        service = PaymentService(gateway)

        result = service.process_payment("C101", 500)

        self.assertEqual(result["status"], "completed")
        self.assertEqual(result["transaction_id"], "STUB-001")

    def test_mock_call_recording(self):
        gateway = MockPaymentGateway([
            ApiResponse(
                ApiStatus.SUCCESS,
                200,
                {"transaction_id": "TX-101"}
            )
        ])

        service = PaymentService(gateway)
        service.process_payment("C102", 750)

        self.assertEqual(len(gateway.calls), 1)
        self.assertEqual(
            gateway.calls[0].arguments["customer_id"],
            "C102"
        )

    def test_mock_interaction(self):
        gateway = Mock()
        gateway.charge.return_value = ApiResponse(
            ApiStatus.SUCCESS,
            200,
            {"transaction_id": "TX-102"}
        )

        service = PaymentService(gateway)
        service.process_payment("C103", 100)

        gateway.charge.assert_called_once_with("C103", 100.0)

    def test_failure_simulation(self):
        gateway = PaymentStub(
            ApiResponse(
                ApiStatus.FAILURE,
                503,
                {"error": "Service unavailable"}
            )
        )

        service = PaymentService(gateway)

        with self.assertRaises(ExternalApiError):
            service.process_payment("C104", 200)

    def test_timeout(self):
        gateway = PaymentStub(
            ApiResponse(
                ApiStatus.TIMEOUT,
                504,
                {"error": "Gateway timeout"}
            )
        )

        service = PaymentService(gateway)

        with self.assertRaises(ExternalApiTimeout):
            service.process_payment("C105", 300)

    def test_validation(self):
        service = PaymentService(PaymentStub())

        with self.assertRaises(ValidationError):
            service.process_payment("C106", -100)

    def test_retry(self):
        responses = [
            ApiResponse(ApiStatus.TIMEOUT, 504, {}),
            ApiResponse(
                ApiStatus.SUCCESS,
                200,
                {"transaction_id": "TX-103"}
            )
        ]

        gateway = MockPaymentGateway(responses)
        service = PaymentService(gateway)

        result = execute_with_retry(
            lambda: service.process_payment("C107", 400),
            attempts=2
        )

        self.assertEqual(result["status"], "completed")
        self.assertEqual(len(gateway.calls), 2)

    def test_patch(self):
        with patch.object(
            PaymentApiClient,
            "charge",
            return_value=ApiResponse(
                ApiStatus.SUCCESS,
                200,
                {"transaction_id": "PATCH-001"}
            )
        ) as patched_charge:

            client = PaymentApiClient(
                "https://payments.example.com",
                "test-secret"
            )

            result = client.charge("C108", 600)

            self.assertEqual(
                result.data["transaction_id"],
                "PATCH-001"
            )

            patched_charge.assert_called_once_with("C108", 600)


def run_demo():

    print("\nMOCKING AND API SIMULATION")
    print("=" * 45)

    gateway = MockPaymentGateway([
        ApiResponse(
            ApiStatus.SUCCESS,
            200,
            {"transaction_id": "TX-2026-001"}
        ),
        ApiResponse(
            ApiStatus.FAILURE,
            503,
            {"error": "Provider unavailable"}
        )
    ])

    service = PaymentService(gateway)

    try:
        result = service.process_payment("CUSTOMER-001", 1500)
        print("Payment:", json.dumps(result, indent=2))

    except ExternalApiError as error:
        logger.error("%s", error)

    try:
        service.process_payment("CUSTOMER-002", 2500)

    except ExternalApiError as error:
        print("Simulated failure:", error)

    print("\nRecorded interactions:")

    for call in gateway.calls:
        print(
            call.sequence,
            call.operation,
            call.arguments
        )

    print("\nRunning automated tests...")

    unittest.main(argv=["mocking.py"], exit=False, verbosity=2)


if __name__ == "__main__":
    run_demo()
