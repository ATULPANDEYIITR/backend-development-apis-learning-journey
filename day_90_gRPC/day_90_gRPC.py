#!/usr/bin/env python3
"""
gRPC: RPC Model, Protocol Buffers, Services, Stubs and Streaming.

Executable standard-library simulation of:
- Protocol Buffer wire encoding and decoding
- Service contracts and RPC methods
- Client and server stubs
- Unary, server-streaming, client-streaming and bidirectional RPC
- Deadlines, metadata, status codes and error handling
- Message validation and serialization
- Concurrent request handling
- Service discovery and method registration

This is an educational RPC implementation, not an HTTP/2 gRPC server.
"""

from __future__ import annotations

import concurrent.futures
import logging
import struct
import threading
import time
from dataclasses import dataclass, field
from enum import Enum
from typing import Callable, Iterable, Iterator, Any


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
logger = logging.getLogger("grpc-demo")


# ============================================================
# 1. RPC STATUS AND ERROR MODEL
# ============================================================

class StatusCode(Enum):
    OK = 0
    CANCELLED = 1
    INVALID_ARGUMENT = 3
    DEADLINE_EXCEEDED = 4
    NOT_FOUND = 5
    ALREADY_EXISTS = 6
    PERMISSION_DENIED = 7
    RESOURCE_EXHAUSTED = 8
    UNIMPLEMENTED = 12
    INTERNAL = 13
    UNAVAILABLE = 14


class RpcError(Exception):
    def __init__(self, code: StatusCode, message: str):
        super().__init__(message)
        self.code = code
        self.message = message

    def __str__(self) -> str:
        return f"{self.code.name}: {self.message}"


# ============================================================
# 2. PROTOCOL BUFFER WIRE FORMAT
# ============================================================

def encode_varint(value: int) -> bytes:
    if value < 0:
        raise ValueError("Unsigned varint cannot encode negative values")

    output = bytearray()

    while value > 127:
        output.append((value & 127) | 128)
        value >>= 7

    output.append(value)
    return bytes(output)


def decode_varint(data: bytes, offset: int = 0) -> tuple[int, int]:
    result = 0
    shift = 0

    while offset < len(data):
        byte = data[offset]
        offset += 1

        result |= (byte & 127) << shift

        if not byte & 128:
            return result, offset

        shift += 7

        if shift >= 64:
            raise ValueError("Invalid or oversized varint")

    raise ValueError("Incomplete varint")


class WireType(Enum):
    VARINT = 0
    FIXED64 = 1
    LENGTH_DELIMITED = 2
    FIXED32 = 5


def encode_string(field_number: int, value: str) -> bytes:
    if field_number <= 0:
        raise ValueError("Field numbers must be positive")

    encoded = value.encode("utf-8")
    key = (field_number << 3) | WireType.LENGTH_DELIMITED.value

    return encode_varint(key) + encode_varint(len(encoded)) + encoded


def encode_integer(field_number: int, value: int) -> bytes:
    if field_number <= 0 or value < 0:
        raise ValueError("Invalid field number or integer")

    key = (field_number << 3) | WireType.VARINT.value

    return encode_varint(key) + encode_varint(value)


def decode_fields(data: bytes) -> list[tuple[int, int, Any]]:
    fields = []
    offset = 0

    while offset < len(data):
        key, offset = decode_varint(data, offset)
        field_number = key >> 3
        wire_type = key & 7

        if field_number == 0:
            raise ValueError("Invalid protobuf field number")

        if wire_type == WireType.VARINT.value:
            value, offset = decode_varint(data, offset)

        elif wire_type == WireType.LENGTH_DELIMITED.value:
            length, offset = decode_varint(data, offset)

            if length > len(data) - offset:
                raise ValueError("Truncated length-delimited field")

            value = data[offset:offset + length]
            offset += length

        elif wire_type == WireType.FIXED32.value:
            if len(data) - offset < 4:
                raise ValueError("Truncated fixed32 field")

            value = data[offset:offset + 4]
            offset += 4

        elif wire_type == WireType.FIXED64.value:
            if len(data) - offset < 8:
                raise ValueError("Truncated fixed64 field")

            value = data[offset:offset + 8]
            offset += 8

        else:
            raise ValueError(f"Unsupported protobuf wire type: {wire_type}")

        fields.append((field_number, wire_type, value))

    return fields


