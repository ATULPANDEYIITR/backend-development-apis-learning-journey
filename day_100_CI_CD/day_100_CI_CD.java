import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.regex.Pattern;
import java.security.MessageDigest;
import java.nio.charset.StandardCharsets;

public class CICDGovernance {

    enum PipelineStatus {
        QUEUED, RUNNING, SUCCEEDED, FAILED, CANCELLED
    }

    enum StageStatus {
        PENDING, RUNNING, PASSED, FAILED, SKIPPED
    }

    enum DeploymentStatus {
        PENDING, DEPLOYING, DEPLOYED, FAILED, ROLLED_BACK
    }

    enum PullRequestStatus {
        DRAFT, OPEN, MERGED, CLOSED
    }

    enum ReviewDecision {
        APPROVED, CHANGES_REQUESTED, COMMENTED
    }

    static class GovernanceException extends RuntimeException {
        GovernanceException(String message) {
            super(message);
        }
    }

    static class ValidationException extends GovernanceException {
        ValidationException(String message) {
            super(message);
        }
    }

    static class PolicyException extends GovernanceException {
        PolicyException(String message) {
            super(message);
        }
    }

    static void require(boolean condition, String message) {
        if (!condition) throw new ValidationException(message);
    }

    record Commit(
        String id,
        String author,
        String message,
        Set<String> changedFiles,
        Instant createdAt
    ) {
        private static final Pattern HASH =
            Pattern.compile("[a-f0-9]{7,40}");

        Commit {
            require(id != null && HASH.matcher(id).matches(),
                    "Invalid commit hash");
            require(author != null && !author.isBlank(),
                    "Commit author required");
            require(message != null && !message.isBlank(),
                    "Commit message required");

            changedFiles = Set.copyOf(changedFiles);
            createdAt = createdAt == null ? Instant.now() : createdAt;
        }

        static Commit create(
            String id,
            String author,
            String message,
            Set<String> files
        ) {
            return new Commit(id, author, message, files, Instant.now());
        }
    }

    static final class Branch {
        private final String name;
        private final boolean protectedBranch;
        private final List<Commit> commits = new ArrayList<>();

        Branch(String name, boolean protectedBranch) {
            require(name != null && !name.isBlank(),
                    "Branch name required");

            this.name = name;
            this.protectedBranch = protectedBranch;
        }

        String name() {
            return name;
        }

        boolean protectedBranch() {
            return protectedBranch;
        }

        String head() {
            return commits.isEmpty()
                ? null
                : commits.get(commits.size() - 1).id();
        }

        int commitCount() {
            return commits.size();
        }

        List<Commit> commits() {
            return Collections.unmodifiableList(commits);
        }

        void append(Commit commit) {
            Objects.requireNonNull(commit);

            boolean duplicate = commits.stream()
                .anyMatch(existing -> existing.id().equals(commit.id()));

            if (duplicate) {
                throw new ValidationException("Duplicate commit");
            }

            commits.add(commit);
        }
    }

    record Review(
        String reviewer,
        String commitId,
        ReviewDecision decision,
        boolean dismissed,
        Instant submittedAt
    ) {
        Review {
            require(reviewer != null && !reviewer.isBlank(),
                    "Reviewer required");
            Objects.requireNonNull(decision);
            Objects.requireNonNull(commitId);

            submittedAt = submittedAt == null
                ? Instant.now()
                : submittedAt;
        }
    }

    record StatusCheck(
        String name,
        String commitId,
        StageStatus status,
        String details,
        Instant completedAt
    ) {
        StatusCheck {
            require(name != null && !name.isBlank(),
                    "Check name required");
            Objects.requireNonNull(commitId);
            Objects.requireNonNull(status);

            completedAt = completedAt == null
                ? Instant.now()
                : completedAt;
        }
    }

    record InlineComment(
        String reviewer,
        String file,
        int line,
        String message,
        boolean resolved
    ) {
        InlineComment {
            require(line > 0, "Invalid line number");
            require(message != null && !message.isBlank(),
                    "Comment cannot be empty");
        }
    }

    static final class BranchProtectionPolicy {
        private final int requiredApprovals;
        private final Set<String> requiredChecks;
        private final boolean requireResolvedConversations;
        private final boolean prohibitDirectPush;
        private final boolean prohibitForcePush;
        private final boolean prohibitDeletion;
        private final boolean requireLinearHistory;
        private final boolean allowAdminBypass;

