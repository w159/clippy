<div align="center">
  <img src="img/Clippy.png" width="160" alt="Clippy">

  <h1>Clippy</h1>

  <p><strong>The clipboard manager for people who copy and paste all day.</strong></p>
  <p>Every clip you copy, searchable in a keystroke. Pins, categories, AI actions, scripts, and 1Password access, all in a panel that pops up right where you are typing. Your history stays on your Mac unless you choose to send it somewhere.</p>

  <p>
    <img src="https://img.shields.io/badge/macOS-26%2B-0ea5e9?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 26+">
    <img src="https://img.shields.io/badge/Price-Free-22c55e?style=for-the-badge" alt="Free">
    <img src="https://img.shields.io/badge/Privacy-Local%20first-a855f7?style=for-the-badge" alt="Local first">
    <img src="https://img.shields.io/badge/Updates-Auto-15803d?style=for-the-badge" alt="Auto update">
  </p>

  <p>
    <a href="https://github.com/w159/clippy/releases/latest"><strong>Download for macOS</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="#getting-started">Getting started</a>
    &nbsp;&middot;&nbsp;
    <a href="#keyboard-shortcuts">Shortcuts</a>
    &nbsp;&middot;&nbsp;
    <a href="#for-developers">For developers</a>
  </p>
</div>

---

## See it in action

The panel, with a preview of the selected clip:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="img/clippy_panel_dark.png">
    <img src="img/clippy_panel_light.png" width="860" alt="The Clippy panel: categories on the left, clipboard history in the middle, a preview of the selected image on the right">
  </picture>
</p>

Smart actions for a clip with a date, an address and a phone number:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="img/clippy_smart_actions_dark.png">
    <img src="img/clippy_smart_actions_light.png" width="860" alt="The Clippy panel with a site visit selected; the inspector offers Add to Calendar, Show in Maps and Call">
  </picture>
</p>

Settings:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="img/clippy_settings_dark.png">
    <img src="img/clippy_settings_light.png" width="816" alt="Clippy Settings open on Appearance, with themes and accent colors">
  </picture>
</p>

## What Clippy does

Press **Ctrl+Shift+Cmd+V** anywhere and Clippy appears at your cursor. Type to search your history, hit Return to paste. That is the whole loop, and it stays out of your way the rest of the time.

- **Clipboard history that you can actually find.** Everything you copy is captured and indexed for instant full-text search. Titles you gave come first, then whole words, then parts of words, then clips copied from a matching app. A typo falls back to the nearest word in your history and says so, and a match deep inside a long clip is shown in its row.
- **Smart actions on what you copied.** Select a clip and the inspector offers what you would do next: open a link, email an address, call a number, show an address in Maps, add a date to your calendar, or open the link in a QR code from a screenshot. Detection runs on your Mac with Apple's data detectors and Vision.
- **Links without tracking.** Copy Link Without Tracking removes `utm_` campaign tags, click ids such as `fbclid` and `gclid`, and share ids on YouTube, Spotify, X, TikTok, LinkedIn and Reddit. Turn on "Remove tracking from copied links" in Settings > Capture to clean every link as you copy it.
- **Pause and forget.** Pause capture for 5, 15 or 60 minutes or until you resume, from the menu bar or the command palette, and the panel shows when it resumes. Copied something private by mistake? Forget Recent Clips deletes the unpinned clips from the last 15 minutes, hour or day.
- **Share anywhere.** Send a clip to Messages, Mail, AirDrop or Notes from the inspector or the right-click menu.
- **Pins and categories.** Keep the snippets you reuse one keystroke away. Pinned clips move out of History into their own list in the sidebar, and history limits and "clear" actions leave them alone. Organize the rest into color-coded categories, or let a smart collection gather clips by rule.
- **Appears at your caret.** The panel opens right where you are typing, not in a corner of the screen. In apps that hide the caret it falls back to the mouse.
- **Clips you can tell apart.** Links, emails, file paths, colors, and images are recognized and shown with the icon of the app you copied from, a color swatch, or a thumbnail. Switch the list to compact rows or a card grid, with cards tinted to match the source app.
- **AI actions on any clip.** Summarize, rewrite, translate, fix grammar, or run your own custom prompts on a clip. Define your own actions with a prompt template, then review the result before it replaces anything.
- **An AI assistant built in.** Chat with an assistant that can search your clips, create new ones, and (only when you allow it) run your saved scripts or search the web. Works on device with Apple Intelligence or a local server such as Ollama or LM Studio, or with your own key for OpenAI, Anthropic, Google Gemini, Azure, OpenRouter and others.
- **Run scripts on your clips.** Save shell scripts and run them from the panel, with live status and output you can copy or save as a new clip.
- **Snippets, transforms and a paste stack.** Expand saved text from a short abbreviation (turn this on in Settings > Snippets), change case, encoding or line order before you paste, and queue several clips to paste one after another.
- **1Password access.** Off until you turn it on in Settings > Integrations; it uses the 1Password command-line tool. Browse a 1Password item's full detail, reveal and copy individual fields, and pull TOTP codes on demand. Secrets are marked concealed and the clipboard clears itself after 90 seconds unless you change that.
- **View and edit images.** Image clips have Open Image, Edit (Cmd+E) and Extract Text on hover and at the top of the right-click menu. Edit opens Clippy's own editor (crop, rotate, flip). Open Image uses your default image app or the one you pick in Settings, and an edit you save there is read back into the clip.
- **Extract text from images (OCR).** Right-click an image clip and "Extract Text" using Apple's on-device Vision engine. Copy the result, paste it, or save it as a new clip.
- **Make it yours.** Themes, accent colors, panel transparency, card styles, typography, capture sounds, and panel size and position are all adjustable.
- **Optional iCloud sync.** Turn it on to keep clips and categories in step across your Macs through iCloud Drive. Off by default.
- **Easy to keep current.** Clippy checks for updates by itself and installs signed ones in place.