# ============================================================
# 3. PROTOCOL MESSAGE DEFINITIONS
# ============================================================

@dataclass(frozen=True)
class UserRequest:
    user_id: int

    def __post_init__(self):
        if self.user_id <= 0:
            raise ValueError("user_id must be positive")

    def serialize(self) -> bytes:
        return encode_integer(1, self.user_id)

    @classmethod
    def deserialize(cls, data: bytes) -> UserRequest:
        values = {}

        for number, wire, value in decode_fields(data):
            if number == 1 and wire == WireType.VARINT.value:
                values[number] = value

        if 1 not in values:
            raise ValueError("Missing required application field: user_id")

        return cls(user_id=values[1])


@dataclass(frozen=True)
class User:
    user_id: int
    name: str
    email: str

    def __post_init__(self):
        if self.user_id <= 0:
            raise ValueError("Invalid user ID")

        if not self.name.strip():
            raise ValueError("Name cannot be empty")

        if "@" not in self.email:
            raise ValueError("Invalid email address")

    def serialize(self) -> bytes:
        return (
            encode_integer(1, self.user_id)
            + encode_string(2, self.name)
            + encode_string(3, self.email)
        )

    @classmethod
    def deserialize(cls, data: bytes) -> User:
        values = {}

        for number, wire, value in decode_fields(data):
            if number == 1 and wire == WireType.VARINT.value:
                values[number] = value

            elif number in (2, 3) and wire == WireType.LENGTH_DELIMITED.value:
                values[number] = value.decode("utf-8")

        if not all(number in values for number in (1, 2, 3)):
            raise ValueError("Incomplete User message")

        return cls(
            user_id=values[1],
            name=values[2],
            email=values[3],
        )


# ============================================================
# 4. RPC CONTEXT AND METADATA
# ============================================================

@dataclass
class RpcContext:
    metadata: dict[str, str] = field(default_factory=dict)
    deadline: float | None = None
    cancelled: threading.Event = field(default_factory=threading.Event)

    def check_active(self) -> None:
        if self.cancelled.is_set():
            raise RpcError(StatusCode.CANCELLED, "Request cancelled")

        if self.deadline is not None and time.monotonic() > self.deadline:
            raise RpcError(
                StatusCode.DEADLINE_EXCEEDED,
                "RPC deadline exceeded",
            )

    def remaining_time(self) -> float | None:
        if self.deadline is None:
            return None

        return max(0.0, self.deadline - time.monotonic())


# ============================================================
# 5. SERVICE IMPLEMENTATION
# ============================================================

class UserService:
    def __init__(self):
        self.users = {
            1: User(1, "Alice", "alice@example.com"),
            2: User(2, "Bob", "bob@example.com"),
            3: User(3, "Charlie", "charlie@example.com"),
            4: User(4, "Diana", "diana@example.com"),
        }

    def get_user(
        self,
        request: UserRequest,
        context: RpcContext,
    ) -> User:
        context.check_active()

        user = self.users.get(request.user_id)

        if user is None:
            raise RpcError(StatusCode.NOT_FOUND, "User not found")

        return user

    def list_users(
        self,
        request: UserRequest,
        context: RpcContext,
    ) -> Iterator[User]:
        context.check_active()

        for user_id in sorted(self.users):
            context.check_active()
            yield self.users[user_id]

    def upload_users(
        self,
        requests: Iterable[User],
        context: RpcContext,
    ) -> dict[str, int]:
        count = 0
        seen = set()

        for user in requests:
            context.check_active()

            if user.user_id in seen:
                raise RpcError(
                    StatusCode.INVALID_ARGUMENT,
                    "Duplicate user in upload",
                )

            seen.add(user.user_id)
            count += 1

        return {"received": count}

    def synchronize_users(
        self,
        requests: Iterable[UserRequest],
        context: RpcContext,
    ) -> Iterator[User]:
        for request in requests:
            context.check_active()

            try:
                yield self.get_user(request, context)
            except RpcError as error:
                logger.warning("Streaming request failed: %s", error)


