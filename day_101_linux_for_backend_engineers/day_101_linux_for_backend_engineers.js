#!/usr/bin/env node
'use strict';

/**
 * Linux for Backend Engineers
 *
 * Event-driven Linux operations and diagnostics.
 * Runtime: Node.js 20+
 * Dependencies: Node.js standard library only.
 */

const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const net = require('node:net');
const dns = require('node:dns').promises;
const { spawn } = require('node:child_process');
const readline = require('node:readline');
const { EventEmitter } = require('node:events');

if (process.platform !== 'linux') {
    console.error('This application requires Linux.');
    process.exit(2);
}

// ------------------------------------------------------------------
// Configuration
// ------------------------------------------------------------------

const CONFIG = Object.freeze({
    logDirectory: path.join(os.homedir(), '.linux-backend-js'),
    timeoutMs: 10000,
    maximumLogBytes: 5_000_000,
    maximumProcesses: 1000
});

fs.mkdirSync(CONFIG.logDirectory, { recursive: true, mode: 0o700 });

const LOG_FILE = path.join(CONFIG.logDirectory, 'operations.log');

// ------------------------------------------------------------------
// Logging
// ------------------------------------------------------------------

class Logger {
    static write(level, message, metadata = {}) {
        const record = {
            timestamp: new Date().toISOString(),
            level,
            message,
            metadata
        };

        const line = JSON.stringify(record);

        process.stdout.write(line + '\n');

        try {
            fs.appendFileSync(LOG_FILE, line + '\n', {
                encoding: 'utf8',
                mode: 0o600
            });
        } catch (error) {
            process.stderr.write(`Logging failure: ${error.message}\n`);
        }
    }

    static info(message, metadata) {
        this.write('INFO', message, metadata);
    }

    static error(message, metadata) {
        this.write('ERROR', message, metadata);
    }

    static warn(message, metadata) {
        this.write('WARN', message, metadata);
    }
}

// ------------------------------------------------------------------
// Errors and validation
// ------------------------------------------------------------------

class LinuxOperationError extends Error {
    constructor(message, code = 'OPERATION_FAILED') {
        super(message);
        this.name = 'LinuxOperationError';
        this.code = code;
    }
}

function requireLinux() {
    if (process.platform !== 'linux') {
        throw new LinuxOperationError('Linux is required.');
    }
}

function validateInteger(value, minimum, maximum, field) {
    if (!Number.isSafeInteger(value) ||
        value < minimum ||
        value > maximum) {
        throw new TypeError(`${field} must be between ${minimum} and ${maximum}.`);
    }
}

function validateServiceName(name) {
    if (typeof name !== 'string' ||
        !/^[A-Za-z0-9_.@:-]{1,128}$/.test(name)) {
        throw new TypeError('Invalid service name.');
    }
}

function validateHost(host) {
    if (typeof host !== 'string' ||
        host.length === 0 ||
        host.length > 253 ||
        /[\s/\\]/.test(host)) {
        throw new TypeError('Invalid hostname.');
    }
}

// ------------------------------------------------------------------
// Safe process execution
// ------------------------------------------------------------------

class CommandExecutor {
    static allowed = new Set([
        'ps', 'uname', 'uptime', 'df', 'free',
        'ss', 'systemctl', 'journalctl', 'id',
        'ip', 'getent'
    ]);

    static run(command, args = [], timeoutMs = CONFIG.timeoutMs) {
        return new Promise((resolve, reject) => {
            const executable = path.basename(command);

            if (!this.allowed.has(executable)) {
                return reject(new LinuxOperationError(
                    `Command not permitted: ${executable}`,
                    'COMMAND_DENIED'
                ));
            }

            if (!Number.isInteger(timeoutMs) ||
                timeoutMs < 100 ||
                timeoutMs > 120000) {
                return reject(new TypeError('Invalid timeout.'));
            }

            if (!Array.isArray(args) ||
                args.some(argument => typeof argument !== 'string')) {
                return reject(new TypeError('Arguments must be strings.'));
            }

            const child = spawn(command, args, {
                shell: false,
                stdio: ['ignore', 'pipe', 'pipe'],
                env: {
                    PATH: process.env.PATH || '/usr/bin:/bin',
                    LANG: 'C'
                }
            });

            let stdout = '';
            let stderr = '';
            let completed = false;

            const timer = setTimeout(() => {
                if (!completed) {
                    child.kill('SIGTERM');
                    reject(new LinuxOperationError(
                        'Command timed out.',
                        'TIMEOUT'
                    ));
                }
            }, timeoutMs);

            child.stdout.setEncoding('utf8');
            child.stderr.setEncoding('utf8');

            child.stdout.on('data', chunk => {
                stdout += chunk;
                if (stdout.length > 5_000_000) {
                    child.kill('SIGTERM');
                    reject(new LinuxOperationError('Output limit exceeded.'));
                }
            });

            child.stderr.on('data', chunk => {
                stderr += chunk;
                if (stderr.length > 1_000_000) {
                    child.kill('SIGTERM');
                    reject(new LinuxOperationError('Error output limit exceeded.'));
                }
            });

            child.on('error', error => {
                if (!completed) {
                    completed = true;
                    clearTimeout(timer);
                    reject(error);
                }
            });

            child.on('close', (code, signal) => {
                if (completed) return;

                completed = true;
                clearTimeout(timer);

                resolve({
                    code,
                    signal,
                    stdout,
                    stderr
                });
            });
        });
    }
}

