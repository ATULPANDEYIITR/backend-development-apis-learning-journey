"use strict";

/*
 * Event-driven CI/CD orchestration and deployment governance.
 * Runtime: Node.js 20+
 * Dependencies: Node.js standard library only.
 */

const crypto = require("node:crypto");
const fs = require("node:fs/promises");
const { EventEmitter } = require("node:events");


class PipelineError extends Error {}
class ValidationError extends PipelineError {}
class PolicyError extends PipelineError {}


const PipelineState = Object.freeze({
    QUEUED: "QUEUED",
    RUNNING: "RUNNING",
    PASSED: "PASSED",
    FAILED: "FAILED",
    CANCELLED: "CANCELLED"
});

const DeploymentState = Object.freeze({
    PENDING: "PENDING",
    DEPLOYING: "DEPLOYING",
    DEPLOYED: "DEPLOYED",
    ROLLED_BACK: "ROLLED_BACK",
    FAILED: "FAILED"
});

const ReviewState = Object.freeze({
    APPROVED: "APPROVED",
    CHANGES_REQUESTED: "CHANGES_REQUESTED",
    COMMENTED: "COMMENTED"
});


function assert(condition, message) {
    if (!condition) throw new ValidationError(message);
}

function safeIdentifier(value, label) {
    assert(
        typeof value === "string" &&
        /^[A-Za-z0-9._/-]{1,100}$/.test(value),
        `Invalid ${label}`
    );
    return value;
}


class Commit {
    constructor({ id, author, message, files = [] }) {
        assert(/^[a-f0-9]{7,40}$/.test(id), "Invalid commit hash");
        assert(author.trim().length > 0, "Commit author required");
        assert(message.trim().length > 0, "Commit message required");

        this.id = id;
        this.author = author;
        this.message = message;
        this.files = Object.freeze([...new Set(files)]);
        Object.freeze(this);
    }
}


class Branch {
    constructor(name, protectedBranch = false) {
        this.name = safeIdentifier(name, "branch name");
        this.protected = protectedBranch;
        this.commits = [];
    }

    get head() {
        return this.commits.at(-1)?.id ?? null;
    }

    addCommit(commit) {
        if (this.commits.some(c => c.id === commit.id)) {
            throw new ValidationError("Duplicate commit");
        }
        this.commits.push(commit);
    }
}


class PullRequest extends EventEmitter {
    constructor(number, author, source, target, draft = false) {
        super();

        this.number = number;
        this.author = author;
        this.source = source;
        this.target = target;
        this.baseSnapshot = target.head;
        this.state = draft ? "DRAFT" : "OPEN";

        this.reviews = new Map();
        this.comments = [];
        this.checks = new Map();
        this.pipelineRuns = [];
        this.unresolvedConversations = new Set();
        this.mergeCommit = null;
    }

    activate() {
        if (this.state !== "DRAFT") {
            throw new PipelineError("Only draft PRs can be activated");
        }

        this.state = "OPEN";
        this.emit("opened", this.number);
    }

    addReview(reviewer, state, commitId) {
        if (this.state !== "OPEN") {
            throw new PipelineError("PR is not open");
        }

        if (reviewer === this.author) {
            throw new PolicyError("Self-approval is prohibited");
        }

        if (!Object.values(ReviewState).includes(state)) {
            throw new ValidationError("Invalid review state");
        }

        this.reviews.set(reviewer, {
            reviewer,
            state,
            commitId,
            dismissed: false,
            timestamp: Date.now()
        });

        this.emit("reviewSubmitted", {
            reviewer,
            state,
            pullRequest: this.number
        });
    }

    addInlineComment(reviewer, file, line, message) {
        assert(Number.isInteger(line) && line > 0, "Invalid line number");
        assert(message.trim().length > 0, "Comment cannot be empty");

        this.comments.push({
            reviewer,
            file,
            line,
            message,
            resolved: false
        });
    }

    resolveComment(index) {
        const comment = this.comments[index];

        if (!comment || comment.resolved) {
            throw new PipelineError("Comment unavailable");
        }

        comment.resolved = true;
    }

