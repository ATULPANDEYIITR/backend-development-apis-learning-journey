"use strict";

/*
 * Day 115 - Performance Engineering
 * Measures linear and indexed lookup time and process memory.
 * Run: node day_115_performance_engineering.js
 */
const { performance } = require("node:perf_hooks");

function linearLookup(records, target) {
    for (const [key, value] of records) if (key === target) return value;
    return null;
}

function benchmark(label, operation, iterations = 5000) {
    const start = performance.now();
    for (let i = 0; i < iterations; i++) operation();
    const elapsed = performance.now() - start;
    console.log(label + ": " + elapsed.toFixed(3) + " ms for " + iterations + " iterations");
    return elapsed;
}

function main() {
    const records = Array.from({ length: 20000 }, (_, number) => [number, "customer-" + number]);
    const index = new Map(records);
    const target = 19999;
    if (linearLookup(records, target) !== index.get(target)) throw new Error("Results differ.");

    benchmark("Linear scan", () => linearLookup(records, target));
    benchmark("Map lookup", () => index.get(target));
    const memory = process.memoryUsage();
    console.log("Heap used:", memory.heapUsed, "bytes");
    console.log("Complexity: linear scan O(n); average Map lookup O(1).");
    console.log("The index consumes additional memory; benchmark realistic access patterns.");
}

main();
