"use strict";

/*
 * Day 110 - Distributed Transactions
 * Saga compensation and two-phase commit coordinator simulation.
 * Run: node day_110_distributed_transactions.js
 */

class Saga {
    constructor(steps) {
        this.steps = steps;
        this.completed = [];
    }

    execute(failAt = "") {
        try {
            for (const step of this.steps) {
                console.log("EXECUTE", step.name);
                if (step.name === failAt) throw new Error("Injected failure at " + step.name);
                step.action();
                this.completed.push(step);
            }
            console.log("SAGA COMPLETED");
            return true;
        } catch (error) {
            console.log("SAGA FAILED:", error.message);
            for (const step of [...this.completed].reverse()) {
                console.log("COMPENSATE", step.name);
                step.compensate();
            }
            console.log("SAGA COMPENSATION FINISHED");
            return false;
        }
    }
}

class Participant {
    constructor(name, canPrepare = true) {
        this.name = name;
        this.canPrepare = canPrepare;
        this.state = "NEW";
    }
    prepare() {
        this.state = this.canPrepare ? "PREPARED" : "VOTE_ABORT";
        return this.canPrepare;
    }
    commit() {
        if (this.state !== "PREPARED") throw new Error(this.name + " is not prepared");
        this.state = "COMMITTED";
    }
    abort() {
        if (["PREPARED", "VOTE_ABORT"].includes(this.state)) this.state = "ABORTED";
    }
}

class TwoPhaseCommitCoordinator {
    constructor(participants) { this.participants = participants; }
    execute() {
        // Phase one: collect a prepare vote from every participant.
        const votes = this.participants.map(participant => participant.prepare());
        // Phase two: the coordinator issues one global commit or abort decision.
        const commit = votes.every(Boolean);
        this.participants.forEach(participant => commit ? participant.commit() : participant.abort());
        console.log("2PC DECISION:", commit ? "COMMIT" : "ABORT");
        this.participants.forEach(p => console.log(p.name, p.state));
        return commit;
    }
}

function main() {
    const saga = new Saga([
        { name: "reserve_inventory", action: () => {}, compensate: () => console.log("  release stock") },
        { name: "authorize_payment", action: () => {}, compensate: () => console.log("  void authorization") },
        { name: "create_shipment", action: () => {}, compensate: () => console.log("  cancel shipment") }
    ]);
    console.log("SAGA FAILURE EXAMPLE");
    saga.execute("create_shipment");

    console.log("\n2PC: all participants prepare");
    new TwoPhaseCommitCoordinator([
        new Participant("orders-db"), new Participant("inventory-db"), new Participant("ledger-db")
    ]).execute();

    console.log("\n2PC: one participant votes no");
    new TwoPhaseCommitCoordinator([
        new Participant("orders-db"), new Participant("inventory-db", false),
        new Participant("ledger-db")
    ]).execute();
}

main();