    approvals(eligibleReviewers) {
        const current = [];

        for (const [reviewer, review] of this.reviews) {
            if (
                eligibleReviewers.has(reviewer) &&
                !review.dismissed &&
                review.commitId === this.source.head &&
                review.state === ReviewState.APPROVED
            ) {
                current.push(reviewer);
            }
        }

        return current;
    }

    hasActiveChangeRequest() {
        return [...this.reviews.values()].some(
            review =>
                !review.dismissed &&
                review.state === ReviewState.CHANGES_REQUESTED
        );
    }

    synchronizeBase() {
        if (this.state !== "OPEN") {
            throw new PipelineError("PR is not open");
        }

        this.baseSnapshot = this.target.head;
        this.emit("baseSynchronized", this.number);
    }
}


class BranchPolicy {
    constructor({
        requiredReviews = 2,
        requiredChecks = ["unit", "integration", "security", "build"],
        requireConversations = true,
        prohibitDirectPush = true,
        prohibitForcePush = true,
        prohibitDeletion = true,
        requireLinearHistory = true,
        allowAdminBypass = false
    } = {}) {
        assert(
            Number.isInteger(requiredReviews) && requiredReviews >= 0,
            "Invalid review count"
        );

        this.requiredReviews = requiredReviews;
        this.requiredChecks = new Set(requiredChecks);
        this.requireConversations = requireConversations;
        this.prohibitDirectPush = prohibitDirectPush;
        this.prohibitForcePush = prohibitForcePush;
        this.prohibitDeletion = prohibitDeletion;
        this.requireLinearHistory = requireLinearHistory;
        this.allowAdminBypass = allowAdminBypass;
    }
}


class Pipeline {
    constructor(id, commitId, stages) {
        this.id = id;
        this.commitId = commitId;
        this.stages = stages;
        this.state = PipelineState.QUEUED;
        this.results = [];
        this.startedAt = null;
        this.finishedAt = null;
        this.cancelRequested = false;
    }

    cancel() {
        if (this.state !== PipelineState.RUNNING) {
            throw new PipelineError("Pipeline is not running");
        }
        this.cancelRequested = true;
    }

    async execute(emitter) {
        if (this.state !== PipelineState.QUEUED) {
            throw new PipelineError("Pipeline already executed");
        }

        this.state = PipelineState.RUNNING;
        this.startedAt = new Date();

        try {
            for (const stage of this.stages) {
                if (this.cancelRequested) {
                    this.state = PipelineState.CANCELLED;
                    break;
                }

                const started = performance.now();

                try {
                    const output = await stage.run();

                    const result = {
                        name: stage.name,
                        passed: output === true,
                        durationMs: performance.now() - started
                    };

                    this.results.push(result);
                    emitter.emit("stageCompleted", {
                        pipelineId: this.id,
                        ...result
                    });

                    if (!result.passed && stage.required) {
                        this.state = PipelineState.FAILED;
                        break;
                    }
                } catch (error) {
                    this.results.push({
                        name: stage.name,
                        passed: false,
                        error: error.message,
                        durationMs: performance.now() - started
                    });

                    if (stage.required) {
                        this.state = PipelineState.FAILED;
                        break;
                    }
                }
            }

            if (this.state === PipelineState.RUNNING) {
                this.state = PipelineState.PASSED;
            }

            return this.state;
        } finally {
            this.finishedAt = new Date();
        }
    }
}


class DeploymentManager extends EventEmitter {
    constructor() {
        super();
        this.deployments = new Map();
        this.environments = new Map();
    }

