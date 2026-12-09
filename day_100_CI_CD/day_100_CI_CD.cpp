#include <algorithm>
#include <chrono>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <optional>
#include <regex>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

using namespace std;

class GovernanceError : public runtime_error {
public:
    explicit GovernanceError(const string& message)
        : runtime_error(message) {}
};

enum class CheckStatus {
    PENDING,
    PASSED,
    FAILED,
    SKIPPED
};

enum class ReviewDecision {
    APPROVED,
    CHANGES_REQUESTED,
    COMMENTED
};

enum class PullRequestState {
    DRAFT,
    OPEN,
    MERGED,
    CLOSED
};

struct Commit {
    string id;
    string author;
    string message;
    vector<string> changedFiles;

    void validate() const {
        static const regex hashPattern("^[a-f0-9]{7,40}$");

        if (!regex_match(id, hashPattern)) {
            throw GovernanceError("Invalid commit identifier");
        }

        if (author.empty() || message.empty()) {
            throw GovernanceError("Commit metadata is incomplete");
        }
    }
};

class Branch {
private:
    string name_;
    bool protected_;
    vector<Commit> commits_;

public:
    Branch(string name, bool protectedBranch = false)
        : name_(move(name)), protected_(protectedBranch) {
        if (name_.empty()) {
            throw GovernanceError("Branch name is required");
        }
    }

    const string& name() const {
        return name_;
    }

    bool isProtected() const {
        return protected_;
    }

    string head() const {
        if (commits_.empty()) return "";
        return commits_.back().id;
    }

    const vector<Commit>& commits() const {
        return commits_;
    }

    void append(const Commit& commit) {
        commit.validate();

        auto found = find_if(
            commits_.begin(),
            commits_.end(),
            [&](const Commit& existing) {
                return existing.id == commit.id;
            }
        );

        if (found != commits_.end()) {
            throw GovernanceError("Duplicate commit");
        }

        commits_.push_back(commit);
    }

    size_t size() const {
        return commits_.size();
    }
};

struct Review {
    string reviewer;
    string commitId;
    ReviewDecision decision;
    bool dismissed = false;
};

struct StatusCheck {
    string name;
    string commitId;
    CheckStatus status;
    string details;
};

struct GovernancePolicy {
    size_t requiredApprovals = 2;
    set<string> requiredChecks{
        "unit",
        "integration",
        "security",
        "build"
    };

    bool requireResolvedConversations = true;
    bool requireLinearHistory = true;
    bool prohibitDirectPush = true;
    bool prohibitForcePush = true;
    bool prohibitBranchDeletion = true;
    bool allowAdminBypass = false;
};

class PullRequest {
private:
    int number_;
    string author_;
    Branch& source_;
    Branch& target_;

    string baseSnapshot_;
    PullRequestState state_;

    vector<Review> reviews_;
    map<string, StatusCheck> checks_;
    size_t unresolvedConversations_ = 0;

public:
    PullRequest(
        int number,
        string author,
        Branch& source,
        Branch& target,
        bool draft = false
    )
        : number_(number),
          author_(move(author)),
          source_(source),
          target_(target),
          baseSnapshot_(target.head()),
          state_(draft ? PullRequestState::DRAFT : PullRequestState::OPEN) {

        if (source.name() == target.name() || source.size() == 0) {
            throw GovernanceError("Invalid Pull Request branches");
        }
    }

    int number() const {
        return number_;
    }

    const string& author() const {
        return author_;
    }

    Branch& source() {
        return source_;
    }

    Branch& target() {
        return target_;
    }

    PullRequestState state() const {
        return state_;
    }

    void activate() {
        if (state_ != PullRequestState::DRAFT) {
            throw GovernanceError("PR is not a draft");
        }
        state_ = PullRequestState::OPEN;
    }

    void addReview(const Review& review) {
        if (state_ != PullRequestState::OPEN) {
            throw GovernanceError("PR is not open");
        }

        if (review.reviewer == author_) {
            throw GovernanceError("Self-approval is prohibited");
        }

        reviews_.push_back(review);
    }

