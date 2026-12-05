#!/usr/bin/env python3
"""
Integration Testing: Service, Database, and Message Queue Integration.

Demonstrates:
- Service-to-service integration.
- SQLite database integration.
- Transactional outbox pattern.
- Message queue publishing and consumption.
- Idempotent message processing.
- Failure handling and rollback.
- End-to-end integration tests using unittest.
"""

from __future__ import annotations

import json
import logging
import sqlite3
import tempfile
import unittest
import uuid

from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable
from collections import deque
from contextlib import contextmanager


logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s: %(message)s"
)

logger = logging.getLogger("integration-testing")


class IntegrationError(Exception):
    """Base exception for integration failures."""


class ValidationError(IntegrationError):
    pass


class DatabaseError(IntegrationError):
    pass


class QueueError(IntegrationError):
    pass


class ServiceError(IntegrationError):
    pass


@dataclass(frozen=True)
class Order:
    order_id: str
    customer: str
    amount: float
    status: str


@dataclass(frozen=True)
class Message:
    message_id: str
    event_type: str
    payload: dict[str, Any]


class Database:
    """SQLite adapter with transactional outbox support."""

    def __init__(self, database_path: str):
        self.database_path = database_path
        self.initialize()

    def connect(self) -> sqlite3.Connection:
        connection = sqlite3.connect(
            self.database_path,
            timeout=5.0
        )
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA foreign_keys = ON")
        return connection

    def initialize(self) -> None:
        with self.connect() as connection:
            connection.executescript("""
                CREATE TABLE IF NOT EXISTS orders (
                    order_id TEXT PRIMARY KEY,
                    customer TEXT NOT NULL,
                    amount REAL NOT NULL CHECK(amount > 0),
                    status TEXT NOT NULL
                        CHECK(status IN ('PENDING', 'CONFIRMED'))
                );

                CREATE TABLE IF NOT EXISTS outbox (
                    message_id TEXT PRIMARY KEY,
                    event_type TEXT NOT NULL,
                    payload TEXT NOT NULL,
                    published INTEGER NOT NULL DEFAULT 0
                        CHECK(published IN (0, 1))
                );

                CREATE TABLE IF NOT EXISTS processed_messages (
                    message_id TEXT PRIMARY KEY,
                    processed_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
                );
            """)

    @contextmanager
    def transaction(self):
        connection = self.connect()
        try:
            connection.execute("BEGIN IMMEDIATE")
            yield connection
            connection.commit()
        except Exception:
            connection.rollback()
            raise
        finally:
            connection.close()

    def create_order(self, order: Order, message: Message) -> None:
        try:
            with self.transaction() as connection:
                connection.execute(
                    """
                    INSERT INTO orders
                    (order_id, customer, amount, status)
                    VALUES (?, ?, ?, ?)
                    """,
                    (
                        order.order_id,
                        order.customer,
                        order.amount,
                        order.status
                    )
                )

                connection.execute(
                    """
                    INSERT INTO outbox
                    (message_id, event_type, payload)
                    VALUES (?, ?, ?)
                    """,
                    (
                        message.message_id,
                        message.event_type,
                        json.dumps(message.payload)
                    )
                )
        except sqlite3.Error as exc:
            raise DatabaseError(
                f"Order transaction failed: {exc}"
            ) from exc

    def get_order(self, order_id: str) -> Order | None:
        with self.connect() as connection:
            row = connection.execute(
                "SELECT * FROM orders WHERE order_id = ?",
                (order_id,)
            ).fetchone()

        if row is None:
            return None

        return Order(
            row["order_id"],
            row["customer"],
            row["amount"],
            row["status"]
        )

    def get_pending_messages(self) -> list[Message]:
        with self.connect() as connection:
            rows = connection.execute(
                """
                SELECT * FROM outbox
                WHERE published = 0
                ORDER BY rowid
                """
            ).fetchall()

        return [
            Message(
                row["message_id"],
                row["event_type"],
                json.loads(row["payload"])
            )
            for row in rows
        ]

    def mark_published(self, message_id: str) -> None:
        with self.transaction() as connection:
            cursor = connection.execute(
                """
                UPDATE outbox SET published = 1
                WHERE message_id = ?
                """,
                (message_id,)
            )

            if cursor.rowcount != 1:
                raise DatabaseError("Outbox message not found")

    def process_message(self, message: Message) -> bool:
        """Returns False for an already processed message."""

        with self.transaction() as connection:
            cursor = connection.execute(
                """
                INSERT INTO processed_messages(message_id)
                VALUES (?)
                ON CONFLICT(message_id) DO NOTHING
                """,
                (message.message_id,)
            )

            if cursor.rowcount == 0:
                return False

            connection.execute(
                """
                UPDATE orders
                SET status = 'CONFIRMED'
                WHERE order_id = ?
                """,
                (message.payload["order_id"],)
            )

            return True


class MessageQueue:
    """Deterministic queue adapter for integration tests."""

    def __init__(self):
        self.messages: deque[Message] = deque()
        self.available = True

    def publish(self, message: Message) -> None:
        if not self.available:
            raise QueueError("Queue is unavailable")

        self.messages.append(message)

    def consume(self) -> Message | None:
        if not self.available:
            raise QueueError("Queue is unavailable")

        if not self.messages:
            return None

        return self.messages.popleft()


