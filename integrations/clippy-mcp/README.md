# clippy-mcp

An MCP server that lets Claude read and write the [Clippy](../../) macOS clipboard manager's data: clips, categories, scripts, and AI actions. It talks directly to Clippy's GRDB/SQLite database and to the two JSON stores beside it (no app API needed).

See [SCHEMA.md](./SCHEMA.md) for the exact tables, columns, FTS setup, JSON shapes, and file:line citations the server was built from.

## Tools

### Orientation

| Tool | Purpose |
|---|---|
| `clippy_stats()` | Totals, filed/unfiled split, kind breakdown, categories with counts, top source apps. |

### Clips

| Tool | Purpose |
|---|---|
| `clippy_search_clips(query, kind?, categoryID?, sourceApp?, limit?)` | FTS5 search with filters. Returns 300-char previews. |
| `clippy_list_recent(kind?, limit?)` | Most recent clips, newest first. |
| `clippy_get_clip(id)` | One clip in full, incl. contentText and media/thumb file paths. |
| `clippy_create_clip(text, title?, categoryID?)` | Insert a text clip, optionally filed. |
| `clippy_update_clip(id, text?, title?)` | Rewrite a clip's content and/or title. |
| `clippy_delete_clips(ids[])` | Delete up to 500 clips in one call. |

### Categories

| Tool | Purpose |
|---|---|
| `clippy_list_categories()` | All categories with clip counts. |
| `clippy_create_category(name, colorHex?, iconKind?, iconValue?)` | Create a category. |
| `clippy_update_category(id, name?, colorHex?, iconKind?, iconValue?, position?)` | Rename, recolor, re-icon, reorder. |
| `clippy_delete_category(id)` | Delete the board. Clips are released, not deleted. Starter category is protected. |
| `clippy_assign_clips(clipIDs[], categoryID, member)` | File or unfile up to 500 clips at once. |

### Scripts

`clippy_list_scripts()`, `clippy_get_script(id)`, `clippy_create_script(...)`,
`clippy_update_script(id, ...)`, `clippy_delete_script(id)` over `scripts.json`.

**Scripts created or edited here land `isEnabled: false`.** Clippy executes
scripts as the signed-in user, so a tool that could both write and enable one
would be a path from any connected MCP client to arbitrary shell on the Mac.
`ScriptRunner` refuses a disabled script, and there is deliberately no parameter
to enable one - that requires a human in Settings > Scripts. An edit re-disables,
because the previous approval was for the previous body.

### AI actions

`clippy_list_ai_actions()`, `clippy_get_ai_action(id)`,
`clippy_create_ai_action(...)`, `clippy_update_ai_action(id, ...)`,
`clippy_delete_ai_action(id)` over `ai-actions.json`. Prompt templates must
contain `{clip}`. Built-in actions can be edited but not deleted.

### Retired aliases

`clippy_search`, `clippy_get`, `clippy_add`, `clippy_delete`, and
`clippy_set_category` were removed. Use `clippy_search_clips`, `clippy_get_clip`,
`clippy_create_clip`, `clippy_delete_clips`, and `clippy_assign_clips`.

### HTTP transport and authentication

With `CLIPPY_MCP_PORT` set the server listens on `127.0.0.1:<port>` (`/mcp`,
`/health`). Every request, including `/health`, must send
`Authorization: Bearer <token>`, where the token is the per-install secret in the
`CLIPPY_MCP_TOKEN` environment variable (at least 32 characters; Clippy generates
it and stores it in the Keychain). Without the variable the server refuses to
start; a missing or wrong token gets `401`. The stdio transport (no
`CLIPPY_MCP_PORT`) is a private pipe to the parent process and needs no token.

The FTS index (`clips_fts`) is kept in sync automatically by Clippy's own database triggers, so clip writes need no manual FTS maintenance.

## JSON Schema dialect

Tool schemas are serialized with `z.toJSONSchema(..., { target: "draft-07", io: "input" })`.
`io: "input"` keeps fields that have a default optional. The target is
load-bearing: `openapi-3.0` emits the draft-04 boolean form
`"exclusiveMinimum": true`, which MCP clients reject, and a tool whose schema
fails validation is dropped from the model's tool list **with no error**. Five of
the original eight tools were invisible this way. `test/smoke.mjs` walks every
advertised schema and fails the build on a non-numeric `exclusiveMinimum`.

## Prerequisites

