import { closeSync, openSync, readFileSync, readSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import path from "node:path";
import { MessageChannel, Worker, receiveMessageOnPort, type MessagePort } from "node:worker_threads";
import { openDatabase, requireAppSchema, resolveMediaDir, resolveSupportDir } from "./db.js";

/**
 * The clip history as the tools see it, whichever way it is stored.
 *
 * A plain database is opened directly. An encrypted one cannot be: node:sqlite has no
 * cipher, and this process never gets the key. Those requests go to the running Clippy app
 * over a Unix socket beside the database (protocol: Sources/ClippyCLICore/HistoryBridge.swift).
 */
export interface HistoryDatabase {
  prepare(sql: string): HistoryStatement;
  exec(sql: string): void;
  close(): void;
  /** Contents of the sensitive-flag file, or null when nothing was ever flagged. Throws when unreadable. */
  sensitiveFlagsText(): string | null;
  /** Path of a stored image or file that a client can read. */
  mediaPath(name: string): string;
}

export interface HistoryStatement {
  all(...params: unknown[]): unknown[];
  get(...params: unknown[]): unknown;
  run(...params: unknown[]): { changes: number | bigint; lastInsertRowid: number | bigint };
}

const PLAIN_HEADER = "SQLite format 3\0";
export const BRIDGE_SOCKET = "bridge.sock";

/** SQLCipher encrypts the first page too, so an encrypted file lacks SQLite's own header. */
export function isEncryptedDatabase(dbPath: string): boolean {
  let file: number;
  try {
    file = openSync(dbPath, "r");
  } catch {
    return false;
  }
  try {
    const head = Buffer.alloc(PLAIN_HEADER.length);
    const count = readSync(file, head, 0, head.length, 0);
    return count > 0 && head.toString("latin1") !== PLAIN_HEADER;
  } finally {
    closeSync(file);
  }
}

/**
 * Opens the history for one tool call; the caller closes it afterwards. Holding it open
 * between calls would keep Clippy from converting the file when the user turns encryption
 * on or off, and would leave this process on the old file.
 */
export function openHistory(dbPath: string): HistoryDatabase {
  if (!isEncryptedDatabase(dbPath)) return new PlainHistory(dbPath);
  const bridged = new BridgedHistory(resolveSupportDir(dbPath));
  requireAppSchema(bridged);
  return bridged;
}

class PlainHistory implements HistoryDatabase {
  private readonly db: DatabaseSync;

  constructor(private readonly dbPath: string) {
    this.db = openDatabase(dbPath);
  }

  prepare(sql: string): HistoryStatement {
    return this.db.prepare(sql) as unknown as HistoryStatement;
  }

  exec(sql: string): void {
    this.db.exec(sql);
  }

  close(): void {
    this.db.close();
  }

  sensitiveFlagsText(): string | null {
    const file = path.join(resolveMediaDir(this.dbPath), "_sidecar", "sensitive-flags.json");
    try {
      return readFileSync(file, "utf8");
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code === "ENOENT") return null;
      throw err;
    }
  }

  mediaPath(name: string): string {
    return path.join(resolveMediaDir(this.dbPath), name);
  }
}

export class HistoryUnavailable extends Error {
  constructor() {
    super(
      "The clip history is encrypted, so Clippy has to be running and has to allow this: " +
        "Settings > Privacy & Security > Encryption > Command line tool and MCP server.",
    );
  }
}

interface QueryReply {
  rows: Record<string, unknown>[];
  changes: number;
  lastID: number;
}

class BridgedHistory implements HistoryDatabase {
  private readonly line: SyncLine;

  constructor(supportDir: string) {
    this.line = new SyncLine(path.join(supportDir, BRIDGE_SOCKET));
    try {
      this.request({ op: "hello" });
    } catch (err) {
      this.line.close();
      throw err;
    }
  }

  private request(message: Record<string, unknown>): Record<string, unknown> {
    const reply = JSON.parse(this.line.request(JSON.stringify(message))) as Record<string, unknown>;
    if (reply.ok !== true) throw new Error(String(reply.error ?? "Clippy refused the request"));
    return reply;
  }

  private query(sql: string, args: unknown[]): QueryReply {
    return this.request({ op: "query", sql, args }) as unknown as QueryReply;
  }

  prepare(sql: string): HistoryStatement {
    return {
      all: (...params) => this.query(sql, params).rows,
      get: (...params) => this.query(sql, params).rows[0],
      run: (...params) => {
        const reply = this.query(sql, params);
        return { changes: reply.changes, lastInsertRowid: reply.lastID };
      },
    };
  }

  exec(sql: string): void {
    this.query(sql, []);
  }

  close(): void {
    this.line.close();
  }

  sensitiveFlagsText(): string | null {
    return this.request({ op: "flags" }).flags as string | null;
  }

  mediaPath(name: string): string {
    return this.request({ op: "media", name }).path as string;
  }
}

/** Runs in the worker: owns the socket, answers each request with one reply line. */
const WORKER_SOURCE = `
const net = require("node:net");
const { workerData } = require("node:worker_threads");
const { socketPath, port, signal } = workerData;
const flag = new Int32Array(signal);
let received = [];
let waiting = false;
let closed = false;
const answer = (message) => {
  waiting = false;
  port.postMessage(message);
  Atomics.store(flag, 0, 1);
  Atomics.notify(flag, 0);
};
const socket = net.createConnection(socketPath);
socket.on("data", (chunk) => {
  received.push(chunk);
  if (chunk[chunk.length - 1] !== 10) return;
  const line = Buffer.concat(received).toString("utf8");
  received = [];
  if (waiting) answer({ line });
});
const gone = () => {
  closed = true;
  if (waiting) answer({ closed: true });
};
socket.on("error", gone);
socket.on("close", gone);
port.on("message", (text) => {
  if (text === null) { socket.destroy(); port.close(); return; }
  waiting = true;
  if (closed) answer({ closed: true });
  else socket.write(text + "\\n");
});
`;

/**
 * One request and one reply at a time over a Unix socket, blocking the caller. The tool
 * handlers are synchronous (node:sqlite is), and Node has no synchronous sockets, so a
 * worker thread does the talking while this thread waits on shared memory.
 */
class SyncLine {
  private static readonly TIMEOUT_MS = 15_000;
  private readonly port: MessagePort;
  private readonly worker: Worker;
  private readonly flag: Int32Array;

  constructor(socketPath: string) {
    const signal = new SharedArrayBuffer(4);
    this.flag = new Int32Array(signal);
    const { port1, port2 } = new MessageChannel();
    this.port = port1;
    this.worker = new Worker(WORKER_SOURCE, {
      eval: true,
      workerData: { socketPath, port: port2, signal },
      transferList: [port2],
    });
    // Neither may keep the server alive after its client went away.
    this.worker.unref();
    this.port.unref();
  }

  request(line: string): string {
    Atomics.store(this.flag, 0, 0);
    this.port.postMessage(line);
    if (Atomics.wait(this.flag, 0, 0, SyncLine.TIMEOUT_MS) === "timed-out") throw new HistoryUnavailable();
    const reply = receiveMessageOnPort(this.port)?.message as { line?: string } | undefined;
    if (reply?.line === undefined) throw new HistoryUnavailable();
    return reply.line;
  }

  close(): void {
    this.port.postMessage(null);
  }
}
