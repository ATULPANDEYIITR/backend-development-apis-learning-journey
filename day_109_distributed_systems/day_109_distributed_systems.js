"use strict";

/*
 * Day 109 - Distributed Systems
 * Deterministic replication and quorum simulator.
 * Run: node day_109_distributed_systems.js
 */

class ReplicatedStore {
    constructor(names) {
        if (names.length < 3 || new Set(names).size !== names.length) {
            throw new Error("At least three unique replica names are required.");
        }
        this.replicas = names.map(name => ({
            name, available: true, value: "initial", version: 0
        }));
    }

    setAvailable(name, available) {
        const replica = this.replicas.find(item => item.name === name);
        if (!replica) throw new Error("Unknown replica: " + name);
        replica.available = available;
    }

    write(value, writeQuorum) {
        const reachable = this.replicas.filter(item => item.available);
        if (!Number.isInteger(writeQuorum) || writeQuorum < 1 ||
            writeQuorum > this.replicas.length) {
            throw new RangeError("Invalid write quorum.");
        }
        if (reachable.length < writeQuorum) {
            throw new Error("Write quorum unavailable; write rejected.");
        }
        const version = Math.max(...this.replicas.map(item => item.version)) + 1;
        reachable.forEach(item => {
            item.value = value;
            item.version = version;
        });
        return version;
    }

    read(mode, readQuorum = 1) {
        const reachable = this.replicas.filter(item => item.available);
        if (reachable.length === 0) throw new Error("No replica is reachable.");
        if (mode === "quorum") {
            if (reachable.length < readQuorum) throw new Error("Read quorum unavailable.");
            const latest = reachable.reduce((a, b) => a.version >= b.version ? a : b);
            return { value: latest.value, version: latest.version };
        }
        if (mode === "local") {
            return { value: reachable[0].value, version: reachable[0].version };
        }
        throw new Error("Read mode must be local or quorum.");
    }

    show() {
        for (const replica of this.replicas) {
            console.log(replica.name, replica.available ? "UP" : "PARTITIONED",
                "value=" + replica.value, "version=" + replica.version);
        }
    }
}

function main() {
    const store = new ReplicatedStore(["replica-a", "replica-b", "replica-c"]);
    store.write("profile-v1", 2);
    store.setAvailable("replica-c", false);
    store.write("profile-v2", 2);
    console.log("Quorum read:", store.read("quorum", 2));
    console.log("Local read:", store.read("local"));
    store.show();

    store.setAvailable("replica-a", false);
    try {
        store.write("profile-v3", 2);
    } catch (error) {
        console.log("Consistency-oriented write rejected:", error.message);
    }
    console.log("Local read remains available:", store.read("local"));
    console.log("This model illustrates a trade-off; it is not Raft, Paxos,");
    console.log("or a production quorum protocol.");
}

main();