## Privacy

Clippy is local-first. Your clips live on your Mac in `~/Library/Application Support/Clippy`: text in `clippy.sqlite`, copied images and files in a folder beside it. None of it is sent anywhere unless you turn on a feature that needs it: iCloud sync, an AI provider that is not on your Mac, the assistant's web search, link previews (they fetch the page a copied link points to), or the MCP server, which lets AI apps you choose read your clips. All of them are off by default.

- **Encryption on disk, if you want it.** Settings > Privacy & Security > Encryption encrypts your clips, images, drafts and backups with a key kept in your Keychain, and gives you a recovery code. Exported archives and the iCloud copy stay readable so your other Macs can open them. Snippets, scripts and AI actions are not encrypted.
- Passwords and other content marked concealed by the source app (the `org.nspasteboard.ConcealedType` marker) are never stored.
- Transient and auto-generated clipboard writes are never stored.
- Any app you add to the ignore list is never captured.
- Clips that look like keys, card numbers or other secrets are masked. App lock can ask for Touch ID or your password before it shows your clips, and retention rules can delete clips after a number of days.
- You can pause capture at any time, and Forget Recent Clips removes what you just copied. Copies that arrive from your iPhone or iPad through Universal Clipboard are labeled as such.
- Script and code execution by the assistant are off by default. When on, it asks before each run, naming the script or showing the full code, and code it writes runs in a sandbox without network access.

## Getting started

