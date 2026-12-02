#!/usr/bin/env python3
"""
Database Testing: Test Databases, Transactions, Fixtures, and Isolation.

A self-contained SQLite implementation demonstrating:
- Isolated test databases
- Transaction management and rollback
- Reusable fixtures
- Database isolation
- Unit and integration testing
- Constraint and integrity testing
- Concurrent transaction simulation
- Failure injection
- Test cleanup and reporting

Run:
    python database_testing.py
"""

from __future__ import annotations

import sqlite3
import unittest
import tempfile
import os
import threading
import time
from dataclasses import dataclass
from enum import Enum
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator


# ============================================================
# 1. DOMAIN TYPES
# ============================================================

class IsolationLevel(Enum):
    READ_UNCOMMITTED = "READ UNCOMMITTED"
    READ_COMMITTED = "READ COMMITTED"
    REPEATABLE_READ = "REPEATABLE READ"
    SERIALIZABLE = "SERIALIZABLE"


class TransactionState(Enum):
    ACTIVE = "ACTIVE"
    COMMITTED = "COMMITTED"
    ROLLED_BACK = "ROLLED_BACK"


@dataclass(frozen=True)
class Account:
    account_id: int
    owner: str
    balance: float


@dataclass
class TestResult:
    name: str
    status: str
    duration_ms: float
    error: str | None = None


# ============================================================
# 2. DATABASE CONNECTION FACTORY
# ============================================================

class DatabaseFactory:
    """Creates independent in-memory SQLite test databases."""

    @staticmethod
    def create() -> sqlite3.Connection:
        connection = sqlite3.connect(
            ":memory:",
            isolation_level=None,
            check_same_thread=False,
            timeout=5.0
        )

        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA foreign_keys = ON")
        connection.execute("PRAGMA busy_timeout = 5000")

        return connection


# ============================================================
# 3. DATABASE SCHEMA
# ============================================================

class SchemaManager:

    @staticmethod
    def create(connection: sqlite3.Connection) -> None:
        connection.executescript("""
            CREATE TABLE accounts (
                account_id INTEGER PRIMARY KEY,
                owner TEXT NOT NULL UNIQUE,
                balance REAL NOT NULL CHECK(balance >= 0),
                created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
            );

            CREATE TABLE transactions (
                transaction_id INTEGER PRIMARY KEY,
                source_id INTEGER NOT NULL,
                destination_id INTEGER NOT NULL,
                amount REAL NOT NULL CHECK(amount > 0),
                status TEXT NOT NULL
                    CHECK(status IN ('COMPLETED', 'FAILED')),
                created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,

                FOREIGN KEY(source_id)
                    REFERENCES accounts(account_id),

                FOREIGN KEY(destination_id)
                    REFERENCES accounts(account_id),

                CHECK(source_id <> destination_id)
            );

            CREATE INDEX idx_transactions_source
                ON transactions(source_id);

            CREATE INDEX idx_transactions_destination
                ON transactions(destination_id);
        """)


# ============================================================
# 4. FIXTURE MANAGEMENT
# ============================================================

class AccountFixtures:
    """Provides reusable and deterministic database fixtures."""

    @staticmethod
    def create_accounts(
        connection: sqlite3.Connection
    ) -> None:

        connection.executemany(
            """
            INSERT INTO accounts(account_id, owner, balance)
            VALUES (?, ?, ?)
            """,
            [
                (1, "Alice", 1000.0),
                (2, "Bob", 500.0),
                (3, "Charlie", 250.0)
            ]
        )

    @staticmethod
    def reset(connection: sqlite3.Connection) -> None:
        connection.execute("DELETE FROM transactions")
        connection.execute("DELETE FROM accounts")
        AccountFixtures.create_accounts(connection)


# ============================================================
# 5. TRANSACTION MANAGEMENT
# ============================================================

class TransactionManager:

    def __init__(self, connection: sqlite3.Connection):
        self.connection = connection
        self.state = TransactionState.COMMITTED

    @contextmanager
    def transaction(self) -> Iterator[sqlite3.Connection]:

        if self.connection.in_transaction:
            raise RuntimeError("Nested transactions are not supported")

        self.connection.execute("BEGIN IMMEDIATE")
        self.state = TransactionState.ACTIVE

        try:
            yield self.connection
            self.connection.commit()
            self.state = TransactionState.COMMITTED

        except Exception:
            self.connection.rollback()
            self.state = TransactionState.ROLLED_BACK
            raise