    async deploy({
        pipeline,
        environment,
        artifact,
        healthCheck,
        rollback
    }) {
        if (pipeline.state !== PipelineState.PASSED) {
            throw new PolicyError("Failed pipeline cannot deploy");
        }

        safeIdentifier(environment, "environment");
        assert(artifact.length > 0, "Artifact cannot be empty");

        const deploymentId = crypto.randomUUID();

        const deployment = {
            id: deploymentId,
            environment,
            artifact,
            state: DeploymentState.DEPLOYING,
            startedAt: new Date()
        };

        this.deployments.set(deploymentId, deployment);
        this.emit("deploymentStarted", deployment);

        try {
            await this.environments.set(environment, artifact);

            if (!(await healthCheck())) {
                throw new PipelineError("Post-deployment health check failed");
            }

            deployment.state = DeploymentState.DEPLOYED;
            deployment.finishedAt = new Date();
            this.emit("deploymentSucceeded", deployment);

        } catch (error) {
            deployment.state = DeploymentState.FAILED;

            try {
                await rollback();
                deployment.state = DeploymentState.ROLLED_BACK;
            } catch (rollbackError) {
                deployment.rollbackError = rollbackError.message;
            }

            deployment.error = error.message;
            deployment.finishedAt = new Date();
            this.emit("deploymentFailed", deployment);
        }

        return deployment;
    }
}


class Repository extends EventEmitter {
    constructor(name, policy) {
        super();

        this.name = safeIdentifier(name, "repository");
        this.policy = policy;
        this.branches = new Map();
        this.pullRequests = new Map();
        this.reviewers = new Set(["alice", "bob", "carol"]);
        this.nextNumber = 1;
        this.pipelineCounter = 0;
    }

    addBranch(name, protectedBranch = false) {
        if (this.branches.has(name)) {
            throw new ValidationError("Branch already exists");
        }

        const branch = new Branch(name, protectedBranch);
        this.branches.set(name, branch);
        return branch;
    }

    push(branchName, commit, { force = false } = {}) {
        const branch = this.branches.get(branchName);

        if (!branch) throw new ValidationError("Branch not found");

        if (branch.protected && this.policy.prohibitDirectPush) {
            throw new PolicyError("Direct push blocked");
        }

        if (force && this.policy.prohibitForcePush) {
            throw new PolicyError("Force push blocked");
        }

        branch.addCommit(commit);
    }

    openPullRequest(author, sourceName, targetName, draft = false) {
        const source = this.branches.get(sourceName);
        const target = this.branches.get(targetName);

        if (!source || !target) {
            throw new ValidationError("Unknown branch");
        }

        if (source === target || source.commits.length === 0) {
            throw new ValidationError("Invalid PR branches");
        }

        const pr = new PullRequest(
            this.nextNumber++,
            author,
            source,
            target,
            draft
        );

        this.pullRequests.set(pr.number, pr);
        this.emit("pullRequestOpened", pr);
        return pr;
    }

    async runCI(pr) {
        if (pr.state !== "OPEN") {
            throw new PipelineError("PR must be open");
        }

        const commitId = pr.source.head;
        const pipeline = new Pipeline(
            `CI-${++this.pipelineCounter}`,
            commitId,
            [
                {
                    name: "unit",
                    required: true,
                    run: async () => {
                        await Promise.resolve();
                        return 2 + 2 === 4;
                    }
                },
                {
                    name: "integration",
                    required: true,
                    run: async () => pr.source.commits.length > 0
                },
                {
                    name: "security",
                    required: true,
                    run: async () => {
                        return !pr.source.commits.some(
                            commit => /password\s*=/i.test(commit.message)
                        );
                    }
                },
                {
                    name: "build",
                    required: true,
                    run: async () => {
                        return pr.source.commits.every(
                            commit => commit.files.every(
                                file => !file.startsWith("/") &&
                                        !file.includes("..")
                            )
                        );
                    }
                }
            ]
        );

        pr.pipelineRuns.push(pipeline);

        await pipeline.execute(this);

        for (const result of pipeline.results) {
            pr.checks.set(result.name, {
                passed: result.passed,
                commitId
            });
        }

        return pipeline;
    }