// ------------------------------------------------------------------
// Event-driven operations
// ------------------------------------------------------------------

class OperationsBus extends EventEmitter {
    publish(type, data) {
        this.emit(type, Object.freeze({
            timestamp: new Date().toISOString(),
            data
        }));
    }
}

const bus = new OperationsBus();

bus.on('service:changed', event => {
    Logger.info('Service state changed', event.data);
});

bus.on('process:inspected', event => {
    Logger.info('Process inspected', event.data);
});

bus.on('network:checked', event => {
    Logger.info('Network check completed', event.data);
});

bus.on('operation:failed', event => {
    Logger.error('Operation failed', event.data);
});

// ------------------------------------------------------------------
// Process inspection
// ------------------------------------------------------------------

class ProcessMonitor {
    static async inspect(pid) {
        validateInteger(pid, 2, 2_147_483_647, 'PID');

        const directory = `/proc/${pid}`;

        try {
            const content = await fs.promises.readFile(
                path.join(directory, 'status'),
                'utf8'
            );

            const fields = new Map();

            for (const line of content.split('\n')) {
                const separator = line.indexOf(':');

                if (separator > 0) {
                    fields.set(
                        line.slice(0, separator),
                        line.slice(separator + 1).trim()
                    );
                }
            }

            const result = {
                pid,
                name: fields.get('Name') || 'unknown',
                state: fields.get('State') || 'unknown',
                parentPid: Number(fields.get('PPid') || 0),
                memory: fields.get('VmRSS') || '0 kB',
                threads: Number(fields.get('Threads') || 0)
            };

            bus.publish('process:inspected', result);

            return result;
        } catch (error) {
            throw new LinuxOperationError(
                `Unable to inspect PID ${pid}: ${error.message}`,
                'PROCESS_UNAVAILABLE'
            );
        }
    }

    static async top(limit = 20) {
        validateInteger(limit, 1, CONFIG.maximumProcesses, 'Limit');

        const entries = await fs.promises.readdir('/proc', {
            withFileTypes: true
        });

        const pids = entries
            .filter(entry => entry.isDirectory() && /^\d+$/.test(entry.name))
            .map(entry => Number(entry.name))
            .slice(0, CONFIG.maximumProcesses);

        const results = await Promise.allSettled(
            pids.map(pid => this.inspectWithoutEvents(pid))
        );

        return results
            .filter(result => result.status === 'fulfilled')
            .map(result => result.value)
            .sort((a, b) => b.memoryKb - a.memoryKb)
            .slice(0, limit);
    }

    static async inspectWithoutEvents(pid) {
        const content = await fs.promises.readFile(
            `/proc/${pid}/status`,
            'utf8'
        );

        const fields = Object.fromEntries(
            content.split('\n')
                .filter(line => line.includes(':'))
                .map(line => {
                    const index = line.indexOf(':');
                    return [
                        line.slice(0, index),
                        line.slice(index + 1).trim()
                    ];
                })
        );

        return {
            pid,
            name: fields.Name || 'unknown',
            state: fields.State || 'unknown',
            parentPid: Number(fields.PPid || 0),
            memoryKb: Number.parseInt(fields.VmRSS || '0', 10),
            threads: Number(fields.Threads || 0)
        };
    }
}

// ------------------------------------------------------------------
// Permission inspection
// ------------------------------------------------------------------

