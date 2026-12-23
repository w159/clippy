// Encrypted history: the server must go through Clippy's socket, never the file, and must
// say what to do while Clippy is not there. This process plays Clippy: it answers the bridge
// protocol from a plain database kept elsewhere. (The real app side is covered by the Swift
// test HistoryBridgeTests, which drives this same server against it.)
import { spawn } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import net from "node:net";
import { tmpdir } from "node:os";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";

const here = path.dirname(new URL(import.meta.url).pathname);
// Short on purpose: a Unix socket path must fit in about 100 bytes.
const dir = mkdtempSync(path.join(process.platform === "darwin" ? "/tmp" : tmpdir(), "cmcp-"));
const dbPath = path.join(dir, "clippy.sqlite");
const secretPath = path.join(dir, "behind-the-bridge.db");
const socketPath = path.join(dir, "bridge.sock");
mkdirSync(path.join(dir, "media"));
writeFileSync(dbPath, Buffer.alloc(8192, 0xa5));

const store = new DatabaseSync(secretPath);
store.exec(readFileSync(path.join(here, "schema.sql"), "utf8"));
store.exec(`INSERT INTO category (name, colorHex, iconKind, iconValue, sortOrder, isStarter, createdAt)
            VALUES ('Pinned', '#FF9500', 'symbol', 'pin.fill', 0, 1, '2026-01-01 00:00:00.000')`);

function check(condition, message) {
  if (!condition) throw new Error(message);
}

let flags = null;
let connections = 0;
const seen = [];
function startBridge() {
  const server = net.createServer((socket) => {
    connections += 1;
    let text = "";
    socket.on("data", (chunk) => {
      text += chunk;
      let end;
      while ((end = text.indexOf("\n")) >= 0) {
        const request = JSON.parse(text.slice(0, end));
        text = text.slice(end + 1);
        seen.push(request.op === "query" ? request.sql.trim().split(/\s/)[0] : request.op);
        let reply;
        try {
          reply = { ok: true, ...answer(request) };
        } catch (err) {
          reply = { ok: false, error: err.message };
        }
        // In two pieces, as a large reply arrives.
        const line = JSON.stringify(reply) + "\n";
        socket.write(line.slice(0, 5));
        setTimeout(() => socket.write(line.slice(5)), 2);
      }
    });
    socket.on("error", () => {});
  });
  return new Promise((resolve) => server.listen(socketPath, () => resolve(server)));
}
function answer(request) {
  switch (request.op) {
    case "hello": return { version: 1 };
    case "flags": return { flags };
    case "media": return { path: `/readable/${request.name}` };
    case "query": {
      const statement = store.prepare(request.sql);
      if (/^\s*(SELECT|PRAGMA)/.test(request.sql)) return { rows: statement.all(...request.args), changes: 0, lastID: 0 };
      const info = statement.run(...request.args);
      return { rows: [], changes: info.changes, lastID: Number(info.lastInsertRowid) };
    }
    default: throw new Error("unknown operation");
  }
}

const child = spawn("node", [path.join(here, "..", "build", "index.mjs")], {
  env: { ...process.env, CLIPPY_DB_PATH: dbPath },
  stdio: ["pipe", "pipe", "pipe"],
});
let exited = null;
child.on("exit", (code) => (exited = code));
child.stderr.on("data", (data) => process.stderr.write(`[server] ${data}`));
let buffer = "";
const pending = new Map();
child.stdout.on("data", (chunk) => {
  buffer += chunk;
  let end;
  while ((end = buffer.indexOf("\n")) >= 0) {
    const message = JSON.parse(buffer.slice(0, end));
    buffer = buffer.slice(end + 1);
    pending.get(message.id)?.(message);
  }
});
let nextID = 0;
function rpc(method, params) {
  const id = ++nextID;
  child.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`${method} timed out`)), 20_000);
    pending.set(id, (message) => {
      clearTimeout(timer);
      resolve(message);
    });
  });
}
async function call(name, args) {
  const { result } = await rpc("tools/call", { name, arguments: args });
  const text = result.content[0].text;
  return result.isError ? { failed: text } : JSON.parse(text);
}

let bridge;
try {
  await rpc("initialize", { protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "encrypted", version: "0" } });
  child.stdin.write(JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized", params: {} }) + "\n");

  const without = await call("clippy_list_recent", {});
  check(without.failed?.includes("Clippy has to be running"), `no useful message without Clippy: ${JSON.stringify(without)}`);
  check(exited === null, "server exited because Clippy was not running");
  check(Array.isArray((await call("clippy_list_scripts", {})).scripts), "scripts need no database, yet failed");

  bridge = await startBridge();
  const text = 'Line one\nline "two" \u00e9\u{1F600}';
  const created = await call("clippy_create_clip", { text, title: "bridged", categoryID: 1 });
  check(created.id > 0 && created.categories.length === 1, `create failed: ${JSON.stringify(created)}`);
  check(seen.includes("BEGIN") && seen.includes("COMMIT"), "write did not run in a transaction");
  const read = await call("clippy_get_clip", { id: created.id });
  check(read.contentText === text, "text did not survive the bridge");
  const found = await call("clippy_search_clips", { query: "two" });
  check(found.results.length === 1 && found.results[0].id === created.id, "search through the bridge found nothing");
  check((await call("clippy_stats", {})).clips.total === 1, "stats through the bridge are wrong");

  store.prepare(`INSERT INTO clips (contentText, typeIdentifier, createdAt, contentKind, mediaFilename)
                 VALUES ('', 'public.png', '2026-01-02 00:00:00.000', 'image', 'abc.png')`).run();
  const image = (await call("clippy_list_recent", { kind: "image" })).results[0];
  const media = (await call("clippy_get_clip", { id: image.id })).media;
  check(media.mediaPath === "/readable/abc.png", `media path did not come from Clippy: ${JSON.stringify(media)}`);

  // Sensitive clips stay withheld when the flags come over the bridge, and all do when they are damaged.
  const { createHash } = await import("node:crypto");
  flags = JSON.stringify({ [`t-${createHash("sha256").update(text).digest("hex")}`]: { confidence: 2 } });
  check((await call("clippy_get_clip", { id: created.id })).error === "sensitive_content_withheld", "flagged clip was handed out");
  flags = "{ damaged";
  check((await call("clippy_list_recent", {})).results.length === 0, "damaged flags did not withhold everything");
  flags = null;

  // A failing write rolls back and reports; the next call works.
  const before = seen.length;
  const failed = await call("clippy_create_clip", { text: "x", categoryID: 999_999 });
  check(failed.failed, "write to a missing category succeeded");
  check(seen.slice(before).includes("ROLLBACK"), "failed write was not rolled back");
  check((await call("clippy_stats", {})).clips.total === 2, "failed write left a clip behind");

  // The user turns encryption off: Clippy swaps in a plain file and the same server follows.
  bridge.close();
  store.exec("PRAGMA wal_checkpoint(TRUNCATE)");
  store.close();
  renameSync(secretPath, dbPath);
  rmSync(socketPath, { force: true });
  const used = connections;
  const plain = await call("clippy_get_clip", { id: created.id });
  check(plain.contentText === text, "server did not follow the switch back to a plain file");
  check(connections === used, "server used the bridge for a plain file");
  console.log("ENCRYPTED OK: bridge used, refused politely without Clippy, followed the switch");
} finally {
  child.kill();
  bridge?.close();
  rmSync(dir, { recursive: true, force: true });
}
process.exit(0);
