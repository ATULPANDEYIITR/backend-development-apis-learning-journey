"use strict";

/*
 * Day 118 - System Design
 * URL shortener, base-62 identifiers, and capacity estimates.
 * Run: node day_118_system_design.js
 */
const ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";

function encodeBase62(number) {
    if (!Number.isSafeInteger(number) || number < 0) throw new Error("Invalid identifier.");
    if (number === 0) return ALPHABET[0];
    let value = number;
    let encoded = "";
    while (value > 0) {
        encoded = ALPHABET[value % 62] + encoded;
        value = Math.floor(value / 62);
    }
    return encoded;
}

function capacityEstimate({ readsPerSecond, writesPerSecond, recordBytes, retentionDays, peakFactor = 3 }) {
    if ([readsPerSecond, writesPerSecond, recordBytes, retentionDays].some(value => value <= 0)) {
        throw new Error("Rates, record size, and retention must be positive.");
    }
    const dailyWrites = writesPerSecond * 86400;
    return {
        dailyWrites,
        peakReadRps: Math.ceil(readsPerSecond * peakFactor),
        peakWriteRps: Math.ceil(writesPerSecond * peakFactor),
        rawStorageGb: Number((dailyWrites * retentionDays * recordBytes / (1024 ** 3)).toFixed(3))
    };
}

class ShortUrlService {
    constructor(domain) {
        if (!domain.startsWith("https://")) throw new Error("Use an HTTPS public domain.");
        this.domain = domain.replace(/\/$/, "");
        this.nextId = 1000;
        this.byCode = new Map();
        this.byUrl = new Map();
    }
    create(longUrl) {
        if (!/^https?:\/\//.test(longUrl)) throw new Error("Long URL must be absolute HTTP(S).");
        if (this.byUrl.has(longUrl)) return this.domain + "/" + this.byUrl.get(longUrl);
        const code = encodeBase62(this.nextId++);
        this.byCode.set(code, longUrl);
        this.byUrl.set(longUrl, code);
        return this.domain + "/" + code;
    }
    redirectTarget(code) {
        if (!this.byCode.has(code)) throw new Error("Short code does not exist.");
        return this.byCode.get(code);
    }
}

function main() {
    const service = new ShortUrlService("https://s.example");
    const url = "https://example.com/articles/backend-design";
    const short = service.create(url);
    console.log("Created:", short);
    console.log("Idempotent repeat:", service.create(url));
    console.log("Redirect target:", service.redirectTarget(short.split("/").pop()));
    console.log("Capacity estimate:", capacityEstimate({
        readsPerSecond: 5000, writesPerSecond: 100, recordBytes: 500, retentionDays: 365
    }));
}

main();