class OrderService:
    """Coordinates database and message queue interactions."""

    def __init__(self, database: Database):
        self.database = database

    def create_order(
        self,
        customer: str,
        amount: float
    ) -> Order:

        customer = customer.strip()

        if not customer:
            raise ValidationError("Customer is required")

        if isinstance(amount, bool) or not isinstance(
            amount, (int, float)
        ):
            raise ValidationError("Amount must be numeric")

        if amount <= 0:
            raise ValidationError("Amount must be positive")

        if amount > 1_000_000:
            raise ValidationError("Amount exceeds transaction limit")

        order = Order(
            str(uuid.uuid4()),
            customer,
            float(amount),
            "PENDING"
        )

        message = Message(
            str(uuid.uuid4()),
            "ORDER_CREATED",
            {
                "order_id": order.order_id,
                "customer": customer,
                "amount": float(amount)
            }
        )

        self.database.create_order(order, message)
        return order


class OutboxDispatcher:
    """Publishes committed database events to the queue."""

    def __init__(self, database: Database, queue: MessageQueue):
        self.database = database
        self.queue = queue

    def dispatch(self) -> int:
        published = 0

        for message in self.database.get_pending_messages():
            self.queue.publish(message)

            # A crash between publishing and marking may cause
            # redelivery. Consumers must therefore be idempotent.
            self.database.mark_published(message.message_id)
            published += 1

        return published


class OrderConsumer:
    def __init__(self, database: Database, queue: MessageQueue):
        self.database = database
        self.queue = queue

    def process_next(self) -> bool:
        message = self.queue.consume()

        if message is None:
            return False

        if message.event_type != "ORDER_CREATED":
            raise QueueError("Unsupported event type")

        self.database.process_message(message)
        return True


class IntegrationTests(unittest.TestCase):

    def setUp(self):
        self.temp_directory = tempfile.TemporaryDirectory()
        database_path = str(
            Path(self.temp_directory.name) / "integration.db"
        )

        self.database = Database(database_path)
        self.queue = MessageQueue()
        self.service = OrderService(self.database)
        self.dispatcher = OutboxDispatcher(
            self.database,
            self.queue
        )
        self.consumer = OrderConsumer(
            self.database,
            self.queue
        )

    def tearDown(self):
        self.temp_directory.cleanup()

    def test_complete_order_workflow(self):
        order = self.service.create_order("Customer A", 2500)

        self.assertEqual(order.status, "PENDING")
        self.assertEqual(self.dispatcher.dispatch(), 1)

        self.assertTrue(self.consumer.process_next())

        updated = self.database.get_order(order.order_id)

        self.assertIsNotNone(updated)
        self.assertEqual(updated.status, "CONFIRMED")

    def test_database_persistence(self):
        order = self.service.create_order("Customer B", 1000)

        retrieved = self.database.get_order(order.order_id)

        self.assertEqual(retrieved.customer, "Customer B")
        self.assertEqual(retrieved.amount, 1000)

    def test_queue_failure_preserves_outbox(self):
        self.service.create_order("Customer C", 500)
        self.queue.available = False

        with self.assertRaises(QueueError):
            self.dispatcher.dispatch()

        pending = self.database.get_pending_messages()

        self.assertEqual(len(pending), 1)

    def test_retry_after_queue_recovery(self):
        self.service.create_order("Customer D", 800)
        self.queue.available = False

        with self.assertRaises(QueueError):
            self.dispatcher.dispatch()

        self.queue.available = True

        self.assertEqual(self.dispatcher.dispatch(), 1)
        self.assertTrue(self.consumer.process_next())

    def test_duplicate_message_processing(self):
        order = self.service.create_order("Customer E", 300)
        self.dispatcher.dispatch()

        message = self.queue.messages[0]

        first = self.database.process_message(message)
        second = self.database.process_message(message)

        self.assertTrue(first)
        self.assertFalse(second)

        self.assertEqual(
            self.database.get_order(order.order_id).status,
            "CONFIRMED"
        )

    def test_invalid_order(self):
        with self.assertRaises(ValidationError):
            self.service.create_order("", 100)

        with self.assertRaises(ValidationError):
            self.service.create_order("Customer F", -10)

    def test_duplicate_order_transaction_rolls_back(self):
        order = self.service.create_order("Customer G", 700)

        duplicate_message = Message(
            str(uuid.uuid4()),
            "ORDER_CREATED",
            {"order_id": order.order_id}
        )

        with self.assertRaises(DatabaseError):
            self.database.create_order(order, duplicate_message)

        pending = self.database.get_pending_messages()

        self.assertEqual(len(pending), 1)

    def test_empty_queue(self):
        self.assertFalse(self.consumer.process_next())


def main():
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(
        IntegrationTests
    )

    result = unittest.TextTestRunner(verbosity=2).run(suite)

    if not result.wasSuccessful():
        raise SystemExit(1)

    print("\nAll integration tests passed.")


if __name__ == "__main__":
    main()
