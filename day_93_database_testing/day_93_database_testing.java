import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.Supplier;

/*
 * Database Testing: Enterprise Transaction and Isolation Laboratory.
 *
 * Java 17 implementation.
 *
 * Features:
 * - Enterprise domain modeling
 * - Database fixtures
 * - Independent database instances
 * - Transaction lifecycle
 * - Optimistic concurrency
 * - Snapshot isolation simulation
 * - Constraint validation
 * - Transaction rollback
 * - Service-layer validation
 * - Automated test execution
 *
 * Compile:
 * javac DatabaseTesting.java
 *
 * Run:
 * java DatabaseTesting
 */

public class DatabaseTesting {

    // ========================================================
    // 1. DOMAIN TYPES
    // ========================================================

    enum TransactionState {
        ACTIVE,
        COMMITTED,
        ROLLED_BACK
    }

    record Account(
        int id,
        String owner,
        double balance
    ) {
        Account {
            if (id <= 0) {
                throw new ConstraintViolation("Invalid account ID");
            }

            if (owner == null || owner.isBlank()) {
                throw new ConstraintViolation("Owner is required");
            }

            if (!Double.isFinite(balance) || balance < 0) {
                throw new ConstraintViolation("Invalid balance");
            }
        }

        Account withBalance(double newBalance) {
            return new Account(id, owner, newBalance);
        }
    }

    record LedgerEntry(
        String transactionId,
        int sourceId,
        int destinationId,
        double amount
    ) {}

    // ========================================================
    // 2. CUSTOM EXCEPTIONS
    // ========================================================

    static class DatabaseException extends RuntimeException {
        DatabaseException(String message) {
            super(message);
        }
    }

    static class ConstraintViolation extends DatabaseException {
        ConstraintViolation(String message) {
            super(message);
        }
    }

    static class SerializationConflict extends DatabaseException {
        SerializationConflict(String message) {
            super(message);
        }
    }

    static class InvalidTransactionState extends DatabaseException {
        InvalidTransactionState(String message) {
            super(message);
        }
    }

    // ========================================================
    // 3. DATABASE
    // ========================================================

    static final class TestDatabase {

        private final String name;

        private Map<Integer, Account> accounts = new HashMap<>();

        private List<LedgerEntry> ledger = new ArrayList<>();

        private final AtomicLong version = new AtomicLong();

        TestDatabase(String name) {

            if (name == null || name.isBlank()) {
                throw new IllegalArgumentException(
                    "Database name is required"
                );
            }

            this.name = name;
        }

        synchronized void seed(List<Account> fixtures) {

            if (!accounts.isEmpty()) {
                throw new DatabaseException(
                    "Database is already initialized"
                );
            }

            Map<Integer, Account> temporary = new HashMap<>();

            for (Account account : fixtures) {

                Objects.requireNonNull(account);

                if (temporary.putIfAbsent(account.id(), account) != null) {
                    throw new ConstraintViolation(
                        "Duplicate account ID"
                    );
                }

                boolean duplicateOwner = temporary.values()
                    .stream()
                    .filter(value -> value.id() != account.id())
                    .anyMatch(value -> value.owner().equals(account.owner()));

                if (duplicateOwner) {
                    throw new ConstraintViolation(
                        "Duplicate account owner"
                    );
                }
            }

            accounts = temporary;
            version.incrementAndGet();
        }

        synchronized Account getAccount(int id) {

            Account account = accounts.get(id);

            if (account == null) {
                throw new ConstraintViolation("Account not found");
            }

            return account;
        }

        synchronized Map<Integer, Account> accountSnapshot() {
            return new HashMap<>(accounts);
        }

        synchronized List<LedgerEntry> ledgerSnapshot() {
            return List.copyOf(ledger);
        }

        synchronized long getVersion() {
            return version.get();
        }

        synchronized void reset(List<Account> fixtures) {

            accounts = new HashMap<>();
            ledger = new ArrayList<>();

            version.incrementAndGet();

            seed(fixtures);
        }

        synchronized double totalBalance() {

            return accounts.values()
                .stream()
                .mapToDouble(Account::balance)
                .sum();
        }

        synchronized void apply(
            long expectedVersion,
            Map<Integer, Account> newAccounts,
            List<LedgerEntry> newLedger
        ) {

            if (version.get() != expectedVersion) {
                throw new SerializationConflict(
                    "Database version changed during transaction"
                );
            }

            accounts = new HashMap<>(newAccounts);
            ledger = new ArrayList<>(newLedger);

            version.incrementAndGet();
        }

        String name() {
            return name;
        }
    }

    // ========================================================
    // 4. TRANSACTION SERVICE
    // ========================================================

    static final class DatabaseTransaction {