        BranchProtectionPolicy(
            int requiredApprovals,
            Set<String> requiredChecks,
            boolean requireResolvedConversations,
            boolean prohibitDirectPush,
            boolean prohibitForcePush,
            boolean prohibitDeletion,
            boolean requireLinearHistory,
            boolean allowAdminBypass
        ) {
            require(requiredApprovals >= 0,
                    "Approval count cannot be negative");

            this.requiredApprovals = requiredApprovals;
            this.requiredChecks = Set.copyOf(requiredChecks);
            this.requireResolvedConversations = requireResolvedConversations;
            this.prohibitDirectPush = prohibitDirectPush;
            this.prohibitForcePush = prohibitForcePush;
            this.prohibitDeletion = prohibitDeletion;
            this.requireLinearHistory = requireLinearHistory;
            this.allowAdminBypass = allowAdminBypass;
        }

        int requiredApprovals() {
            return requiredApprovals;
        }

        Set<String> requiredChecks() {
            return requiredChecks;
        }
    }

    static final class PullRequest {
        private final int number;
        private final String author;
        private final Branch source;
        private final Branch target;

        private String baseSnapshot;
        private PullRequestStatus status;

        private final Map<String, Review> latestReviews =
            new LinkedHashMap<>();

        private final Map<String, StatusCheck> checks =
            new HashMap<>();

        private final List<InlineComment> comments =
            new ArrayList<>();

        PullRequest(
            int number,
            String author,
            Branch source,
            Branch target,
            boolean draft
        ) {
            require(number > 0, "Invalid PR number");
            require(!source.name().equals(target.name()),
                    "Source and target must differ");
            require(source.commitCount() > 0,
                    "Source branch must contain commits");

            this.number = number;
            this.author = author;
            this.source = source;
            this.target = target;
            this.baseSnapshot = target.head();

            this.status = draft
                ? PullRequestStatus.DRAFT
                : PullRequestStatus.OPEN;
        }

        int number() {
            return number;
        }

        String author() {
            return author;
        }

        Branch source() {
            return source;
        }

        Branch target() {
            return target;
        }

        PullRequestStatus status() {
            return status;
        }

        void activate() {
            if (status != PullRequestStatus.DRAFT) {
                throw new GovernanceException("PR is not a draft");
            }

            status = PullRequestStatus.OPEN;
        }

        void addReview(Review review) {
            if (status != PullRequestStatus.OPEN) {
                throw new GovernanceException("PR is not open");
            }

            if (review.reviewer().equals(author)) {
                throw new PolicyException("Self-approval prohibited");
            }

            latestReviews.put(review.reviewer(), review);
        }

        void dismissReview(String reviewer) {
            Review existing = latestReviews.get(reviewer);

            if (existing == null) {
                throw new GovernanceException("Review not found");
            }

            latestReviews.put(
                reviewer,
                new Review(
                    existing.reviewer(),
                    existing.commitId(),
                    existing.decision(),
                    true,
                    existing.submittedAt()
                )
            );
        }

        void addComment(InlineComment comment) {
            comments.add(comment);
        }

        void recordCheck(StatusCheck check) {
            checks.put(check.name(), check);
        }

        void synchronizeBase() {
            if (status != PullRequestStatus.OPEN) {
                throw new GovernanceException("PR cannot synchronize");
            }

            baseSnapshot = target.head();
        }

        Set<String> approvals(Set<String> eligibleReviewers) {
            Set<String> result = new HashSet<>();

            for (Review review : latestReviews.values()) {
                if (
                    eligibleReviewers.contains(review.reviewer()) &&
                    !review.dismissed() &&
                    review.commitId().equals(source.head()) &&
                    review.decision() == ReviewDecision.APPROVED
                ) {
                    result.add(review.reviewer());
                }
            }

            return result;
        }

        boolean hasChangesRequested() {
            return latestReviews.values().stream().anyMatch(
                review ->
                    !review.dismissed() &&
                    review.decision() == ReviewDecision.CHANGES_REQUESTED
            );
        }

        boolean hasUnresolvedComments() {
            return comments.stream().anyMatch(c -> !c.resolved());
        }

        Map<String, StatusCheck> checks() {
            return Collections.unmodifiableMap(checks);
        }

        void markMerged() {
            status = PullRequestStatus.MERGED;
        }

        void close() {
            if (status == PullRequestStatus.MERGED) {
                throw new GovernanceException("PR already merged");
            }
            status = PullRequestStatus.CLOSED;
        }

        String baseSnapshot() {
            return baseSnapshot;
        }
    }

    interface PipelineTask {
        boolean execute() throws Exception;
    }

    record PipelineStage(
        String name,
        PipelineTask task,
        boolean required
    ) {}

    record StageResult(
        String name,
        StageStatus status,
        String message,
        long durationMillis
    ) {}

    static final class PipelineRun {
        private final String id;
        private final String commitId;
        private final List<PipelineStage> stages;
        private final List<StageResult> results = new ArrayList<>();

