#!/usr/bin/env python3
"""CI/CD pipeline and repository governance simulator.

Python 3.10+
Standard-library only.
"""

from __future__ import annotations

import hashlib
import json
import logging
import re
import sys
import unittest

from dataclasses import dataclass, field, asdict
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Callable, Optional


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
logger = logging.getLogger("cicd")


class PipelineError(Exception):
    pass


class ValidationError(PipelineError):
    pass


class PolicyError(PipelineError):
    pass


class StageStatus(str, Enum):
    PENDING = "pending"
    RUNNING = "running"
    PASSED = "passed"
    FAILED = "failed"
    SKIPPED = "skipped"


class PipelineStatus(str, Enum):
    QUEUED = "queued"
    RUNNING = "running"
    SUCCEEDED = "succeeded"
    FAILED = "failed"
    CANCELLED = "cancelled"


class PullRequestStatus(str, Enum):
    DRAFT = "draft"
    OPEN = "open"
    MERGED = "merged"
    CLOSED = "closed"


class ReviewState(str, Enum):
    APPROVED = "approved"
    CHANGES_REQUESTED = "changes_requested"
    COMMENTED = "commented"


@dataclass(frozen=True)
class Commit:
    commit_id: str
    author: str
    message: str
    created_at: datetime = field(
        default_factory=lambda: datetime.now(timezone.utc)
    )

    def __post_init__(self):
        if not re.fullmatch(r"[a-f0-9]{7,40}", self.commit_id):
            raise ValidationError("Invalid commit identifier.")
        if not self.author.strip() or not self.message.strip():
            raise ValidationError("Commit author and message are required.")


@dataclass
class Branch:
    name: str
    commits: list[Commit] = field(default_factory=list)

    def add_commit(self, commit: Commit):
        if self.commits and self.commits[-1].commit_id == commit.commit_id:
            raise ValidationError("Duplicate consecutive commit.")
        if any(c.commit_id == commit.commit_id for c in self.commits):
            raise ValidationError("Commit already exists in branch.")
        self.commits.append(commit)

    def contains(self, commit_id: str) -> bool:
        return any(c.commit_id == commit_id for c in self.commits)

    @property
    def head(self) -> Optional[str]:
        return self.commits[-1].commit_id if self.commits else None


@dataclass
class Review:
    reviewer: str
    state: ReviewState
    commit_id: str
    dismissed: bool = False
    submitted_at: datetime = field(
        default_factory=lambda: datetime.now(timezone.utc)
    )


@dataclass
class CheckResult:
    name: str
    status: StageStatus
    duration_seconds: float
    message: str = ""


@dataclass
class Stage:
    name: str
    action: Callable[[], bool]
    required: bool = True
    status: StageStatus = StageStatus.PENDING
    result: Optional[CheckResult] = None


@dataclass
class PipelineRun:
    run_id: str
    commit_id: str
    stages: list[Stage]
    status: PipelineStatus = PipelineStatus.QUEUED
    started_at: Optional[datetime] = None
    finished_at: Optional[datetime] = None
    results: list[CheckResult] = field(default_factory=list)

    def execute(self):
        if self.status != PipelineStatus.QUEUED:
            raise PipelineError("Pipeline can only execute once.")

        self.status = PipelineStatus.RUNNING
        self.started_at = datetime.now(timezone.utc)

        try:
            for stage in self.stages:
                stage.status = StageStatus.RUNNING
                started = datetime.now(timezone.utc)

                try:
                    passed = stage.action()
                except Exception as exc:
                    passed = False
                    message = f"{type(exc).__name__}: {exc}"
                else:
                    message = "Passed" if passed else "Check failed"

                duration = (
                    datetime.now(timezone.utc) - started
                ).total_seconds()

                stage.status = (
                    StageStatus.PASSED if passed else StageStatus.FAILED
                )

                result = CheckResult(
                    stage.name,
                    stage.status,
                    duration,
                    message,
                )
                stage.result = result
                self.results.append(result)

                logger.info(
                    "Pipeline %s: %s -> %s",
                    self.run_id,
                    stage.name,
                    stage.status.value,
                )

                if not passed and stage.required:
                    self.status = PipelineStatus.FAILED
                    for remaining in self.stages:
                        if remaining.status == StageStatus.PENDING:
                            remaining.status = StageStatus.SKIPPED
                    return self.finish()

            self.status = PipelineStatus.SUCCEEDED

        finally:
            if self.finished_at is None:
                self.finish()

        return self.status

    def finish(self):
        self.finished_at = datetime.now(timezone.utc)
        return self.status

    def report(self):
        return {
            "run_id": self.run_id,
            "commit_id": self.commit_id,
            "status": self.status.value,
            "stages": [
                {
                    "name": s.name,
                    "status": s.status.value,
                    "message": s.result.message if s.result else None,
                }
                for s in self.stages
            ],
        }