        private final TestDatabase database;

        private final long snapshotVersion;

        private final Map<Integer, Account> workingAccounts;

        private final List<LedgerEntry> workingLedger;

        private TransactionState state = TransactionState.ACTIVE;

        DatabaseTransaction(TestDatabase database) {

            this.database = database;
            this.snapshotVersion = database.getVersion();

            this.workingAccounts = database.accountSnapshot();
            this.workingLedger = new ArrayList<>(
                database.ledgerSnapshot()
            );
        }

        private void ensureActive() {

            if (state != TransactionState.ACTIVE) {
                throw new InvalidTransactionState(
                    "Transaction is " + state
                );
            }
        }

        Account getAccount(int id) {

            ensureActive();

            Account account = workingAccounts.get(id);

            if (account == null) {
                throw new ConstraintViolation("Unknown account");
            }

            return account;
        }

        void transfer(
            int sourceId,
            int destinationId,
            double amount
        ) {

            ensureActive();

            if (sourceId == destinationId) {
                throw new ConstraintViolation(
                    "Accounts must differ"
                );
            }

            if (!Double.isFinite(amount) || amount <= 0) {
                throw new ConstraintViolation(
                    "Transfer amount must be positive"
                );
            }

            Account source = getAccount(sourceId);
            Account destination = getAccount(destinationId);

            if (source.balance() < amount) {
                throw new ConstraintViolation(
                    "Insufficient funds"
                );
            }

            // Both changes remain private until commit.
            workingAccounts.put(
                sourceId,
                source.withBalance(source.balance() - amount)
            );

            workingAccounts.put(
                destinationId,
                destination.withBalance(destination.balance() + amount)
            );

            workingLedger.add(
                new LedgerEntry(
                    UUID.randomUUID().toString(),
                    sourceId,
                    destinationId,
                    amount
                )
            );
        }

        void commit() {

            ensureActive();

            try {
                database.apply(
                    snapshotVersion,
                    workingAccounts,
                    workingLedger
                );

                state = TransactionState.COMMITTED;

            } catch (SerializationConflict exception) {

                state = TransactionState.ROLLED_BACK;

                throw exception;
            }
        }

        void rollback() {

            ensureActive();

            workingAccounts.clear();
            workingLedger.clear();

            state = TransactionState.ROLLED_BACK;
        }

        TransactionState state() {
            return state;
        }
    }

    // ========================================================
    // 5. ENTERPRISE FIXTURE SERVICE
    // ========================================================

    static final class FixtureService {

        static List<Account> standardFixtures() {

            return List.of(
                new Account(1, "Alice", 1000),
                new Account(2, "Bob", 500),
                new Account(3, "Charlie", 250)
            );
        }

        static TestDatabase create(String name) {

            TestDatabase database = new TestDatabase(name);

            database.seed(standardFixtures());

            return database;
        }
    }

    // ========================================================
    // 6. TEST FRAMEWORK
    // ========================================================

    record TestResult(
        String name,
        boolean passed,
        String message
    ) {}

    static final class TestRunner {

        private final List<TestResult> results = new ArrayList<>();

        void test(String name, Runnable operation) {

            try {

                operation.run();

                results.add(
                    new TestResult(name, true, "Passed")
                );

            } catch (Throwable exception) {

                results.add(
                    new TestResult(
                        name,
                        false,
                        exception.getMessage()
                    )
                );
            }
        }

        static void require(
            boolean condition,
            String message
        ) {

            if (!condition) {
                throw new AssertionError(message);
            }
        }

        boolean report() {

            long passed = results.stream()
                .filter(TestResult::passed)
                .count();

            results.forEach(result -> System.out.printf(
                "[%s] %s: %s%n",
                result.passed() ? "PASS" : "FAIL",
                result.name(),
                result.message()
            ));

            System.out.println("------------------------------------");
            System.out.println("Total: " + results.size());
            System.out.println("Passed: " + passed);
            System.out.println("Failed: " + (results.size() - passed));

            return passed == results.size();
        }
    }

    // ========================================================
    // 7. INTEGRATION TEST SCENARIOS
    // ========================================================