class PermissionInspector {
    static async inspect(filePath) {
        if (typeof filePath !== 'string' || !filePath.trim()) {
            throw new TypeError('A file path is required.');
        }

        const target = path.resolve(filePath);
        const metadata = await fs.promises.lstat(target);

        if (metadata.isSymbolicLink()) {
            throw new LinuxOperationError(
                'Symbolic links are not accepted.'
            );
        }

        const mode = metadata.mode & 0o7777;

        const permissions = {
            path: target,
            octal: mode.toString(8).padStart(4, '0'),
            ownerUid: metadata.uid,
            groupGid: metadata.gid,
            owner: {
                read: Boolean(mode & 0o400),
                write: Boolean(mode & 0o200),
                execute: Boolean(mode & 0o100)
            },
            group: {
                read: Boolean(mode & 0o040),
                write: Boolean(mode & 0o020),
                execute: Boolean(mode & 0o010)
            },
            others: {
                read: Boolean(mode & 0o004),
                write: Boolean(mode & 0o002),
                execute: Boolean(mode & 0o001)
            },
            isDirectory: metadata.isDirectory()
        };

        return permissions;
    }

    static async change(filePath, mode) {
        if (typeof mode !== 'string' || !/^0?[0-7]{3,4}$/.test(mode)) {
            throw new TypeError('Permission mode must be octal.');
        }

        const target = path.resolve(filePath);
        const metadata = await fs.promises.lstat(target);

        if (metadata.isSymbolicLink()) {
            throw new LinuxOperationError('Symlinks are prohibited.');
        }

        await fs.promises.chmod(target, Number.parseInt(mode, 8));

        return this.inspect(target);
    }
}

// ------------------------------------------------------------------
// Service inspection
// ------------------------------------------------------------------

class ServiceManager {
    static async inspect(name) {
        validateServiceName(name);

        const result = await CommandExecutor.run(
            'systemctl',
            ['show', name, '--property=ActiveState,SubState,Description']
        );

        if (result.code !== 0) {
            return {
                name,
                state: 'unknown',
                error: result.stderr.trim()
            };
        }

        const properties = Object.fromEntries(
            result.stdout.trim().split('\n')
                .filter(Boolean)
                .map(line => {
                    const index = line.indexOf('=');
                    return [line.slice(0, index), line.slice(index + 1)];
                })
        );

        return {
            name,
            state: properties.ActiveState || 'unknown',
            subState: properties.SubState || 'unknown',
            description: properties.Description || ''
        };
    }

    static async execute(name, action) {
        validateServiceName(name);

        const allowedActions = new Set([
            'start', 'stop', 'restart', 'reload'
        ]);

        if (!allowedActions.has(action)) {
            throw new TypeError('Unsupported service action.');
        }

        const result = await CommandExecutor.run(
            'systemctl',
            [action, name],
            30000
        );

        if (result.code !== 0) {
            throw new LinuxOperationError(
                result.stderr.trim() || 'Service operation failed.'
            );
        }

        const state = await this.inspect(name);

        bus.publish('service:changed', {
            name,
            action,
            state: state.state
        });

        return state;
    }
}

// ------------------------------------------------------------------
// Log processing
// ------------------------------------------------------------------

class LogProcessor {
    static patterns = [
        /\bERROR\b/i,
        /\bCRITICAL\b/i,
        /\bFAILED\b/i,
        /\bFATAL\b/i,
        /permission denied/i,
        /connection refused/i,
        /out of memory/i
    ];

    static async analyze(filePath) {
        const metadata = await fs.promises.stat(filePath);

        if (!metadata.isFile()) {
            throw new LinuxOperationError('Log path must be a file.');
        }

        const size = metadata.size;
        const start = Math.max(0, size - CONFIG.maximumLogBytes);

        const handle = await fs.promises.open(filePath, 'r');

        try {
            const buffer = Buffer.alloc(Math.min(
                CONFIG.maximumLogBytes,
                size
            ));

            const { bytesRead } = await handle.read(
                buffer,
                0,
                buffer.length,
                start
            );

            const content = buffer.subarray(0, bytesRead).toString('utf8');
            const lines = content.split(/\r?\n/).filter(Boolean);

            const failures = lines.filter(line =>
                this.patterns.some(pattern => pattern.test(line))
            );

            return {
                filePath: path.resolve(filePath),
                bytesRead,
                totalLines: lines.length,
                failureCount: failures.length,
                samples: failures.slice(0, 20),
                truncated: start > 0
            };
        } finally {
            await handle.close();
        }
    }

    static async journal(service, lines = 50) {
        validateServiceName(service);
        validateInteger(lines, 1, 1000, 'Line count');

        const result = await CommandExecutor.run(
            'journalctl',
            ['-u', service, '-n', String(lines), '--no-pager']
        );

        if (result.code !== 0) {
            throw new LinuxOperationError(result.stderr);
        }

        return result.stdout;
    }
}