        private PipelineStatus status = PipelineStatus.QUEUED;

        PipelineRun(
            String id,
            String commitId,
            List<PipelineStage> stages
        ) {
            this.id = id;
            this.commitId = commitId;
            this.stages = List.copyOf(stages);
        }

        PipelineStatus execute() {
            if (status != PipelineStatus.QUEUED) {
                throw new GovernanceException("Pipeline already executed");
            }

            status = PipelineStatus.RUNNING;

            for (PipelineStage stage : stages) {
                long started = System.nanoTime();

                try {
                    boolean passed = stage.task().execute();

                    StageStatus stageStatus = passed
                        ? StageStatus.PASSED
                        : StageStatus.FAILED;

                    results.add(new StageResult(
                        stage.name(),
                        stageStatus,
                        passed ? "Passed" : "Failed",
                        (System.nanoTime() - started) / 1_000_000
                    ));

                    if (!passed && stage.required()) {
                        status = PipelineStatus.FAILED;
                        break;
                    }

                } catch (Exception exception) {
                    results.add(new StageResult(
                        stage.name(),
                        StageStatus.FAILED,
                        exception.getMessage(),
                        (System.nanoTime() - started) / 1_000_000
                    ));

                    if (stage.required()) {
                        status = PipelineStatus.FAILED;
                        break;
                    }
                }
            }

            if (status == PipelineStatus.RUNNING) {
                status = PipelineStatus.SUCCEEDED;
            }

            return status;
        }

        String id() {
            return id;
        }

        String commitId() {
            return commitId;
        }

        List<StageResult> results() {
            return List.copyOf(results);
        }

        PipelineStatus status() {
            return status;
        }
    }

    record MergeDecision(
        boolean eligible,
        List<String> reasons,
        int approvalCount
    ) {
        MergeDecision {
            reasons = List.copyOf(reasons);
        }
    }

    static final class GovernanceService {
        private final BranchProtectionPolicy policy;
        private final Set<String> eligibleReviewers;

        GovernanceService(
            BranchProtectionPolicy policy,
            Set<String> eligibleReviewers
        ) {
            this.policy = policy;
            this.eligibleReviewers = Set.copyOf(eligibleReviewers);
        }

        MergeDecision evaluate(PullRequest pr) {
            List<String> reasons = new ArrayList<>();

            if (pr.status() != PullRequestStatus.OPEN) {
                reasons.add("PR is not open");
            }

            if (!Objects.equals(pr.baseSnapshot(), pr.target().head())) {
                reasons.add("Target branch advanced");
            }

            if (pr.hasChangesRequested()) {
                reasons.add("Changes requested");
            }

            int approvals = pr.approvals(eligibleReviewers).size();

            if (approvals < policy.requiredApprovals()) {
                reasons.add("Insufficient approvals");
            }

            for (String required : policy.requiredChecks()) {
                StatusCheck check = pr.checks().get(required);

                if (
                    check == null ||
                    check.status() != StageStatus.PASSED ||
                    !check.commitId().equals(pr.source().head())
                ) {
                    reasons.add("Missing or stale check: " + required);
                }
            }

            if (
                policy.requireResolvedConversations &&
                pr.hasUnresolvedComments()
            ) {
                reasons.add("Unresolved review conversations");
            }

            return new MergeDecision(
                reasons.isEmpty(),
                reasons,
                approvals
            );
        }

        String merge(PullRequest pr) {
            MergeDecision decision = evaluate(pr);

            if (!decision.eligible()) {
                throw new PolicyException(
                    String.join("; ", decision.reasons())
                );
            }

            try {
                MessageDigest digest =
                    MessageDigest.getInstance("SHA-256");

                String payload =
                    pr.number() + ":" +
                    pr.source().head() + ":" +
                    pr.target().head();

                byte[] bytes = digest.digest(
                    payload.getBytes(StandardCharsets.UTF_8)
                );

                StringBuilder id = new StringBuilder();

                for (byte b : bytes) {
                    id.append(String.format("%02x", b));
                }

                String mergeId = id.substring(0, 40);

                pr.target().append(Commit.create(
                    mergeId,
                    "merge-service",
                    "Merge PR #" + pr.number(),
                    Set.of()
                ));

                pr.markMerged();
                return mergeId;

            } catch (Exception exception) {
                throw new GovernanceException(
                    "Merge creation failed: " + exception.getMessage()
                );
            }
        }
    }

    static final class DeploymentService {
        private final Map<String, String> environments =
            new HashMap<>();

        private final Map<String, DeploymentStatus> deploymentStates =
            new HashMap<>();