    static void registerTests(TestRunner runner) {

        runner.test("Independent database isolation", () -> {

            TestDatabase first = FixtureService.create("first");
            TestDatabase second = FixtureService.create("second");

            DatabaseTransaction transaction =
                new DatabaseTransaction(first);

            transaction.transfer(1, 2, 100);
            transaction.commit();

            TestRunner.require(
                first.getAccount(1).balance() == 900,
                "First database update failed"
            );

            TestRunner.require(
                second.getAccount(1).balance() == 1000,
                "Database isolation failed"
            );
        });

        runner.test("Successful atomic transfer", () -> {

            TestDatabase database = FixtureService.create("atomic");

            DatabaseTransaction transaction =
                new DatabaseTransaction(database);

            transaction.transfer(1, 2, 200);
            transaction.commit();

            TestRunner.require(
                database.getAccount(1).balance() == 800,
                "Debit incorrect"
            );

            TestRunner.require(
                database.getAccount(2).balance() == 700,
                "Credit incorrect"
            );

            TestRunner.require(
                database.ledgerSnapshot().size() == 1,
                "Ledger record missing"
            );
        });

        runner.test("Transaction rollback", () -> {

            TestDatabase database = FixtureService.create("rollback");

            double original = database.totalBalance();

            DatabaseTransaction transaction =
                new DatabaseTransaction(database);

            transaction.transfer(1, 2, 100);
            transaction.rollback();

            TestRunner.require(
                database.getAccount(1).balance() == 1000,
                "Debit persisted after rollback"
            );

            TestRunner.require(
                database.totalBalance() == original,
                "Rollback changed total balance"
            );

            TestRunner.require(
                database.ledgerSnapshot().isEmpty(),
                "Rollback retained ledger entry"
            );
        });

        runner.test("Constraint enforcement", () -> {

            TestDatabase database = FixtureService.create("constraints");

            DatabaseTransaction transaction =
                new DatabaseTransaction(database);

            boolean rejected = false;

            try {
                transaction.transfer(1, 2, -10);
            } catch (ConstraintViolation exception) {
                rejected = true;
            }

            TestRunner.require(
                rejected,
                "Negative amount accepted"
            );

            transaction.rollback();
        });

        runner.test("Insufficient funds", () -> {

            TestDatabase database = FixtureService.create("funds");

            DatabaseTransaction transaction =
                new DatabaseTransaction(database);

            boolean rejected = false;

            try {
                transaction.transfer(2, 1, 10000);
            } catch (ConstraintViolation exception) {
                rejected = true;
            }

            TestRunner.require(
                rejected,
                "Insufficient funds accepted"
            );

            transaction.rollback();
        });

        runner.test("Unknown account", () -> {

            TestDatabase database = FixtureService.create("missing");

            DatabaseTransaction transaction =
                new DatabaseTransaction(database);

            boolean rejected = false;

            try {
                transaction.transfer(1, 99, 10);
            } catch (ConstraintViolation exception) {
                rejected = true;
            }

            TestRunner.require(
                rejected,
                "Unknown account accepted"
            );

            transaction.rollback();
        });

        runner.test("Optimistic concurrency conflict", () -> {

            TestDatabase database = FixtureService.create("concurrent");

            DatabaseTransaction first =
                new DatabaseTransaction(database);

            DatabaseTransaction second =
                new DatabaseTransaction(database);

            first.transfer(1, 2, 100);
            second.transfer(1, 3, 100);

            first.commit();

            boolean conflict = false;

            try {
                second.commit();
            } catch (SerializationConflict exception) {
                conflict = true;
            }

            TestRunner.require(
                conflict,
                "Stale transaction committed"
            );

            TestRunner.require(
                database.getAccount(1).balance() == 900,
                "Unexpected source balance"
            );

            TestRunner.require(
                database.getAccount(3).balance() == 250,
                "Conflicting write persisted"
            );
        });

        runner.test("Transaction lifecycle enforcement", () -> {

            TestDatabase database = FixtureService.create("lifecycle");

            DatabaseTransaction transaction =
                new DatabaseTransaction(database);

            transaction.commit();

            boolean rejected = false;

            try {
                transaction.transfer(1, 2, 10);
            } catch (InvalidTransactionState exception) {
                rejected = true;
            }

            TestRunner.require(
                rejected,
                "Committed transaction accepted writes"
            );
        });

        runner.test("Fixture restoration", () -> {

            TestDatabase database = FixtureService.create("fixtures");

            DatabaseTransaction transaction =
                new DatabaseTransaction(database);

            transaction.transfer(1, 2, 100);
            transaction.commit();

            database.reset(FixtureService.standardFixtures());

            TestRunner.require(
                database.getAccount(1).balance() == 1000,
                "Fixture reset failed"
            );

            TestRunner.require(
                database.ledgerSnapshot().isEmpty(),
                "Ledger was not cleared"
            );
        });
    }

    // ========================================================
    // 8. APPLICATION ENTRY POINT
    // ========================================================

    public static void main(String[] args) {

        System.out.println("DATABASE TESTING LABORATORY");
        System.out.println("====================================");

        TestRunner runner = new TestRunner();

        registerTests(runner);

        boolean success = runner.report();

        if (!success) {
            System.exit(1);
        }
    }
}