// ------------------------------------------------------------------
// Networking
// ------------------------------------------------------------------

class NetworkInspector {
    static async inspect(host, port, timeoutMs = 3000) {
        validateHost(host);
        validateInteger(port, 1, 65535, 'Port');
        validateInteger(timeoutMs, 100, 30000, 'Timeout');

        let addresses;

        try {
            addresses = await dns.lookup(host, {
                all: true,
                verbatim: true
            });
        } catch (error) {
            throw new LinuxOperationError(
                `DNS failure: ${error.message}`,
                'DNS_FAILURE'
            );
        }

        const start = performance.now();

        const reachable = await new Promise(resolve => {
            const socket = net.createConnection({
                host,
                port,
                timeout: timeoutMs
            });

            let settled = false;

            function finish(value) {
                if (settled) return;
                settled = true;
                socket.destroy();
                resolve(value);
            }

            socket.once('connect', () => finish(true));
            socket.once('timeout', () => finish(false));
            socket.once('error', () => finish(false));
        });

        const result = {
            host,
            port,
            addresses: addresses.map(item => ({
                address: item.address,
                family: item.family
            })),
            reachable,
            latencyMs: reachable
                ? Number((performance.now() - start).toFixed(2))
                : null
        };

        bus.publish('network:checked', result);

        return result;
    }

    static async listeningSockets() {
        const result = await CommandExecutor.run(
            'ss',
            ['-lntup']
        );

        if (result.code !== 0) {
            throw new LinuxOperationError(result.stderr);
        }

        return result.stdout;
    }
}

// ------------------------------------------------------------------
// System information
// ------------------------------------------------------------------

class SystemInformation {
    static collect() {
        const memory = process.memoryUsage();

        return {
            timestamp: new Date().toISOString(),
            hostname: os.hostname(),
            kernel: os.release(),
            architecture: os.arch(),
            platform: os.platform(),
            cpuCount: os.availableParallelism(),
            uptimeSeconds: os.uptime(),
            totalMemoryBytes: os.totalmem(),
            freeMemoryBytes: os.freemem(),
            applicationMemory: memory,
            loadAverage: os.loadavg()
        };
    }
}

// ------------------------------------------------------------------
// Shell script generation
// ------------------------------------------------------------------

class ShellScriptBuilder {
    static async create(destination) {
        if (!destination.endsWith('.sh')) {
            throw new TypeError('Destination must end in .sh.');
        }

        const target = path.resolve(destination);

        const script = [
            '#!/usr/bin/env bash',
            'set -Eeuo pipefail',
            '',
            'SERVICE="${1:-nginx}"',
            '',
            'log() {',
            '  printf "[%s] %s\\n" "$(date -Is)" "$*";',
            '}',
            '',
            'if ! command -v systemctl >/dev/null 2>&1; then',
            '  log "ERROR: systemctl unavailable"',
            '  exit 2',
            'fi',
            '',
            'if systemctl is-active --quiet "$SERVICE"; then',
            '  log "Service $SERVICE is active"',
            'else',
            '  log "ERROR: Service $SERVICE is inactive"',
            '  exit 1',
            'fi',
            '',
            'df -h /',
            'log "Health check completed"',
            ''
        ].join('\n');

        const handle = await fs.promises.open(target, 'wx', 0o700);

        try {
            await handle.writeFile(script, 'utf8');
            await handle.sync();
        } catch (error) {
            await handle.close();
            await fs.promises.unlink(target).catch(() => {});
            throw error;
        }

        await handle.close();

        Logger.info('Shell script created', { path: target });

        return target;
    }
}

// ------------------------------------------------------------------
// Interactive operational menu
// ------------------------------------------------------------------

class InteractiveConsole {
    constructor() {
        this.interface = readline.createInterface({
            input: process.stdin,
            output: process.stdout
        });
    }

    question(prompt) {
        return new Promise(resolve => {
            this.interface.question(prompt, resolve);
        });
    }