# ============================================================
# 6. SERVICE REGISTRY AND SERVER
# ============================================================

@dataclass(frozen=True)
class MethodDescriptor:
    name: str
    method_type: str
    handler: Callable


class RpcServer:
    VALID_TYPES = {
        "UNARY",
        "SERVER_STREAMING",
        "CLIENT_STREAMING",
        "BIDI_STREAMING",
    }

    def __init__(self):
        self.methods: dict[str, MethodDescriptor] = {}
        self.running = False
        self._lock = threading.RLock()

    def register(
        self,
        name: str,
        method_type: str,
        handler: Callable,
    ) -> None:
        if method_type not in self.VALID_TYPES:
            raise ValueError("Unsupported RPC method type")

        with self._lock:
            if name in self.methods:
                raise ValueError(f"Method already registered: {name}")

            self.methods[name] = MethodDescriptor(
                name,
                method_type,
                handler,
            )

    def start(self) -> None:
        self.running = True
        logger.info("RPC server started")

    def stop(self) -> None:
        self.running = False
        logger.info("RPC server stopped")

    def invoke(
        self,
        method_name: str,
        request: Any,
        context: RpcContext,
    ) -> Any:
        if not self.running:
            raise RpcError(StatusCode.UNAVAILABLE, "Server unavailable")

        descriptor = self.methods.get(method_name)

        if descriptor is None:
            raise RpcError(StatusCode.UNIMPLEMENTED, "Unknown RPC method")

        try:
            context.check_active()
            return descriptor.handler(request, context)

        except RpcError:
            raise

        except Exception as error:
            logger.exception("Internal service failure")
            raise RpcError(StatusCode.INTERNAL, "Internal server error") from error


# ============================================================
# 7. CLIENT STUB
# ============================================================

class UserServiceStub:
    def __init__(self, server: RpcServer):
        self.server = server

    def _context(
        self,
        metadata: dict[str, str] | None = None,
        timeout: float | None = 5.0,
    ) -> RpcContext:
        if timeout is not None and timeout <= 0:
            raise ValueError("Timeout must be positive")

        deadline = (
            time.monotonic() + timeout
            if timeout is not None
            else None
        )

        return RpcContext(
            metadata=dict(metadata or {}),
            deadline=deadline,
        )

    def get_user(
        self,
        user_id: int,
        timeout: float = 5.0,
    ) -> User:
        context = self._context(
            {"client": "python-client"},
            timeout,
        )

        request = UserRequest(user_id)

        # Serialization and deserialization demonstrate message boundaries.
        encoded_request = request.serialize()
        decoded_request = UserRequest.deserialize(encoded_request)

        response = self.server.invoke(
            "GetUser",
            decoded_request,
            context,
        )

        return User.deserialize(response.serialize())

    def list_users(
        self,
        timeout: float = 5.0,
    ) -> Iterator[User]:
        context = self._context(timeout=timeout)

        response_stream = self.server.invoke(
            "ListUsers",
            UserRequest(1),
            context,
        )

        for user in response_stream:
            yield User.deserialize(user.serialize())

    def upload_users(
        self,
        users: Iterable[User],
        timeout: float = 5.0,
    ) -> dict[str, int]:
        context = self._context(timeout=timeout)

        encoded_users = (
            User.deserialize(user.serialize())
            for user in users
        )

        return self.server.invoke(
            "UploadUsers",
            encoded_users,
            context,
        )

    def synchronize_users(
        self,
        requests: Iterable[UserRequest],
        timeout: float = 5.0,
    ) -> Iterator[User]:
        context = self._context(timeout=timeout)

        decoded_requests = (
            UserRequest.deserialize(request.serialize())
            for request in requests
        )

        responses = self.server.invoke(
            "SynchronizeUsers",
            decoded_requests,
            context,
        )

        yield from responses