    void dismissReview(const string& reviewer) {
        for (auto& review : reviews_) {
            if (review.reviewer == reviewer) {
                review.dismissed = true;
            }
        }
    }

    void recordCheck(const StatusCheck& check) {
        if (state_ != PullRequestState::OPEN) {
            throw GovernanceError("Cannot update closed PR checks");
        }

        checks_[check.name] = check;
    }

    void addConversation() {
        ++unresolvedConversations_;
    }

    void resolveConversation() {
        if (unresolvedConversations_ == 0) {
            throw GovernanceError("No unresolved conversation");
        }
        --unresolvedConversations_;
    }

    void synchronizeBase() {
        if (state_ != PullRequestState::OPEN) {
            throw GovernanceError("PR cannot synchronize");
        }
        baseSnapshot_ = target_.head();
    }

    void close() {
        if (state_ == PullRequestState::MERGED) {
            throw GovernanceError("Merged PR cannot be closed");
        }
        state_ = PullRequestState::CLOSED;
    }

    void markMerged() {
        state_ = PullRequestState::MERGED;
    }

    vector<string> currentApprovals(
        const set<string>& eligibleReviewers
    ) const {
        map<string, ReviewDecision> latest;

        for (const auto& review : reviews_) {
            if (
                eligibleReviewers.count(review.reviewer) &&
                !review.dismissed &&
                review.commitId == source_.head()
            ) {
                latest[review.reviewer] = review.decision;
            }
        }

        vector<string> result;

        for (const auto& [reviewer, decision] : latest) {
            if (decision == ReviewDecision::APPROVED) {
                result.push_back(reviewer);
            }
        }

        return result;
    }

    bool hasActiveChangeRequest() const {
        map<string, ReviewDecision> latest;

        for (const auto& review : reviews_) {
            if (!review.dismissed) {
                latest[review.reviewer] = review.decision;
            }
        }

        return any_of(
            latest.begin(),
            latest.end(),
            [](const auto& item) {
                return item.second == ReviewDecision::CHANGES_REQUESTED;
            }
        );
    }

    const map<string, StatusCheck>& checks() const {
        return checks_;
    }

    size_t unresolvedConversations() const {
        return unresolvedConversations_;
    }

    string baseSnapshot() const {
        return baseSnapshot_;
    }
};

struct MergeDecision {
    bool eligible = false;
    vector<string> reasons;
    size_t approvalCount = 0;
};

class GovernanceEngine {
private:
    GovernancePolicy policy_;
    set<string> eligibleReviewers_;

public:
    GovernanceEngine(
        GovernancePolicy policy,
        set<string> reviewers
    )
        : policy_(move(policy)),
          eligibleReviewers_(move(reviewers)) {}

    MergeDecision evaluate(const PullRequest& pr) const {
        MergeDecision decision;

        if (pr.state() != PullRequestState::OPEN) {
            decision.reasons.push_back("PR is not open");
        }

        if (pr.source().head().empty()) {
            decision.reasons.push_back("Source branch has no commit");
        }

        if (pr.baseSnapshot() != pr.target().head()) {
            decision.reasons.push_back("Target branch has advanced");
        }

        if (pr.hasActiveChangeRequest()) {
            decision.reasons.push_back("Changes requested");
        }

        decision.approvalCount =
            pr.currentApprovals(eligibleReviewers_).size();

        if (decision.approvalCount < policy_.requiredApprovals) {
            decision.reasons.push_back("Insufficient approvals");
        }

        for (const auto& name : policy_.requiredChecks) {
            auto it = pr.checks().find(name);

            if (
                it == pr.checks().end() ||
                it->second.status != CheckStatus::PASSED ||
                it->second.commitId != pr.source().head()
            ) {
                decision.reasons.push_back(
                    "Missing, failed, or stale check: " + name
                );
            }
        }

        if (
            policy_.requireResolvedConversations &&
            pr.unresolvedConversations() > 0
        ) {
            decision.reasons.push_back(
                "Unresolved review conversations"
            );
        }

        decision.eligible = decision.reasons.empty();
        return decision;
    }