    async start() {
        try {
            console.log('\nLinux Backend Operations Console');
            console.log('1. System information');
            console.log('2. Process inspection');
            console.log('3. Permission inspection');
            console.log('4. Service inspection');
            console.log('5. Log analysis');
            console.log('6. Network connectivity');
            console.log('7. Listening sockets');
            console.log('8. Exit');

            const choice = await this.question('\nSelect operation: ');

            switch (choice.trim()) {
                case '1':
                    console.log(SystemInformation.collect());
                    break;

                case '2': {
                    const pid = Number(await this.question('PID: '));
                    console.log(await ProcessMonitor.inspect(pid));
                    break;
                }

                case '3': {
                    const file = await this.question('File path: ');
                    console.log(await PermissionInspector.inspect(file));
                    break;
                }

                case '4': {
                    const name = await this.question('Service name: ');
                    console.log(await ServiceManager.inspect(name));
                    break;
                }

                case '5': {
                    const file = await this.question('Log file: ');
                    console.log(await LogProcessor.analyze(file));
                    break;
                }

                case '6': {
                    const host = await this.question('Hostname: ');
                    const port = Number(await this.question('Port: '));
                    console.log(await NetworkInspector.inspect(host, port));
                    break;
                }

                case '7':
                    console.log(await NetworkInspector.listeningSockets());
                    break;

                case '8':
                    return;

                default:
                    throw new TypeError('Invalid menu selection.');
            }
        } finally {
            this.interface.close();
        }
    }
}

// ------------------------------------------------------------------
// Automated checks
// ------------------------------------------------------------------

async function selfTest() {
    validateInteger(8080, 1, 65535, 'Port');
    validateServiceName('nginx');
    validateHost('localhost');

    const info = SystemInformation.collect();

    if (!info.hostname || info.cpuCount < 1) {
        throw new Error('System diagnostic assertion failed.');
    }

    try {
        validateInteger(70000, 1, 65535, 'Port');
        throw new Error('Invalid port was accepted.');
    } catch (error) {
        if (!(error instanceof TypeError)) throw error;
    }

    console.log('All self-tests passed.');
}

// ------------------------------------------------------------------
// CLI
// ------------------------------------------------------------------

async function main() {
    requireLinux();

    const [operation, ...args] = process.argv.slice(2);

    try {
        switch (operation) {
            case 'system':
                console.log(JSON.stringify(SystemInformation.collect(), null, 2));
                break;

            case 'processes':
                console.log(JSON.stringify(
                    await ProcessMonitor.top(Number(args[0] || 20)),
                    null,
                    2
                ));
                break;

            case 'process':
                console.log(await ProcessMonitor.inspect(Number(args[0])));
                break;

            case 'permissions':
                console.log(await PermissionInspector.inspect(args[0]));
                break;

            case 'chmod':
                console.log(await PermissionInspector.change(args[0], args[1]));
                break;

            case 'service':
                console.log(await ServiceManager.inspect(args[0]));
                break;

            case 'service-action':
                console.log(await ServiceManager.execute(args[0], args[1]));
                break;

            case 'logs':
                console.log(await LogProcessor.analyze(args[0]));
                break;

            case 'journal':
                console.log(await LogProcessor.journal(
                    args[0],
                    Number(args[1] || 50)
                ));
                break;

            case 'network':
                console.log(await NetworkInspector.inspect(
                    args[0],
                    Number(args[1])
                ));
                break;

            case 'sockets':
                console.log(await NetworkInspector.listeningSockets());
                break;

            case 'shell-script':
                console.log(await ShellScriptBuilder.create(args[0]));
                break;

            case 'console':
                await new InteractiveConsole().start();
                break;

            case 'test':
                await selfTest();
                break;

            default:
                console.log([
                    'Usage:',
                    'node linux-backend.js system',
                    'node linux-backend.js processes [limit]',
                    'node linux-backend.js process <pid>',
                    'node linux-backend.js permissions <path>',
                    'node linux-backend.js chmod <path> <octal-mode>',
                    'node linux-backend.js service <name>',
                    'node linux-backend.js service-action <name> <action>',
                    'node linux-backend.js logs <file>',
                    'node linux-backend.js journal <service> [lines]',
                    'node linux-backend.js network <host> <port>',
                    'node linux-backend.js sockets',
                    'node linux-backend.js shell-script <path.sh>',
                    'node linux-backend.js console',
                    'node linux-backend.js test'
                ].join('\n'));
        }
    } catch (error) {
        bus.publish('operation:failed', {
            message: error.message,
            code: error.code || 'UNEXPECTED_ERROR'
        });

        process.exitCode = 1;
    }
}

if (require.main === module) {
    main();
}

module.exports = {
    CommandExecutor,
    ProcessMonitor,
    PermissionInspector,
    ServiceManager,
    LogProcessor,
    NetworkInspector,
    SystemInformation,
    ShellScriptBuilder,
    OperationsBus
};