- Node.js 22.13 or newer. The server uses Node's built-in `node:sqlite` module, which is available unflagged from v22.13, so there are no native dependencies to compile or ship.
- Clippy installed and launched at least once (so the database exists). The default DB path is `~/Library/Application Support/Clippy/clippy.sqlite`.

## Build

```bash
cd integrations/clippy-mcp
npm install
npm run build
```

This bundles everything into a single `build/index.mjs` (the server entry point) via esbuild. `npm test` builds, runs an offline smoke test against a throwaway database, then checks that the plugin's vendored copy exposes the same tools as the fresh build.

That last check compares the tool contract rather than bytes. esbuild writes each bundled module's resolved path into the output as a comment, so a checkout whose `node_modules` is a symlink (the `node_modules.nosync.noindex` layout that keeps npm churn out of iCloud) builds a bundle that differs from CI's in ~219 comment lines and nothing else. `diff` calls that stale; it is not. `test/bundle-parity.mjs` starts both bundles, asks each for `tools/list`, and compares normalized names, descriptions, and schemas.

There are three copies of the built server and they are updated by different things:

| Copy | Written by |
|---|---|
| `build/index.mjs` | `npm run build` |
| `integrations/clippy-plugin/mcp/index.mjs` | `integrations/scripts/sync-mcp.sh` |
| `Clippy.app/Contents/Resources/clippy-mcp/index.mjs` | `scripts/make-app.sh`, at app build |

The third is the one the app actually runs (`McpServerController` launches it), so a source fix does not reach a running Clippy until the app is rebuilt and installed. MCP clients also negotiate their tool list at startup, so the client needs a restart afterwards.

## Configuration

The server resolves the database at `~/Library/Application Support/Clippy/clippy.sqlite`. Override with the `CLIPPY_DB_PATH` environment variable.

### Encrypted history

When encryption is on in Clippy (Settings > Privacy & Security), the server cannot open the file and never gets the key. It sends its queries to the running app over the Unix socket `bridge.sock` beside the database. So Clippy has to be running, and "Command line tool and MCP server" has to be on in the same place. Otherwise each tool call says so, and works again as soon as Clippy is there. The server opens the history for each call and closes it afterwards, so Clippy can convert the file while the server stays up.

### Claude Desktop

Add to `~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "clippy": {
      "command": "node",
      "args": ["/Users/jerry/Downloads/clippy/integrations/clippy-mcp/build/index.mjs"]
    }
  }
}
```

### Claude Code (project `.mcp.json`)

Add to a `.mcp.json` at your project root:

```json
{
  "mcpServers": {
    "clippy": {
      "command": "node",
      "args": ["/Users/jerry/Downloads/clippy/integrations/clippy-mcp/build/index.mjs"]
    }
  }
}
```

Use an absolute path to `build/index.mjs`. To point at a non-default database, add `"env": { "CLIPPY_DB_PATH": "/path/to/clippy.sqlite" }`.

## Live refresh

Writes made here appear in the running app within about two seconds.

GRDB's `ValueObservation` does not detect commits from another connection, and
the app holds `scripts.json` / `ai-actions.json` in memory, so before this the
app not only failed to show an MCP write, its next save overwrote one. Clippy now
runs an `ExternalChangeWatcher` that polls SQLite's `data_version` (which
increments only for commits from *other* connections, so the app's own captures
never trip it) and the two JSON files' modification dates, then calls
`Database.notifyChanges(in: .fullDatabase)` to make observation republish.

## Safety

- All SQL uses parameterized statements; user input is never interpolated into SQL.
- Clippy owns database creation, WAL mode, and schema migrations. MCP refuses a missing or incompatible schema and never creates or migrates the database.
- MCP does not change `journal_mode`; each SQLite-mutating tool runs atomically in `BEGIN IMMEDIATE`, with `busy_timeout = 5000` so short app writes can finish before MCP proceeds.
- Scripts written here are disabled until a human enables them (see above).
- Search and list results carry 300-character previews; full clip text requires
  `clippy_get_clip` on a specific id, so a broad search does not dump a whole
  clipboard history - which at a regulated firm is client data - into a transcript.
- Every tool call writes one audit line to stderr (timestamp, outcome, tool name,
  argument key names, never argument values). Clippy captures that stream, so
  "what did the assistant read and change" is answerable after the fact.
- JSON stores are written atomically (temp file plus rename), so the app never
  reads a half-written file.
- No secrets are stored in code.