@dataclass
class BranchProtection:
    required_reviews: int = 2
    required_checks: set[str] = field(
        default_factory=lambda: {
            "unit_tests",
            "integration_tests",
            "security_scan",
        }
    )
    require_conversations_resolved: bool = True
    require_linear_history: bool = True
    prohibit_direct_push: bool = True
    prohibit_force_push: bool = True
    prohibit_deletion: bool = True
    allow_admin_bypass: bool = False


@dataclass
class PullRequest:
    number: int
    author: str
    source: Branch
    target: Branch
    base_head_at_creation: Optional[str]
    status: PullRequestStatus = PullRequestStatus.OPEN
    reviews: list[Review] = field(default_factory=list)
    checks: dict[str, CheckResult] = field(default_factory=dict)
    unresolved_conversations: int = 0
    pipeline_runs: list[PipelineRun] = field(default_factory=list)
    merge_commit: Optional[str] = None

    def request_review(self, reviewer: str):
        if self.status not in (PullRequestStatus.OPEN, PullRequestStatus.DRAFT):
            raise PipelineError("Pull Request is not reviewable.")
        if reviewer == self.author:
            raise PolicyError("Authors cannot approve their own changes.")

    def submit_review(self, review: Review):
        self.request_review(review.reviewer)
        self.reviews.append(review)

    def resolve_conversation(self):
        if self.unresolved_conversations <= 0:
            raise PipelineError("No unresolved conversations.")
        self.unresolved_conversations -= 1

    def current_approvals(self, eligible_reviewers: set[str]):
        latest = {}

        for review in self.reviews:
            if review.reviewer in eligible_reviewers:
                if review.commit_id == self.source.head and not review.dismissed:
                    latest[review.reviewer] = review.state

        return {
            reviewer
            for reviewer, state in latest.items()
            if state == ReviewState.APPROVED
        }

    def has_requested_changes(self):
        latest = {}
        for review in self.reviews:
            if not review.dismissed:
                latest[review.reviewer] = review.state
        return ReviewState.CHANGES_REQUESTED in latest.values()

    def synchronize_base(self):
        if self.status != PullRequestStatus.OPEN:
            raise PipelineError("Only open Pull Requests can synchronize.")
        self.base_head_at_creation = self.target.head


