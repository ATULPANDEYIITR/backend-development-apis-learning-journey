#include <algorithm>
#include <cmath>
#include <cstdint>
#include <exception>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

/*
 * Database Testing: C++17 Transaction and Isolation Engine.
 *
 * Models:
 * - Database instances
 * - Transaction snapshots
 * - Commit and rollback
 * - Optimistic concurrency control
 * - Database fixtures
 * - Integrity constraints
 * - Merge-free transaction conflict detection
 * - Test execution and reporting
 *
 * Compile:
 * g++ -std=c++17 -Wall -Wextra -pedantic database_testing.cpp -o database_testing
 */

enum class TransactionState {
    ACTIVE,
    COMMITTED,
    ROLLED_BACK
};

struct Account {
    int id;
    std::string owner;
    double balance;
};

struct LedgerEntry {
    int source;
    int destination;
    double amount;
};

class DatabaseException : public std::runtime_error {
public:
    explicit DatabaseException(const std::string& message)
        : std::runtime_error(message) {}
};

class ConstraintViolation : public DatabaseException {
public:
    using DatabaseException::DatabaseException;
};

class SerializationConflict : public DatabaseException {
public:
    using DatabaseException::DatabaseException;
};

class TransactionStateException : public DatabaseException {
public:
    using DatabaseException::DatabaseException;
};

// ============================================================
// 1. DATABASE
// ============================================================

class Database {
public:
    using AccountTable = std::map<int, Account>;

private:
    AccountTable accounts_;
    std::vector<LedgerEntry> ledger_;
    std::uint64_t version_ = 0;
    std::string name_;

    friend class Transaction;

public:
    explicit Database(std::string name)
        : name_(std::move(name)) {

        if (name_.empty()) {
            throw std::invalid_argument("Database name is empty");
        }
    }

    void seed(const std::vector<Account>& fixtures) {

        if (!accounts_.empty()) {
            throw DatabaseException("Database already initialized");
        }

        std::set<std::string> owners;

        for (const auto& account : fixtures) {

            validate(account);

            if (accounts_.count(account.id)) {
                throw ConstraintViolation("Duplicate account ID");
            }

            if (!owners.insert(account.owner).second) {
                throw ConstraintViolation("Duplicate account owner");
            }

            accounts_.emplace(account.id, account);
        }

        ++version_;
    }

    static void validate(const Account& account) {

        if (account.id <= 0) {
            throw ConstraintViolation("Account ID must be positive");
        }

        if (account.owner.empty()) {
            throw ConstraintViolation("Owner is required");
        }

        if (!std::isfinite(account.balance) || account.balance < 0) {
            throw ConstraintViolation("Invalid account balance");
        }
    }

    const Account& get(int id) const {

        auto iterator = accounts_.find(id);

        if (iterator == accounts_.end()) {
            throw ConstraintViolation("Account not found");
        }

        return iterator->second;
    }

    double totalBalance() const {

        double total = 0;

        for (const auto& [id, account] : accounts_) {
            total += account.balance;
        }

        return total;
    }

    std::size_t transactionCount() const {
        return ledger_.size();
    }

    std::uint64_t version() const {
        return version_;
    }

    const std::string& name() const {
        return name_;
    }

    void reset(const std::vector<Account>& fixtures) {

        accounts_.clear();
        ledger_.clear();
        ++version_;

        seed(fixtures);
    }
};

// ============================================================
// 2. TRANSACTION
// ============================================================

class Transaction {
private:
    Database& database_;

    Database::AccountTable snapshot_;
    Database::AccountTable working_;
    std::vector<LedgerEntry> ledger_;

    std::uint64_t snapshotVersion_;
    TransactionState state_ = TransactionState::ACTIVE;

    void ensureActive() const {

        if (state_ != TransactionState::ACTIVE) {
            throw TransactionStateException(
                "Transaction is not active"
            );
        }
    }

public:
    explicit Transaction(Database& database)
        : database_(database),
          snapshot_(database.accounts_),
          working_(snapshot_),
          ledger_(database.ledger_),
          snapshotVersion_(database.version_) {}