# ============================================================
# 6. BANKING SERVICE
# ============================================================

class BankingService:
    """Implements atomic transfers using parameterized SQL."""

    def __init__(self, connection: sqlite3.Connection):
        self.connection = connection
        self.transactions = TransactionManager(connection)

    def get_account(self, account_id: int) -> Account | None:

        row = self.connection.execute(
            """
            SELECT account_id, owner, balance
            FROM accounts
            WHERE account_id = ?
            """,
            (account_id,)
        ).fetchone()

        if row is None:
            return None

        return Account(
            account_id=row["account_id"],
            owner=row["owner"],
            balance=row["balance"]
        )

    def transfer(
        self,
        source_id: int,
        destination_id: int,
        amount: float,
        inject_failure: bool = False
    ) -> None:

        if amount <= 0:
            raise ValueError("Transfer amount must be positive")

        if source_id == destination_id:
            raise ValueError("Source and destination must differ")

        with self.transactions.transaction():

            source = self.get_account(source_id)
            destination = self.get_account(destination_id)

            if source is None or destination is None:
                raise ValueError("Account does not exist")

            if source.balance < amount:
                raise ValueError("Insufficient funds")

            self.connection.execute(
                """
                UPDATE accounts
                SET balance = balance - ?
                WHERE account_id = ?
                """,
                (amount, source_id)
            )

            if inject_failure:
                raise RuntimeError("Simulated application failure")

            self.connection.execute(
                """
                UPDATE accounts
                SET balance = balance + ?
                WHERE account_id = ?
                """,
                (amount, destination_id)
            )

            self.connection.execute(
                """
                INSERT INTO transactions(
                    source_id,
                    destination_id,
                    amount,
                    status
                )
                VALUES (?, ?, ?, 'COMPLETED')
                """,
                (source_id, destination_id, amount)
            )

    def total_balance(self) -> float:

        row = self.connection.execute(
            "SELECT COALESCE(SUM(balance), 0) AS total FROM accounts"
        ).fetchone()

        return float(row["total"])


# ============================================================
# 7. TEST DATABASE ISOLATION
# ============================================================

class IsolationDemonstrator:

    @staticmethod
    def demonstrate() -> None:

        first = DatabaseFactory.create()
        second = DatabaseFactory.create()

        SchemaManager.create(first)
        SchemaManager.create(second)

        AccountFixtures.create_accounts(first)

        count_first = first.execute(
            "SELECT COUNT(*) FROM accounts"
        ).fetchone()[0]

        count_second = second.execute(
            "SELECT COUNT(*) FROM accounts"
        ).fetchone()[0]

        assert count_first == 3
        assert count_second == 0

        print(
            "Independent databases:",
            f"database_1={count_first}, database_2={count_second}"
        )

        first.close()
        second.close()


# ============================================================
# 8. TRANSACTION ROLLBACK TEST
# ============================================================