class Repository:
    def __init__(self, name: str, protection: BranchProtection):
        if not name.strip():
            raise ValidationError("Repository name is required.")

        self.name = name
        self.protection = protection
        self.branches: dict[str, Branch] = {}
        self.pull_requests: dict[int, PullRequest] = {}
        self.next_pr_number = 1
        self.eligible_reviewers = {"reviewer1", "reviewer2", "reviewer3"}

    def create_branch(self, name: str):
        if not re.fullmatch(r"[A-Za-z0-9._/-]{1,100}", name):
            raise ValidationError("Invalid branch name.")
        if name in self.branches:
            raise ValidationError("Branch already exists.")
        self.branches[name] = Branch(name)

    def push(self, branch_name: str, commit: Commit, force=False):
        branch = self.branches.get(branch_name)
        if branch is None:
            raise ValidationError("Unknown branch.")

        if branch_name == "main" and self.protection.prohibit_direct_push:
            raise PolicyError("Direct push to protected branch denied.")

        if force and self.protection.prohibit_force_push:
            raise PolicyError("Force push is prohibited.")

        branch.add_commit(commit)

    def open_pull_request(self, author: str, source: str, target: str,
                          draft=False):
        if source == target:
            raise ValidationError("Source and target must differ.")

        source_branch = self.branches.get(source)
        target_branch = self.branches.get(target)

        if source_branch is None or target_branch is None:
            raise ValidationError("Source or target branch does not exist.")

        if not source_branch.commits:
            raise ValidationError("Source branch contains no commits.")

        pr = PullRequest(
            number=self.next_pr_number,
            author=author,
            source=source_branch,
            target=target_branch,
            base_head_at_creation=target_branch.head,
            status=PullRequestStatus.DRAFT if draft else PullRequestStatus.OPEN,
        )

        self.pull_requests[pr.number] = pr
        self.next_pr_number += 1
        return pr

    def create_pipeline(self, pr: PullRequest):
        if pr.status not in (PullRequestStatus.OPEN, PullRequestStatus.DRAFT):
            raise PipelineError("Cannot execute pipeline for closed PR.")

        commit_id = pr.source.head
        if commit_id is None:
            raise PipelineError("Source branch has no commit.")

        def unit_tests():
            return 8 + 2 == 10

        def integration_tests():
            return all(c.message.strip() for c in pr.source.commits)

        def security_scan():
            return not any(
                secret in c.message.lower()
                for c in pr.source.commits
                for secret in ("password=", "secret=")
            )

        def build():
            return len(pr.source.commits) > 0

        stages = [
            Stage("unit_tests", unit_tests),
            Stage("integration_tests", integration_tests),
            Stage("security_scan", security_scan),
            Stage("build", build),
        ]

        run = PipelineRun(
            run_id=f"RUN-{pr.number}-{len(pr.pipeline_runs) + 1}",
            commit_id=commit_id,
            stages=stages,
        )

        pr.pipeline_runs.append(run)
        run.execute()

        for result in run.results:
            pr.checks[result.name] = result

        return run

    def merge_eligibility(self, pr: PullRequest):
        reasons = []
        policy = self.protection

        if pr.status != PullRequestStatus.OPEN:
            reasons.append("Pull Request is not open.")

        if pr.source.head is None:
            reasons.append("Source branch is empty.")

        if pr.target.head != pr.base_head_at_creation:
            reasons.append("Target branch changed; synchronize base.")

        if pr.has_requested_changes():
            reasons.append("An active review requests changes.")

        approvals = pr.current_approvals(self.eligible_reviewers)

        if len(approvals) < policy.required_reviews:
            reasons.append(
                f"Requires {policy.required_reviews} current approvals."
            )

        for check_name in policy.required_checks:
            result = pr.checks.get(check_name)

            if result is None or result.status != StageStatus.PASSED:
                reasons.append(f"Required check missing or failed: {check_name}")

        if policy.require_conversations_resolved and pr.unresolved_conversations:
            reasons.append("Unresolved review conversations remain.")

        return {
            "eligible": not reasons,
            "reasons": reasons,
            "approval_count": len(approvals),
        }

    def merge(self, pr: PullRequest):
        decision = self.merge_eligibility(pr)

        if not decision["eligible"]:
            raise PolicyError("; ".join(decision["reasons"]))

        if policy_is_empty(pr.source.commits):
            raise PipelineError("No changes to merge.")

        payload = (
            self.name
            + pr.source.head
            + str(pr.target.head)
        )
        merge_id = hashlib.sha256(payload.encode()).hexdigest()[:40]

        commit = Commit(
            commit_id=merge_id,
            author="repository-merge-service",
            message=f"Merge pull request #{pr.number}",
        )

        pr.target.add_commit(commit)
        pr.merge_commit = merge_id
        pr.status = PullRequestStatus.MERGED

        return merge_id

    def close_pull_request(self, pr: PullRequest):
        if pr.status == PullRequestStatus.MERGED:
            raise PipelineError("Merged Pull Requests cannot be closed again.")
        pr.status = PullRequestStatus.CLOSED