        DeploymentStatus deploy(
            PipelineRun pipeline,
            String environment,
            String artifact,
            PipelineTask healthCheck
        ) {
            if (pipeline.status() != PipelineStatus.SUCCEEDED) {
                throw new PolicyException(
                    "Deployment requires successful pipeline"
                );
            }

            require(environment != null && !environment.isBlank(),
                    "Environment required");
            require(artifact != null && !artifact.isBlank(),
                    "Artifact required");

            String deploymentId = UUID.randomUUID().toString();

            String previousArtifact = environments.get(environment);

            deploymentStates.put(
                deploymentId,
                DeploymentStatus.DEPLOYING
            );

            environments.put(environment, artifact);

            try {
                if (!healthCheck.execute()) {
                    throw new GovernanceException(
                        "Health check failed"
                    );
                }

                deploymentStates.put(
                    deploymentId,
                    DeploymentStatus.DEPLOYED
                );

                return DeploymentStatus.DEPLOYED;

            } catch (Exception exception) {
                if (previousArtifact == null) {
                    environments.remove(environment);
                } else {
                    environments.put(environment, previousArtifact);
                }

                deploymentStates.put(
                    deploymentId,
                    DeploymentStatus.ROLLED_BACK
                );

                return DeploymentStatus.ROLLED_BACK;
            }
        }

        Map<String, String> environments() {
            return Collections.unmodifiableMap(environments);
        }
    }

    static PipelineRun createPipeline(Branch branch) {
        String commitId = branch.head();

        List<PipelineStage> stages = List.of(
            new PipelineStage(
                "unit",
                () -> 10 + 5 == 15,
                true
            ),
            new PipelineStage(
                "integration",
                () -> branch.commitCount() > 0,
                true
            ),
            new PipelineStage(
                "security",
                () -> branch.commits().stream().noneMatch(
                    commit -> commit.message().toLowerCase()
                        .contains("password=")
                ),
                true
            ),
            new PipelineStage(
                "build",
                () -> branch.commits().stream().allMatch(
                    commit -> commit.changedFiles().stream().noneMatch(
                        file -> file.startsWith("/") ||
                                file.contains("..")
                    )
                ),
                true
            )
        );

        return new PipelineRun(
            "PIPELINE-" + UUID.randomUUID(),
            commitId,
            stages
        );
    }

    public static void main(String[] args) {
        try {
            BranchProtectionPolicy policy =
                new BranchProtectionPolicy(
                    2,
                    Set.of("unit", "integration", "security", "build"),
                    true,
                    true,
                    true,
                    true,
                    true,
                    false
                );

            Branch main = new Branch("main", true);
            Branch feature = new Branch(
                "feature/payment-validation",
                false
            );

            feature.append(Commit.create(
                "a1234567",
                "developer",
                "Implement payment validation",
                Set.of(
                    "src/PaymentService.java",
                    "test/PaymentServiceTest.java"
                )
            ));

            PullRequest pr = new PullRequest(
                101,
                "developer",
                feature,
                main,
                false
            );

            PipelineRun pipeline = createPipeline(feature);
            System.out.println("Pipeline: " + pipeline.execute());

            for (StageResult result : pipeline.results()) {
                System.out.printf(
                    "%-15s %-10s %d ms%n",
                    result.name(),
                    result.status(),
                    result.durationMillis()
                );

                pr.recordCheck(new StatusCheck(
                    result.name(),
                    pipeline.commitId(),
                    result.status(),
                    result.message(),
                    Instant.now()
                ));
            }

            pr.addReview(new Review(
                "alice",
                feature.head(),
                ReviewDecision.APPROVED,
                false,
                Instant.now()
            ));

            pr.addReview(new Review(
                "bob",
                feature.head(),
                ReviewDecision.APPROVED,
                false,
                Instant.now()
            ));

            GovernanceService governance = new GovernanceService(
                policy,
                Set.of("alice", "bob", "carol")
            );

            MergeDecision decision = governance.evaluate(pr);

            System.out.println("\nMerge eligibility: " + decision.eligible());
            System.out.println("Approvals: " + decision.approvalCount());

            decision.reasons().forEach(
                reason -> System.out.println("Blocked: " + reason)
            );

            if (decision.eligible()) {
                System.out.println(
                    "Merge commit: " + governance.merge(pr)
                );
            }

            DeploymentService deployment = new DeploymentService();

            if (pipeline.status() == PipelineStatus.SUCCEEDED) {
                System.out.println(
                    "Deployment: " + deployment.deploy(
                        pipeline,
                        "staging",
                        "payment-service:1.0.0",
                        () -> true
                    )
                );
            }

        } catch (GovernanceException exception) {
            System.err.println(
                "Governance error: " + exception.getMessage()
            );
            System.exit(1);
        }
    }
}