class TransactionTests(unittest.TestCase):

    def setUp(self):
        self.connection = DatabaseFactory.create()
        SchemaManager.create(self.connection)
        AccountFixtures.create_accounts(self.connection)
        self.service = BankingService(self.connection)

    def tearDown(self):
        self.connection.close()

    def test_successful_transfer(self):

        self.service.transfer(1, 2, 100)

        self.assertEqual(
            self.service.get_account(1).balance,
            900
        )

        self.assertEqual(
            self.service.get_account(2).balance,
            600
        )

    def test_transaction_rollback(self):

        original_total = self.service.total_balance()

        with self.assertRaises(RuntimeError):
            self.service.transfer(
                1,
                2,
                100,
                inject_failure=True
            )

        self.assertEqual(
            self.service.get_account(1).balance,
            1000
        )

        self.assertEqual(
            self.service.get_account(2).balance,
            500
        )

        self.assertEqual(
            self.service.total_balance(),
            original_total
        )

        count = self.connection.execute(
            "SELECT COUNT(*) FROM transactions"
        ).fetchone()[0]

        self.assertEqual(count, 0)

    def test_insufficient_funds(self):

        with self.assertRaises(ValueError):
            self.service.transfer(2, 1, 10000)

    def test_invalid_transfer(self):

        with self.assertRaises(ValueError):
            self.service.transfer(1, 2, -10)

        with self.assertRaises(ValueError):
            self.service.transfer(1, 1, 10)

    def test_missing_account(self):

        with self.assertRaises(ValueError):
            self.service.transfer(1, 99, 10)

    def test_database_constraints(self):

        with self.assertRaises(sqlite3.IntegrityError):
            self.connection.execute(
                """
                INSERT INTO accounts(owner, balance)
                VALUES ('Invalid', -100)
                """
            )

    def test_foreign_key_constraint(self):

        with self.assertRaises(sqlite3.IntegrityError):
            self.connection.execute(
                """
                INSERT INTO transactions(
                    source_id,
                    destination_id,
                    amount,
                    status
                )
                VALUES (999, 2, 10, 'COMPLETED')
                """
            )

    def test_fixture_reset(self):

        self.service.transfer(1, 2, 100)

        AccountFixtures.reset(self.connection)

        self.assertEqual(
            self.service.get_account(1).balance,
            1000
        )

        count = self.connection.execute(
            "SELECT COUNT(*) FROM transactions"
        ).fetchone()[0]

        self.assertEqual(count, 0)

    def test_savepoint_rollback(self):

        connection = self.connection

        connection.execute("BEGIN")

        connection.execute(
            "UPDATE accounts SET balance = 900 WHERE account_id = 1"
        )

        connection.execute("SAVEPOINT nested_test")

        connection.execute(
            "UPDATE accounts SET balance = 400 WHERE account_id = 2"
        )

        connection.execute("ROLLBACK TO SAVEPOINT nested_test")

        connection.execute("RELEASE SAVEPOINT nested_test")

        self.assertEqual(
            self.service.get_account(1).balance,
            900
        )

        self.assertEqual(
            self.service.get_account(2).balance,
            500
        )

        connection.rollback()

        self.assertEqual(
            self.service.get_account(1).balance,
            1000
        )


# ============================================================
# 9. PERSISTENT TEST DATABASE
# ============================================================

class PersistentDatabaseTests:

    @staticmethod
    def run() -> None:

        with tempfile.TemporaryDirectory() as directory:

            database_path = Path(directory) / "test_database.sqlite"

            connection = sqlite3.connect(database_path)

            connection.execute("PRAGMA foreign_keys = ON")

            SchemaManager.create(connection)
            AccountFixtures.create_accounts(connection)

            connection.commit()
            connection.close()

            reopened = sqlite3.connect(database_path)

            reopened.execute("PRAGMA foreign_keys = ON")

            count = reopened.execute(
                "SELECT COUNT(*) FROM accounts"
            ).fetchone()[0]

            assert count == 3

            print("Persistent database verification:", count)

            reopened.close()


# ============================================================
# 10. TEST REPORTING
# ============================================================

class ReportingRunner(unittest.TextTestRunner):

    def run(self, test):

        start = time.perf_counter()

        result = super().run(test)

        elapsed = (time.perf_counter() - start) * 1000

        print("\nDATABASE TEST REPORT")
        print("=" * 45)
        print(f"Tests executed : {result.testsRun}")
        print(f"Failures       : {len(result.failures)}")
        print(f"Errors         : {len(result.errors)}")
        print(f"Duration       : {elapsed:.2f} ms")
        print(
            "Result         :",
            "PASS" if result.wasSuccessful() else "FAIL"
        )

        return result


# ============================================================
# 11. ENTRY POINT
# ============================================================

def main() -> int:

    print("=" * 55)
    print("DATABASE TESTING LABORATORY")
    print("=" * 55)

    IsolationDemonstrator.demonstrate()
    PersistentDatabaseTests.run()

    suite = unittest.defaultTestLoader.loadTestsFromTestCase(
        TransactionTests
    )

    result = ReportingRunner(verbosity=2).run(suite)

    return 0 if result.wasSuccessful() else 1


if __name__ == "__main__":
    raise SystemExit(main())