def policy_is_empty(commits):
    return len(commits) == 0


def save_report(report, filename="pipeline-report.json"):
    path = Path(filename)
    path.write_text(
        json.dumps(report, indent=2),
        encoding="utf-8",
    )
    return path


class PipelineTests(unittest.TestCase):

    def setUp(self):
        self.repo = Repository(
            "enterprise-platform",
            BranchProtection(required_reviews=2),
        )
        self.repo.create_branch("main")
        self.repo.create_branch("feature/authentication")

        self.repo.push(
            "feature/authentication",
            Commit(
                "a1234567",
                "developer",
                "Implement authentication validation",
            ),
        )

        self.pr = self.repo.open_pull_request(
            "developer",
            "feature/authentication",
            "main",
        )

    def test_pipeline_success(self):
        run = self.repo.create_pipeline(self.pr)
        self.assertEqual(run.status, PipelineStatus.SUCCEEDED)

    def test_author_cannot_approve(self):
        with self.assertRaises(PolicyError):
            self.pr.submit_review(
                Review("developer", ReviewState.APPROVED, self.pr.source.head)
            )

    def test_missing_approvals_prevent_merge(self):
        self.repo.create_pipeline(self.pr)
        decision = self.repo.merge_eligibility(self.pr)
        self.assertFalse(decision["eligible"])

    def test_stale_approval(self):
        old_head = self.pr.source.head

        self.pr.submit_review(
            Review("reviewer1", ReviewState.APPROVED, old_head)
        )
        self.pr.source.add_commit(
            Commit("b1234567", "developer", "Fix authentication edge case")
        )

        self.assertEqual(
            len(self.pr.current_approvals(self.repo.eligible_reviewers)),
            0,
        )

    def test_direct_push_protection(self):
        with self.assertRaises(PolicyError):
            self.repo.push(
                "main",
                Commit("c1234567", "developer", "Unauthorized change"),
            )

    def test_unresolved_conversation(self):
        self.repo.create_pipeline(self.pr)
        self.pr.unresolved_conversations = 1
        decision = self.repo.merge_eligibility(self.pr)
        self.assertFalse(decision["eligible"])


def demonstrate():
    repo = Repository(
        "secure-payment-platform",
        BranchProtection(required_reviews=2),
    )

    repo.create_branch("main")
    repo.create_branch("feature/payment-validation")

    repo.push(
        "feature/payment-validation",
        Commit(
            "a1111111",
            "developer",
            "Add payment validation",
        ),
    )

    pr = repo.open_pull_request(
        "developer",
        "feature/payment-validation",
        "main",
    )

    pipeline = repo.create_pipeline(pr)

    for reviewer in ("reviewer1", "reviewer2"):
        pr.submit_review(
            Review(
                reviewer,
                ReviewState.APPROVED,
                pr.source.head,
            )
        )

    decision = repo.merge_eligibility(pr)

    print("\nCI/CD Pipeline Report")
    print(json.dumps(pipeline.report(), indent=2))
    print("\nMerge Eligibility")
    print(json.dumps(decision, indent=2))

    if decision["eligible"]:
        print("\nMerged commit:", repo.merge(pr))
    else:
        print("\nMerge blocked:", decision["reasons"])

    save_report(pipeline.report())


if __name__ == "__main__":
    try:
        demonstrate()
        unittest.main(argv=[sys.argv[0]], exit=False)
    except (PipelineError, OSError, ValueError) as exc:
        logger.error("Execution failed: %s", exc)
        sys.exit(1)