    evaluateMerge(pr) {
        const reasons = [];

        if (pr.state !== "OPEN") reasons.push("PR is not open");

        if (pr.baseSnapshot !== pr.target.head) {
            reasons.push("Target branch has advanced");
        }

        if (pr.hasActiveChangeRequest()) {
            reasons.push("Changes requested");
        }

        const approvals = pr.approvals(this.reviewers);

        if (approvals.length < this.policy.requiredReviews) {
            reasons.push("Insufficient current approvals");
        }

        for (const check of this.policy.requiredChecks) {
            const result = pr.checks.get(check);

            if (!result?.passed || result.commitId !== pr.source.head) {
                reasons.push(`Missing or stale check: ${check}`);
            }
        }

        if (
            this.policy.requireConversations &&
            [...pr.comments].some(comment => !comment.resolved)
        ) {
            reasons.push("Unresolved review comments");
        }

        return {
            eligible: reasons.length === 0,
            reasons,
            approvals: approvals.length
        };
    }

    merge(pr) {
        const decision = this.evaluateMerge(pr);

        if (!decision.eligible) {
            throw new PolicyError(decision.reasons.join("; "));
        }

        const digest = crypto
            .createHash("sha256")
            .update(`${this.name}:${pr.number}:${pr.source.head}:${pr.target.head}`)
            .digest("hex")
            .slice(0, 40);

        pr.target.addCommit(
            new Commit({
                id: digest,
                author: "merge-service",
                message: `Merge PR #${pr.number}`
            })
        );

        pr.mergeCommit = digest;
        pr.state = "MERGED";

        this.emit("pullRequestMerged", {
            number: pr.number,
            commit: digest
        });

        return digest;
    }
}


async function main() {
    const repository = new Repository(
        "enterprise-platform",
        new BranchPolicy({
            requiredReviews: 2,
            requiredChecks: ["unit", "integration", "security", "build"]
        })
    );

    for (const event of [
        "pullRequestOpened",
        "stageCompleted",
        "pullRequestMerged"
    ]) {
        repository.on(event, payload => {
            console.log(`[EVENT] ${event}`, payload);
        });
    }

    repository.addBranch("main", true);
    repository.addBranch("feature/payment-validation");

    repository.push(
        "feature/payment-validation",
        new Commit({
            id: "a1234567",
            author: "developer",
            message: "Validate payment transactions",
            files: ["src/payment.js", "test/payment.test.js"]
        })
    );

    const pr = repository.openPullRequest(
        "developer",
        "feature/payment-validation",
        "main"
    );

    const pipeline = await repository.runCI(pr);

    console.log("\nPipeline:", pipeline.state);

    pr.addReview("alice", ReviewState.APPROVED, pr.source.head);
    pr.addReview("bob", ReviewState.APPROVED, pr.source.head);

    const eligibility = repository.evaluateMerge(pr);

    console.log("\nMerge eligibility:", eligibility);

    if (eligibility.eligible) {
        console.log("Merged:", repository.merge(pr));
    }

    const deploymentManager = new DeploymentManager();

    deploymentManager.on("deploymentSucceeded", deployment => {
        console.log("Deployment successful:", deployment.id);
    });

    deploymentManager.on("deploymentFailed", deployment => {
        console.error("Deployment failed:", deployment.error);
    });

    if (pipeline.state === PipelineState.PASSED) {
        const deployment = await deploymentManager.deploy({
            pipeline,
            environment: "staging",
            artifact: "payment-service:v1.0.0",
            healthCheck: async () => true,
            rollback: async () => {
                deploymentManager.environments.delete("staging");
            }
        });

        console.log("\nDeployment state:", deployment.state);
    }

    const report = {
        repository: repository.name,
        pullRequest: pr.number,
        pipeline: pipeline.state,
        stages: pipeline.results,
        merge: eligibility
    };

    await fs.writeFile(
        "cicd-report.json",
        JSON.stringify(report, null, 2),
        { encoding: "utf8", mode: 0o600 }
    );
}


if (require.main === module) {
    main().catch(error => {
        console.error("CI/CD execution error:", error.message);
        process.exitCode = 1;
    });
}

module.exports = {
    Commit,
    Branch,
    PullRequest,
    BranchPolicy,
    Pipeline,
    DeploymentManager,
    Repository,
    PipelineState,
    DeploymentState,
    ReviewState
};