# ============================================================
# 8. CONCURRENT CLIENT EXECUTION
# ============================================================

def execute_concurrent_requests(
    stub: UserServiceStub,
    user_ids: list[int],
) -> list[User | str]:
    results: list[User | str] = []

    def execute(user_id: int) -> User | str:
        try:
            return stub.get_user(user_id)
        except RpcError as error:
            return str(error)

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as executor:
        futures = [
            executor.submit(execute, user_id)
            for user_id in user_ids
        ]

        for future in futures:
            results.append(future.result())

    return results


# ============================================================
# 9. PRODUCTION-STYLE VALIDATION
# ============================================================

def validate_payload(payload: bytes, maximum_size: int = 1024 * 1024) -> None:
    if not isinstance(payload, bytes):
        raise TypeError("RPC payload must be bytes")

    if len(payload) > maximum_size:
        raise RpcError(
            StatusCode.RESOURCE_EXHAUSTED,
            "Message exceeds configured size limit",
        )


def run_tests() -> None:
    user = User(10, "Test User", "test@example.com")

    assert User.deserialize(user.serialize()) == user

    request = UserRequest(10)
    assert UserRequest.deserialize(request.serialize()) == request

    assert decode_varint(encode_varint(300))[0] == 300

    try:
        User(0, "Invalid", "invalid@example.com")
        raise AssertionError("Invalid ID was accepted")
    except ValueError:
        pass

    try:
        UserRequest.deserialize(b"\x0a\x05\x01")
        raise AssertionError("Invalid payload was accepted")
    except ValueError:
        pass

    try:
        validate_payload(b"x" * 20, maximum_size=10)
        raise AssertionError("Oversized message was accepted")
    except RpcError as error:
        assert error.code == StatusCode.RESOURCE_EXHAUSTED

    print("All Python tests passed.")


# ============================================================
# 10. APPLICATION ENTRY POINT
# ============================================================

def main() -> None:
    run_tests()

    service = UserService()
    server = RpcServer()

    server.register(
        "GetUser",
        "UNARY",
        service.get_user,
    )

    server.register(
        "ListUsers",
        "SERVER_STREAMING",
        service.list_users,
    )

    server.register(
        "UploadUsers",
        "CLIENT_STREAMING",
        service.upload_users,
    )

    server.register(
        "SynchronizeUsers",
        "BIDI_STREAMING",
        service.synchronize_users,
    )

    server.start()
    stub = UserServiceStub(server)

    try:
        print("\nUNARY RPC")
        print(stub.get_user(1))

        print("\nSERVER STREAMING RPC")
        for user in stub.list_users():
            print(user)

        print("\nCLIENT STREAMING RPC")
        uploaded = [
            User(10, "Emma", "emma@example.com"),
            User(11, "Frank", "frank@example.com"),
        ]
        print(stub.upload_users(uploaded))

        print("\nBIDIRECTIONAL STREAMING RPC")
        requests = [
            UserRequest(1),
            UserRequest(2),
            UserRequest(3),
        ]

        for response in stub.synchronize_users(requests):
            print(response)

        print("\nERROR HANDLING")
        try:
            stub.get_user(999)
        except RpcError as error:
            print(error)

        print("\nCONCURRENT REQUESTS")
        for result in execute_concurrent_requests(
            stub,
            [1, 2, 3, 999],
        ):
            print(result)

    finally:
        server.stop()


if __name__ == "__main__":
    main()