    Transaction(const Transaction&) = delete;
    Transaction& operator=(const Transaction&) = delete;

    TransactionState state() const {
        return state_;
    }

    const Account& get(int id) const {

        ensureActive();

        auto iterator = working_.find(id);

        if (iterator == working_.end()) {
            throw ConstraintViolation("Account does not exist");
        }

        return iterator->second;
    }

    void transfer(int source, int destination, double amount) {

        ensureActive();

        if (source == destination) {
            throw ConstraintViolation(
                "Source and destination must differ"
            );
        }

        if (!std::isfinite(amount) || amount <= 0) {
            throw ConstraintViolation("Invalid transfer amount");
        }

        auto sourceIt = working_.find(source);
        auto destinationIt = working_.find(destination);

        if (sourceIt == working_.end() ||
            destinationIt == working_.end()) {
            throw ConstraintViolation("Unknown account");
        }

        if (sourceIt->second.balance < amount) {
            throw ConstraintViolation("Insufficient funds");
        }

        sourceIt->second.balance -= amount;
        destinationIt->second.balance += amount;

        Database::validate(sourceIt->second);
        Database::validate(destinationIt->second);

        ledger_.push_back({
            source,
            destination,
            amount
        });
    }

    void commit() {

        ensureActive();

        // Reject stale snapshots instead of silently overwriting changes.
        if (database_.version_ != snapshotVersion_) {
            state_ = TransactionState::ROLLED_BACK;

            throw SerializationConflict(
                "Concurrent transaction modified database"
            );
        }

        database_.accounts_ = std::move(working_);
        database_.ledger_ = std::move(ledger_);

        ++database_.version_;

        state_ = TransactionState::COMMITTED;
    }

    void rollback() {

        ensureActive();

        working_.clear();
        ledger_.clear();

        state_ = TransactionState::ROLLED_BACK;
    }
};

// ============================================================
// 3. FIXTURE FACTORY
// ============================================================

class FixtureFactory {
public:

    static std::vector<Account> accounts() {
        return {
            {1, "Alice", 1000.0},
            {2, "Bob", 500.0},
            {3, "Charlie", 250.0}
        };
    }

    static Database create(const std::string& name) {

        Database database(name);
        database.seed(accounts());

        return database;
    }
};

// ============================================================
// 4. TEST FRAMEWORK
// ============================================================

struct TestResult {
    std::string name;
    bool passed;
    std::string message;
};

class TestRunner {
private:
    std::vector<TestResult> results_;

public:

    template<typename Function>
    void run(const std::string& name, Function test) {

        try {
            test();

            results_.push_back({
                name,
                true,
                "Passed"
            });

        } catch (const std::exception& error) {

            results_.push_back({
                name,
                false,
                error.what()
            });
        }
    }

    static void require(bool condition, const std::string& message) {

        if (!condition) {
            throw std::runtime_error(message);
        }
    }

    bool report() const {

        int passed = 0;

        std::cout << "\nDATABASE TEST REPORT\n";
        std::cout << "========================================\n";

        for (const auto& result : results_) {

            std::cout
                << (result.passed ? "[PASS] " : "[FAIL] ")
                << result.name
                << " : "
                << result.message
                << '\n';

            if (result.passed) {
                ++passed;
            }
        }

        std::cout << "========================================\n";
        std::cout << "Total: " << results_.size() << '\n';
        std::cout << "Passed: " << passed << '\n';
        std::cout << "Failed: "
                  << results_.size() - passed << '\n';

        return passed == static_cast<int>(results_.size());
    }
};

// ============================================================
// 5. DATABASE TESTS
// ============================================================