    string merge(PullRequest& pr) const {
        const MergeDecision decision = evaluate(pr);

        if (!decision.eligible) {
            string message = "Merge denied: ";

            for (const auto& reason : decision.reasons) {
                message += reason + "; ";
            }

            throw GovernanceError(message);
        }

        const string payload =
            pr.source().head() + pr.target().head() +
            to_string(pr.number());

        const size_t hash = hash<string>{}(payload);

        string mergeId = to_string(hash);
        mergeId = string(7 - min<size_t>(7, mergeId.size()), '0')
                  + mergeId;
        mergeId = mergeId.substr(0, 40);

        Commit mergeCommit{
            mergeId,
            "merge-service",
            "Merge Pull Request #" + to_string(pr.number()),
            {}
        };

        pr.target().append(mergeCommit);
        pr.markMerged();

        return mergeId;
    }
};


struct PipelineStage {
    string name;
    function<bool()> execute;
    bool required = true;
};

class PipelineEngine {
private:
    vector<PipelineStage> stages_;

public:
    explicit PipelineEngine(vector<PipelineStage> stages)
        : stages_(move(stages)) {}

    vector<StatusCheck> execute(const string& commitId) const {
        vector<StatusCheck> results;

        for (const auto& stage : stages_) {
            bool passed = false;
            string details;

            try {
                passed = stage.execute();
                details = passed ? "Passed" : "Failed";
            } catch (const exception& error) {
                details = error.what();
            }

            results.push_back({
                stage.name,
                commitId,
                passed ? CheckStatus::PASSED : CheckStatus::FAILED,
                details
            });

            if (!passed && stage.required) {
                break;
            }
        }

        return results;
    }
};


int main() {
    try {
        GovernancePolicy policy;
        policy.requiredApprovals = 2;

        Branch mainBranch("main", true);
        Branch featureBranch("feature/payment-validation");

        featureBranch.append({
            "a1234567",
            "developer",
            "Add payment validation",
            {"src/payment.cpp", "tests/payment.cpp"}
        });

        PullRequest pr(
            101,
            "developer",
            featureBranch,
            mainBranch
        );

        vector<PipelineStage> stages{
            {
                "unit",
                [] { return 10 * 2 == 20; },
                true
            },
            {
                "integration",
                [] { return true; },
                true
            },
            {
                "security",
                [] { return true; },
                true
            },
            {
                "build",
                [&] { return featureBranch.size() > 0; },
                true
            }
        };

        PipelineEngine pipeline(stages);

        for (const auto& check : pipeline.execute(featureBranch.head())) {
            pr.recordCheck(check);
            cout << check.name << ": "
                 << (check.status == CheckStatus::PASSED
                     ? "PASSED" : "FAILED")
                 << '\n';
        }

        pr.addReview({
            "alice",
            featureBranch.head(),
            ReviewDecision::APPROVED,
            false
        });

        pr.addReview({
            "bob",
            featureBranch.head(),
            ReviewDecision::APPROVED,
            false
        });

        pr.addConversation();
        pr.resolveConversation();

        GovernanceEngine engine(
            policy,
            {"alice", "bob", "carol"}
        );

        const MergeDecision decision = engine.evaluate(pr);

        cout << "\nMerge eligibility: "
             << (decision.eligible ? "ELIGIBLE" : "BLOCKED")
             << '\n';

        cout << "Current approvals: "
             << decision.approvalCount << '\n';

        for (const auto& reason : decision.reasons) {
            cout << "Blocked by: " << reason << '\n';
        }

        if (decision.eligible) {
            cout << "Merge commit: " << engine.merge(pr) << '\n';
        }

        cout << "\nRepository state: "
             << (pr.state() == PullRequestState::MERGED
                 ? "MERGED" : "NOT MERGED")
             << '\n';

        cout << "Target branch commits: "
             << mainBranch.size() << '\n';

    } catch (const exception& error) {
        cerr << "Governance failure: "
             << error.what() << '\n';
        return 1;
    }

    return 0;
}