1. **Download** the latest `Clippy-<version>.zip` from the [releases page](https://github.com/w159/clippy/releases/latest) and unzip it.
2. **Move** `Clippy.app` to your Applications folder and open it. Clippy lives in the menu bar, not the Dock.
3. **Grant Accessibility access** when prompted (System Settings > Privacy & Security > Accessibility). This lets Clippy read where your cursor is and paste for you. It is required for the panel to appear at your caret and paste in place.
4. **Press Ctrl+Shift+Cmd+V** in any app to open the panel. Start typing to search, press Return to paste. An update keeps the shortcut you already had, which was Cmd+Shift+V unless you changed it. To pick another, open Settings > General > Shortcuts.

Requires macOS 26 (Tahoe) or newer.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Open the panel | Ctrl+Shift+Cmd+V |
| Command palette (every action) | Cmd+K |
| Switch to History | Cmd+1 |
| Switch to the Nth category in the sidebar | Cmd+2 to Cmd+9 |
| Paste the selected clip | Return |
| Paste in the alternate mode (plain or formatted) | Shift+Return |
| Quick paste the Nth visible clip | Cmd+Option+1 to Cmd+Option+9 |
| Extend the selection | Shift+Arrow keys |
| Select all clips | Cmd+A |
| Copy without pasting | Cmd+C |
| Copy as plain text without pasting | Cmd+Shift+C |
| Preview the selected clip (images open in your image app) | Space (with the list focused) |
| Edit the selected clip | Cmd+E |
| Rename the selected clip | Cmd+R |
| Pin the selected clip | Cmd+P |
| Delete the selected clip | Cmd+Delete |
| Undo the last delete | Cmd+Z |
| Clear the selection, then the search, then close | Esc |

## Settings at a glance

| Pane | What you can change |
| --- | --- |
| General | Shortcuts, where and how the panel opens, when it hides, menu bar icon click, launch at login |
| Appearance | Theme, accent and custom colors, transparency, row density and columns, card style, font, preview column, link previews |
| Paste | Plain or rich text by default and per app, typing speed for Send as Keystrokes, paste stack |
| Capture | Polling interval, images and files, tracking removal for copied links, ignored apps and pasteboard types, text recognition, capture sound |
| History | How many clips to keep, clips in more than one category |
| Backup & Data | Import and export, backups, iCloud sync, storage and maintenance, smart collections |
| Snippets | Saved text and the abbreviations that expand it |
| Editor | Font size, line numbers, word wrap, spelling, external editor |
| AI | Provider and key, AI actions, what the assistant may do |
| Suggestions | Smart suggestions, search by meaning |
| Privacy & Security | App lock, encryption, sensitive content, retention rules, audit log, script sandbox |
| Integrations | 1Password, MCP server and the AI apps it is installed in |
| Scripts | Create, edit, and manage your saved scripts |
| About | Version, update check, diagnostics |

---

## For developers

<details>
<summary><strong>Tech stack and design</strong></summary>

Clippy is a native macOS app written in **Swift 6 / SwiftUI**, rendered inside a nonactivating `NSPanel` so it can appear over other apps without stealing focus. It uses the **Accessibility API** for caret positioning and simulated Cmd+V paste, and **GRDB / SQLite with FTS5** for storage and full-text search. Automatic updates are delivered through **Sparkle** with EdDSA-signed releases.

The original stack rationale lives in [`docs/clipboard-manager-stack-decision.md`](docs/clipboard-manager-stack-decision.md).

</details>

<details>
<summary><strong>Build and run from source</strong></summary>

Requires macOS 26+. Builds with Swift 6.3 or later; CI and releases use Xcode 27 and Swift 6.4.

Build the app bundle and open it:

```sh
./scripts/make-app.sh
open build/Clippy.app
```

For a quick development loop:

```sh
swift build && .build/debug/Clippy
```

Use the `.app` bundle for daily usage so the stable bundle id keeps Accessibility permission across rebuilds. `./scripts/make-app.sh 1.2.3` injects an explicit version. Run the test suite with `swift test`.

</details>

<details>
<summary><strong>Project layout</strong></summary>

```text
Sources/Clippy/
  main.swift                       app entry, accessory activation policy
  AppDelegate*.swift               wiring: status item, menu, hotkeys, windows, services
  Capture/                         NSPasteboard polling and filters, pause, forget recent clips
  Storage/                         Clip model, GRDB database, FTS5, categories, archive, media
  SmartActions/                    data detectors, link cleaning, QR codes, calendar invites
  Positioning/CaretLocator.swift   AX caret rect + coordinate conversion
  Panel/                           nonactivating panel, placement, editor window
  Paste/                           pasteboard write + simulated Cmd-V keystroke, per-app rules
  Snippets/, Transforms/           text expansion and text transforms
  AI/                              actions engine, assistant agent, providers, tool defs
  Intelligence/                    on-device suggestions and search by meaning
  Scripts/                         script model, store, runner
  Security/                        app lock, sensitive content, retention, sandbox, audit log
  Integrations/                    1Password, iCloud sync, MCP install + controller
  Intents/                         Shortcuts actions and Spotlight
  Support/                         settings, hotkey, keychain, OCR, sounds, theme, icons
  UI/                              SwiftUI views (list, cards, editor, settings, panels)
Sources/ClippyCLI, ClippyCLICore   the `clippy` command-line tool bundled with the app
```

</details>

<details>
<summary><strong>AI configuration</strong></summary>

AI features are off by default. Enable them in Settings > AI and pick a provider. Apple Intelligence and local servers (Ollama, LM Studio, llama.cpp, vLLM, Jan) need no key; keys for cloud providers (OpenAI, Anthropic, Google Gemini, Azure OpenAI, Mistral, Groq, OpenRouter and others, or any OpenAI-compatible address) are stored in the Keychain.

- **AI actions** run a prompt template against a clip. Templates support `{clip}` and `{instruction}` substitution and per-action temperature, max tokens, and output disposition. The built-ins are editable.
- **The assistant** runs an agentic tool-use loop with tools: `search_clips`, `get_clip`, `create_clip`, `set_clip_category`, `web_search`, `list_scripts`, `run_script`, `execute_code`. Web search, scripts and code execution are off by default, and scripts and code require confirmation for each call. `execute_code` runs in `sandbox-exec` with a 30s timeout, no network and a read-only file system except for a scratch folder; network access, or a run without the sandbox when macOS cannot provide it, needs a separate yes.

</details>

<details>
<summary><strong>MCP server and Claude Code plugin</strong></summary>

Clippy ships an MCP server so external AI agents can read and write your clips. The app bundles it and can install it for supported clients from Settings > Integrations.

- [`integrations/clippy-mcp`](integrations/clippy-mcp) talks directly to Clippy's SQLite database (no running app required, unless the history is encrypted) and exposes 22 tools for clips, categories, scripts and AI actions. Scripts it creates or edits stay disabled until you enable them in Clippy. See its [README](integrations/clippy-mcp/README.md) and [SCHEMA.md](integrations/clippy-mcp/SCHEMA.md). It uses Node's built-in `node:sqlite` (Node 22.13+), so there are no native dependencies.
- [`integrations/clippy-plugin`](integrations/clippy-plugin) is a Claude Code plugin that registers the server and adds `/clippy-search`, `/clippy-add`, and `/clippy-recent` slash commands, three skills and a curator agent.

Override the database path with the `CLIPPY_DB_PATH` environment variable.

</details>

<details>
<summary><strong>Releases and auto-update</strong></summary>

Pushing a version tag runs [`.github/workflows/release.yml`](.github/workflows): tests, an app build at the tag version, an EdDSA-signed zip, a GitHub Release, and a refreshed `appcast.xml` on `main`. You can also start it from the Actions tab with a version number, and it creates the tag.

```sh
git tag v1.4.0
git push origin v1.4.0
```

One-time setup before the first release (the private key must never enter the repo):

```sh
# 1) Get Sparkle's key tools
curl -L -o /tmp/sparkle.tar.xz \
  https://github.com/sparkle-project/Sparkle/releases/download/2.9.3/Sparkle-2.9.3.tar.xz
mkdir -p /tmp/sparkle-dist && tar -xf /tmp/sparkle.tar.xz -C /tmp/sparkle-dist

# 2) Generate the keypair (private key goes to the login Keychain)
/tmp/sparkle-dist/bin/generate_keys

# 3) Commit the printed public key
echo "<public key from step 2>" > scripts/sparkle-public-key.txt

# 4) Export the private key once and add it as the GitHub Actions secret SPARKLE_ED_PRIVATE_KEY
/tmp/sparkle-dist/bin/generate_keys -x /tmp/sparkle-private-key
cat /tmp/sparkle-private-key | pbcopy && rm /tmp/sparkle-private-key
```

Local builds without a real public key skip the updater wiring. Setting `CODESIGN_IDENTITY` switches `make-app.sh` from an ad-hoc signature to Developer ID signing with the hardened runtime for notarization.

</details>

<details>
<summary><strong>Debug flags</strong></summary>

- `--show-panel` opens the panel immediately after launch.
- `--screenshot <path>` renders the panel to a PNG and exits (used for UI smoke tests). Add `--screenshot-query <text>` to search first.
- `--screenshot-settings <path>` does the same for the Settings window.

The pictures in this README come from the "README pictures" CI job (dispatch CI with `readme_pictures`), which draws the real windows with sample clips.

</details>

<details>
<summary><strong>Roadmap</strong></summary>

Tracked in [`docs/ROADMAP.md`](docs/ROADMAP.md).

Full change history is in [`docs/CHANGELOG.md`](docs/CHANGELOG.md).

</details>