int main() {

    TestRunner runner;

    runner.run("Independent database instances", [] {

        Database first = FixtureFactory::create("first");
        Database second = FixtureFactory::create("second");

        Transaction transaction(first);

        transaction.transfer(1, 2, 100);
        transaction.commit();

        TestRunner::require(
            first.get(1).balance == 900,
            "First database update missing"
        );

        TestRunner::require(
            second.get(1).balance == 1000,
            "Database isolation failed"
        );
    });

    runner.run("Atomic transaction commit", [] {

        Database database = FixtureFactory::create("atomic");

        Transaction transaction(database);

        transaction.transfer(1, 2, 200);
        transaction.commit();

        TestRunner::require(
            database.get(1).balance == 800,
            "Incorrect debit"
        );

        TestRunner::require(
            database.get(2).balance == 700,
            "Incorrect credit"
        );

        TestRunner::require(
            database.transactionCount() == 1,
            "Ledger entry missing"
        );
    });

    runner.run("Rollback preserves original state", [] {

        Database database = FixtureFactory::create("rollback");

        const double original = database.totalBalance();

        Transaction transaction(database);

        transaction.transfer(1, 2, 100);
        transaction.rollback();

        TestRunner::require(
            database.get(1).balance == 1000,
            "Rollback failed"
        );

        TestRunner::require(
            database.totalBalance() == original,
            "Total balance changed"
        );

        TestRunner::require(
            database.transactionCount() == 0,
            "Rolled-back ledger entry persisted"
        );
    });

    runner.run("Invalid transfer rejection", [] {

        Database database = FixtureFactory::create("validation");

        Transaction transaction(database);

        bool rejected = false;

        try {
            transaction.transfer(1, 2, -50);
        } catch (const ConstraintViolation&) {
            rejected = true;
        }

        TestRunner::require(rejected, "Negative amount accepted");

        transaction.rollback();
    });

    runner.run("Insufficient funds rejection", [] {

        Database database = FixtureFactory::create("funds");

        Transaction transaction(database);

        bool rejected = false;

        try {
            transaction.transfer(2, 1, 10000);
        } catch (const ConstraintViolation&) {
            rejected = true;
        }

        TestRunner::require(rejected, "Insufficient funds accepted");

        transaction.rollback();
    });

    runner.run("Missing account rejection", [] {

        Database database = FixtureFactory::create("missing");

        Transaction transaction(database);

        bool rejected = false;

        try {
            transaction.transfer(1, 99, 10);
        } catch (const ConstraintViolation&) {
            rejected = true;
        }

        TestRunner::require(rejected, "Unknown account accepted");

        transaction.rollback();
    });

    runner.run("Optimistic concurrency conflict", [] {

        Database database = FixtureFactory::create("concurrency");

        Transaction first(database);
        Transaction second(database);

        first.transfer(1, 2, 100);
        second.transfer(1, 3, 100);

        first.commit();

        bool conflict = false;

        try {
            second.commit();
        } catch (const SerializationConflict&) {
            conflict = true;
        }

        TestRunner::require(
            conflict,
            "Stale transaction was incorrectly committed"
        );

        TestRunner::require(
            database.get(1).balance == 900,
            "Unexpected account balance"
        );

        TestRunner::require(
            database.get(3).balance == 250,
            "Conflicting transaction was applied"
        );
    });

    runner.run("Transaction state enforcement", [] {

        Database database = FixtureFactory::create("state");

        Transaction transaction(database);

        transaction.commit();

        bool rejected = false;

        try {
            transaction.transfer(1, 2, 10);
        } catch (const TransactionStateException&) {
            rejected = true;
        }

        TestRunner::require(
            rejected,
            "Committed transaction accepted another operation"
        );
    });

    runner.run("Fixture reset", [] {

        Database database = FixtureFactory::create("fixtures");

        Transaction transaction(database);

        transaction.transfer(1, 2, 100);
        transaction.commit();

        database.reset(FixtureFactory::accounts());

        TestRunner::require(
            database.get(1).balance == 1000,
            "Fixture restoration failed"
        );

        TestRunner::require(
            database.transactionCount() == 0,
            "Ledger was not cleared"
        );
    });

    return runner.report() ? 0 : 1;
}
