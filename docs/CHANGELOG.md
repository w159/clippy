# Changelog

## Unreleased

### Encrypted history

- Settings > Privacy & Security > Encryption encrypts your saved history: clips, images, stored files, drafts, the assistant conversation and backups. It is off by default. The key is kept in your Keychain, and you get a recovery code in case it is ever lost.
- Clippy restarts to turn it on or off and converts the history before it opens it. The original stays until the converted copy matches it value for value, so a crash, a power cut or a full disk leaves your history as it was. If another program has the history open, Clippy names it and changes nothing.
- Each encrypted backup can be opened on another Mac with the recovery code that was in use when it was made. A backup in the other form, plain or encrypted, is converted when you restore it.
- The command line tool and the MCP server keep working through the running app, and you can switch that off. While encryption is on they need Clippy to be open.
- Spotlight does not show clips while encryption is on. Exported archives and the iCloud copy are not encrypted, and neither are snippets, scripts and AI actions.
- The database library is now SQLCipher, through a copy of GRDB in `Vendor/`. A history that is not encrypted stays an ordinary SQLite file.

### A default shortcut that leaves paste alone

- New installs open Clippy with Control-Shift-Command-V. The old default, Shift-Command-V, is Paste without Formatting in Google Docs, Paste Formula Results in Numbers, Paste Formatting in Office and Paste from History in JetBrains apps, and none of them received it while Clippy was running.
- An update keeps your shortcut. If you never changed it, it stays Shift-Command-V; a shortcut you recorded, or turned off, is untouched. (`PanelShortcutDefault`)
- Settings > General > Shortcuts, and the welcome tour, say when a shortcut is one that common apps use too, what it does there, and that Reset changes it to the new default. You can still use it. Shortcuts that macOS needs are refused, as before.
- Shortcut symbols in those rows no longer overlap each other.
- Reset, "Reset This Pane" and "Reset All Settings" set Control-Shift-Command-V, on updated Macs too.

## v3.0.0 - 2026-12-15 - Smart actions, links without tracking, pause and forget, share

### Smart actions

- The inspector has an Actions section under the clip's content. For the selected clip it offers what you would do next: Open the link's site, Email an address, Call a number, Show in Maps for a street address, and Add to Calendar for a date. Add to Calendar opens an event file in your calendar app, which asks where to add it, so Clippy needs no calendar permission. A date with no time is an all-day event, a timed one lasts an hour, and dates more than a day in the past are skipped.
- Image clips with a QR code (a screenshot of a menu, a ticket, a Wi-Fi card) offer Open for its link and Copy QR Code Text. Up to three codes per image are read with Apple's Vision on your Mac.
- Detection uses Apple's data detectors and runs off the main thread after the selection settles, so moving through the list does not slow down. Results are kept per clip, so going back to a clip shows its actions at once. A clip offers at most six actions, only its first 4,000 characters are read, and sensitive clips and file clips offer none.

### Links without tracking

- Copy Link Without Tracking removes `utm_` campaign tags and click ids (`fbclid`, `gclid`, `msclkid`, `mc_cid`, `igshid`, `ttclid` and others) from a link. Share ids are removed only on the site that uses them: `si` on YouTube and Spotify, `s` and `t` on X, TikTok's share fields, LinkedIn's `trk` fields and Reddit's `share_id`. Every other part of the link stays as it was, including `ref`, the page anchor and encoded characters.
- It is in the inspector, in the right-click menu of a link that carries tracking, and in the command palette. Remove link tracking is also a text transform for clips with several links.
- Settings > Capture > Links has "Remove tracking from copied links". When it is on, Clippy cleans a link as you copy it, so both the clipboard and your history hold the clean link. It is off by default.

### Pause and forget

- Pause Capture in the menu bar menu pauses for 5, 15 or 60 minutes or until you resume. The command palette offers 15 minutes, an hour, or until you resume. While capture is paused the panel footer says until when, with a Resume button, and the menu offers Resume Capture. A timed pause ends on its own, and is checked again when the Mac wakes. A pause does not carry over a restart of Clippy.
- Forget Recent Clips, in the menu bar menu and the palette, deletes the clips copied in the last 15 minutes, hour or day after asking with a count. Pinned and filed clips are kept. Their image files and Spotlight entries are removed with them.

### Share

- The inspector's action bar has a Share button, and the right-click menu has Share, for text, image and file clips. Sensitive clips cannot be shared. Quick Look and Share are icon buttons beside Paste, so Paste keeps its full label in a narrow inspector.

### Universal Clipboard

- A copy that comes from your iPhone or iPad is labeled Universal Clipboard, with its own icon. Before, it was credited to whichever Mac app was in front.

### Look and feel

- The header's sidebar, pin and more buttons sit together in one glass toolbar, with Close on its own. Before, the three blurred into one shape.
- The inspector scrolls as one column (title, content, Actions, Details) with the Paste bar fixed at the bottom. A short clip no longer leaves an empty grey box under its text, and the column returns to the top when you pick another clip.
- The Settings sidebar starts below the search field. Before, General sat half hidden under it when Settings opened on a pane lower in the list.
- Clear Unpinned History in the menu bar menu ends with an ellipsis, because it asks before it deletes.

### Speed

- Measured against 2.4.5 on the same CI Mac, alternating 2.4.5 and 3.0 runs, on macOS 27 and macOS 26.
- Moving through history with the arrow keys takes a median 28.6 ms per press on macOS 27 (2.4.5: 28.7 ms) and 27.1 ms on macOS 26 (2.4.5: 25.6 ms). Across the ten paired runs made during this release, 3.0 ranged from even to about 2 ms slower per press, which is the cost of the inspector's Actions section and Share button.
- Typing in search and opening Settings showed no consistent difference: from run to run 3.0 was sometimes faster and sometimes slower than 2.4.5 (Settings opening between 12% faster and 14% slower, by the median of each run).
- The Share button builds the share sheet only when pressed, and a clip with no actions adds nothing to the inspector's layout, so arrowing through plain clips does little more work than in 2.4.5. A latency run that hangs is now stopped after 10 minutes in CI.

## v2.4.5 - 2026-12-10 - Lockup fixed, images you can open and edit, search that finds things

### Lockup fixed

- Extracting text from an image no longer locks Clippy up. With "Hide on click away" on, opening the result sheet took keyboard focus from the panel, the panel hid itself with the sheet still attached, and macOS kept the app in a modal state with nothing on screen to dismiss. v2.4.4 did not fix this: it treated the freeze as slow image loading. The panel now stays up while a sheet or alert is open, and hiding it by any route (shortcut, Paste in the sheet, Esc) closes its sheets first. (`PanelController.endSheets`, `hideIfFocusLeftClippy`)
- The real-panel tests for this (`PanelReuseTests`) were never run in CI with a window. They are now part of both UI jobs, and the new ones fail on the v2.4.4 code.

### Images

- Image clips have the same actions as text clips: Open Image, Edit (Cmd+E) and Extract Text are at the top level of the right-click menu and on the buttons shown on hover. Edit opens Clippy's image editor (crop, rotate, flip). Before, the menu, buttons and shortcut offered Edit on text clips only, so that editor could not be reached from an image, and Open Image was only under More.
- An edit saved in Preview, or in the image app picked in Settings, is read back into the clip when you return to Clippy. Before, the edit stayed in a temporary copy and was lost.
- The preview column shows images at a readable size. The checkerboard behind transparent images took no height from the image, so every image was drawn as a strip about 10 points tall.

### Search

- A search returns only clips that match it. With "Search by meaning" on, every search, even a nonsense word, also returned the whole history, with unrelated clips between the real hits. Search by meaning now runs only when no clip contains the words of a search of three or more words, shows at most 10 clips, and says that they are related rather than exact.
- Results are ordered by title, whole words, parts of words, then clips that match only by the app they came from.
- The hidden bundle id (`com.vendor.app`) is no longer searched as text, so "com" finds clips that contain "com" and not nearly everything. `app:` still reads it.
- One or two letters match the start of a word instead of any letter inside one.
- A misspelled word that finds nothing falls back to the nearest word in your history ("passwrod" shows "password"), with a notice above the results.
- When the match is deep inside a long clip or in the text of an image, the row and card show the text around it.

### Look and feel

- Row actions no longer cover the text of the selected row. They appear under the pointer only, and the text shortens beside them.
- Rows sit directly on the list, with a fill only for hover and selection, instead of a box around every row.
- Image cards show the image without checkerboard bars on both sides, and action icons are drawn at full strength instead of partly faded.
- The Paste button in the preview column has a readable label on every accent color.
- The pointer stays an arrow over cards, as in other Mac lists.
- Cmd+Delete deletes the selected clips. The shortcut compared against a key code (U+0008) that a Mac Delete key does not send (U+007F), so it did nothing.

### Security

- The MCP server that ships inside Clippy and the Clippy plugin now uses patched libraries. This covers all 24 open Dependabot alerts (1 critical, 8 high, 12 medium, 3 low): `@modelcontextprotocol/sdk` 1.32.2, `zod` 4.6.7, `hono` 4.13.24, `@hono/node-server` 2.1.11, `cross-spawn` 7.1.2, `body-parser` 2.4.0, `qs` 6.17.2, `fast-uri` 3.1.9, `ip-address` 10.7.7. `npm audit` reports 0 vulnerabilities.
- The server moved from zod 3 to zod 4 and builds its tool schemas with zod itself instead of the `zod-to-json-schema` package. All 22 tools keep the same names, fields, defaults and required fields. The smoke test now fails if a field with a default is ever advertised as required.

## v2.4.4 - 2026-12-09 - No more freezes from images and link previews, faster panel and Settings

### Freezes fixed

- **Viewing an image clip no longer freezes Clippy.** Quick Look on an image clip opened the system Quick Look panel under the always-on-top, non-activating clip panel, and the app had to be force quit. Image clips, and file clips whose file is an image, now open in your image app (Preview by default) to view or mark up. The app gets a private copy (mode 0600) in a temp folder, so edits never change the clip in history; the copies are deleted when Clippy quits. The panel hides first unless it is pinned. New setting: "Open images with" in the Preview controls (System default or any installed image app). The right-click item on image clips reads "Open Image".
- Other file clips keep Quick Look, but its panel now opens above the clip panel, and if it cannot take keyboard focus it closes instead of leaving the keyboard stranded.
- **Link previews no longer freeze the panel.** With previews on, every visible link row started its own fetch (17 WebKit page loads in a minute, stalls of 6 to 10 s). Previews now fetch at most two at a time, share one fetch per URL, skip a failed URL for 15 minutes, cancel the fetch when the row scrolls away, and read and write their disk cache off the main thread.
- **Copying a large JPEG, HEIC, GIF, TIFF or PDF image no longer stalls the UI.** The main thread only reads the pasteboard bytes; the conversion to PNG runs on the capture queue.
- The AI provider settings read Apple Intelligence availability once per visit instead of on every redraw.
- Snippet expansion posts its Delete and Left keys without modifier flags, so a still-held Command cannot turn them into Cmd+Delete or Cmd+Left.
- Verified by `swift test` (1638 tests, 18 skipped, 0 failures) with seeded faults proving the new image-capture and link-preview tests fail on broken code. Not verified on a live Mac: opening an image in Preview from the running app.

### Faster

- Typing in search no longer re-renders the whole panel on each keystroke: the query is read only by the views that need it and is parsed once and shared. (74fdda6)
- The filter chip row that appears after the first typed character no longer makes the list and every visible row rebuild on each frame of its resize. Rows keep their identity when results land. (e5cba34)
- Loading older history and the history footer no longer run on each search keystroke, and loading an empty older page writes nothing. (e0735a0)
- Moving the cursor or the selection (arrow keys, Shift moves) re-renders only the old row, the new row, the preview and the footer, not the whole panel and every row. Per-row settings reads and hashing were moved out of the row. (d608abf, c36267b)
- Cursor moves and search keystrokes redraw only what changed: clip kind, sensitivity and content keys are remembered per clip, rows compare by id and drawn fields, the preview is kept instead of rebuilt per move, and sidebar counts and theme colors are computed ahead of time. (ac973c5)
- The panel is built once and reset on each show instead of rebuilt. The slow lookups in Settings panes (storage size, OCR languages, app icons) run off the main thread. (002ac90)
- Settings loads only the pane you open, as v2.4.3 did. An interim build kept every visited pane loaded, which made each switch to a light pane about twice as slow. (99558d1)
- The installed editor list and the color wells load after Settings draws, and the launch-at-login status is refreshed after it, as in v2.4.3. (b3b2e76)
- The Settings pane area is no longer clipped. v2.4.3 had no clip there, every pane scrolls and clips itself, and the clip added layout work to each open. (ed8c4dc)
- Search skips the second tier when the first fills the list and compares result ids instead of whole clips. (002ac90)

### Fixed

- Paste results, refusals and failures now reach the panel banner: copy-only without Accessibility, keystroke typing, rich and image fallbacks, append and merge, paste stack and global hotkeys. (63f52a5)
- Pin and Unpin agree, New Category respects single-category mode, category delete and undo record only what succeeded, and clip rename and reorder failures are shown and rolled back. (63f52a5)
- Older history loads as the cursor or scroll reaches the end, with Retry on failure. Undo delete reports after the write and keeps the step on failure. (63f52a5)
- Cmd+R, Cmd+Return and Cmd+E respect the search field and sensitive clips. (63f52a5)
- Settings panes list every key their controls write, App Lock locks on enable and says why it cannot, retention, sweep, storage and audit failures are shown, and dead settings are gone. (63f52a5)
- The reused panel resets like a fresh one on each show: launch requests wait for unlock, event monitors run only while the panel is shown, search gets focus on every show, and Settings panes reload live state on each visit. App icons refresh per app. (3dea92a)
- Escape closes the actions palette (Shift-F10, Cmd+K) whatever has focus. When the palette opened without its field taking focus, Escape hid the whole panel and left the palette up. Keys that reach the list while the palette is open no longer act on the clips behind it. (123d6cf, 4b06cf5)
- Context menu and card rename release list focus like Cmd+R. (6200b9c)
- Move Here is labelled Finder only, and a paste into a non-Finder app says it was a copy. (6200b9c)
- Crash drafts keep formatting-only edits as RTF; old drafts still load. (6200b9c)
- Paste N as One and combined paste say how many non-text or blank clips were left out. (6200b9c)
- A sequence paste whose target app never activates now leaves the first clip on the clipboard, as the banner says. (6200b9c)
- The selection preview, context menu and ring color stay correct after the selection rework. (094084e)
- A duplicate createdAt index added by a dev build is removed from existing databases. MCP install checks for node and claude no longer run on the Swift concurrency thread pool. (afa8643)
- Fixed build errors in the app icon slots, the panel event monitor, keystroke-run handling and text hashing for clip kinds. (e58c70e, d2dc328, 6260972)

### Tests

- Added tests for sidebar keys and Space, the capture notification, snippet expansion, the script external editor, launch at login, the Sparkle update check and Reset This Pane. (a606426)
- Added first tests for sequence paste. (6200b9c)
- Each fix in the broken paste, category, keyboard and settings pass has a test that fails on the old code. (63f52a5)
- Added a Settings open timing test (1 cold and 12 warm opens split into build, front, layout and display, and each pane's first visit in fresh windows) and a dispatch-only CI job that times this branch against v2.4.3 on the same runner in alternating rounds (`settings_open_ab`, `settings_open_rounds`), with an optional `sample` profile (`settings_open_sample`). In that harness v2.4.3 aborts on the Security pane (a recursive lock in the sandbox preflight); this branch does not. (55eab0e, f1c3122, e9d20b2, d2061ef, 2095a2d, 9a8d80c, d728e1e, 6ece323)
- Added input latency measurements for arrow keys, search typing and Settings pane switches, a count of what one search keystroke re-renders, and counts of row body evaluations per cursor move. (9f55c7a, 484c322, d608abf)
- The UI harness times warm reopen, typing and Settings cycles on every CI run and samples the main thread only on request. It times each phase without the sampler attached, samples the arrow walk on macOS 26 and measures steady-state Shift moves. (523a719, 6dd2831, 5d89ec3, c36267b, b40dfeb, afa8643)
- The createdAt index check reads expression index columns as optional. (e0ba999)
- Added a feature inventory in docs with tests and CI results. (bf1782c)

## v2.4.3 - 2026-12-01 - Search finds app and file names, Settings without Advanced sections

- Search now finds what a card shows: free text also matches the source app name and bundle id (so "safari" or "studio code" finds clips from those apps, and an untitled card's visible name is searchable) and the file path of file clips. `app:` is still the exact app filter.
- A `#word` that is not a time window or a kind (for example "#4521" or "#todo") now matches clip text as well as source apps, so "#4521" finds "Invoice #4521". `-#word` excludes both.
- The same matching applies in category panes.
- Smart collections: searching inside a smart collection no longer drops matches older than the newest 300 members.
- A search no longer gets cancelled by every capture or OCR update while it runs; one rerun follows it, so results land during steady clipboard activity.
- The search help text now says words match the title, app name and file name.
- Settings > History: the history limit and the total clip limit now sit together in one Limits section that explains how they differ.
- Settings reorganized: 14 panes instead of 17, grouped as Clippy, Clipboard, Intelligence, and Privacy & Extensions. No setting is hidden in a collapsed "Advanced" group any more, including the AI provider's headers, request body and generation options.
- Settings: every option now lives in one place. Paste options and per-app paste behavior are in the new Paste pane, history limits, categories, smart collections and retention in the new History pane, text recognition in Capture, sensitive clip clearing in Privacy & Security, the MCP token next to the MCP server in Integrations, iCloud sync and every export in Backup & Data, the external editor in Editor, and the log level in About.
- Settings reopens on the right pane after the update even if it was last left on a pane that was merged away.

## v2.4.2 - 2026-11-30 - Search fixes, speed and Apple guidelines

- Fixed all compiler warnings on Xcode 27 and removed two unsynchronized globals.
- Clip context menu: reduced to three groups (frequent actions, a "More" submenu, Delete). AI, transform, translate, find similar, quick look and paste stack items moved into "More"; every action is still available.
- Footer key hints and the "selected" count badge no longer use Liquid Glass; the floating batch action bar keeps glass and now honors Reduce Transparency and Increase Contrast.
- Settings window no longer writes view state during a view update (removes the SwiftUI runtime warning seen on macOS 27).
- The window refresh query no longer sorts its id list on macOS 27.
- Alerts and confirmations: the Snippets and AI Actions alerts now have titles that say what happened (for example "Couldn't Import Actions"), the Settings import preview confirms with "Import" instead of "Apply", and clearing an AI provider API key asks first with a "Delete Key" button.
- Buttons and menu items now use the same title-style capitalization everywhere (for example "Rotate Token", "Save as New Clip", "Copy Diagnostics"), as Apple's guidelines ask.
- Settings window: the minimize and zoom buttons are dimmed, the title follows the visible pane, and Settings reopens on the pane you last viewed.
- Welcome walkthrough: Back no longer uses Command-Left Arrow, which macOS reserves for keyboard layout.
- Global hotkey recorder now also refuses Command-Comma, Command-Period, Option-Command-H, Option-Command-D, Control-Command-F and Shift-Command-Q.
- Menus: Find and Find and Replace use the ellipsis character, and there is now a standard Window menu (Minimize, Zoom, Bring All to Front).
- Clippy builds with Swift 6.3 or later; CI and releases now use Xcode 27 and Swift 6.4, and GRDB and Sparkle are updated to 7.12.1 and 2.10.1.
- Faster arrow keys in long lists: row menus are built only when they can open, content keys and the external editor lookup are computed faster, and rows that did not change are no longer redrawn on each press.
- Search fixes: a row no longer drops its hover buttons (Paste, Pin, Delete) when the list changes width, for example when search results make the scroll bar appear, so they stay clickable.
- Search results now stay in relevance order, with no date headers while a query is active, so the first row, the keyboard cursor and Return all agree on the best match.
- Searching inside a category pane now finds the same clips as searching History (text, title and recognized image text), scoped to that category.
- A clip id repeated in a capture or search window no longer crashes the app.
- Faster Up and Down Arrow in a long list: the kind of each row (text, code, JSON, and so on) is now remembered instead of being worked out again for every row on every keypress.
- Up and Down Arrow no longer regroup the list, rebuild category colors for every row, or reload the preview on each press: the date sections and card details are kept until the clips change, and the preview column reads images and link details off the main thread and reuses its work for the same clip.
- Less lag while searching: new captures and text recognition writes re-run an active search at most about twice a second instead of on every write, and a newly captured match still appears.
- Less lag in the panel: the list of visible clips is computed once per change instead of on every read during a redraw, and relative times ("2m ago") are no longer rebuilt for every row on every redraw. New PERFMEASURE test lines report search latency, keystroke latency, list filtering, pulse refilters, panel open, scroll and idle cost.

## v2.4.1 - 2026-11-05 - Native Mac density

- Density pass on the main panel (fixes the oversized look of 2.4.0): the default panel is 760x480 again instead of 920x560, and a saved size of exactly 920x560 (what 2.4.0 wrote) goes back to 760x480 once; any other size you chose is kept.
- Header is one 44 pt row: section title and count, a 26 pt search field instead of the 38 pt capsule, and 24 pt glass icon buttons. The footer is 28 pt with small key hints and the multi-select bar is slimmer.
- Clip rows are native size: comfortable rows are 42 pt with a 28 pt tile, compact rows are 28 pt, with 2 pt between rows, 8 pt list padding and 8 pt corners. Sidebar rows are 28 pt with 8 pt padding and the icon rail is 44 pt wide. The expanded sidebar now fits beside the detail pane at the default size. Row hover actions no longer reserve about 98 pt at the end of every row; they float over the row's trailing edge on hover and selection, so titles use the full row width (the list column is 310 pt at the default size).
- Detail pane is tighter: 260 pt wide by default, 12 pt padding, a 32 pt kind tile, caption metadata and regular-size Paste and Quick Look buttons. The command palette is smaller (480 pt wide) with regular-size text, and the empty states use the standard size.
- Settings, onboarding, editors and sheets at native size: Settings opens at 715x540 like System Settings, with 20 pt sidebar tiles, a 215 pt sidebar and compact rows; onboarding is a 600x460 window with a 48 pt hero symbol, a regular title and regular buttons; every large control size is gone, the clip editors, AI actions, assistant, 1Password, scripts, snippets, OCR, translate and paste stack views use default fonts, 12-16 pt padding and 10 pt corners, and sheets are smaller. The model browser opens at 880x520.

## v2.4.0 - 2026-11-05 - macOS 26 redesign and Swift 6.3

- About pane links ("Clippy on GitHub", "Report an issue") now use the Clippy accent color instead of system blue.
- Onboarding buttons now draw in the accent color when the window is active; snippets empty state text wraps inside the list column; the category icon picker uses the app accent for the selected symbol and has a single full-width search field.
- Panel redesign for macOS 26 Liquid Glass: the header is a floating glass strip with the section title, a large capsule search field and round glass icon buttons grouped together; the hairline rules and opaque bars are gone and the panel sits on a system material.
- Sidebar is a source-list column: larger rows with an SF Symbol per collection, counts trailing in secondary text, and a solid accent highlight on the selected row.
- Clip rows are rounded cards (12 pt) with a 38 pt colored kind or app tile, a medium-weight title over a caption line, and an accent wash on hover and selection.
- Detail pane is an inset rounded card with a large kind tile, headline title, a calm content well, a metadata grid, a prominent glass Paste button and a glass Quick Look button.
- Footer key hints are small glass capsules; the multi-select bar floats as a glass capsule.
- Command palette is a larger glass panel with a capsule search field, grouped results with tinted symbol tiles and an accent selection; empty and no-results states use the system unavailable-content layout.
- Settings window rebuilt to look like System Settings on macOS 26: the sidebar shows a colored rounded-square symbol tile for every pane with the system selection highlight and a search field on top, every pane is a grouped Form (rounded inset groups, section headers and footers, system toggles, pickers and steppers; no custom card borders), the pane title sits in the window toolbar, and Reset this pane, Export and Import sit in a final section at the end of each pane.
- Built with Swift 6.3; app state uses the Observation framework (`@Observable`) instead of Combine `ObservableObject`.
- Settings keyboard: the sidebar search field takes focus when Settings opens; Up/Down move between panes (or search hits while searching), Return opens the highlighted hit, Esc clears the search then closes the window, Cmd-1..9 jump to panes; focus returns to the search field after a pane opens.
- Clippy follows the system light or dark appearance by default; Clean Light and the other themes are still in Appearance settings.
- Clippy now backs up the clip database before applying a database upgrade, and logs how long the upgrade took. The backup appears in Settings under Backups.
- Pasting a clip logs a message when its formatting cannot be read and the clip is pasted as plain text.
- Live detail pane on by default: the preview column now shows next to the clip list from 760pt panel width, the default panel size is 920x560, and a one-time bump raises a saved smaller size to that on first run (a larger saved size is kept). When space is tight the sidebar collapses to its rail first. The pane has a header (40pt tile tinted with the clip's kind color, the title in 15pt semibold over up to two lines, and "App · time" below), the content in a rounded card that fills the available height (13pt text, monospaced code, link card, images on the checkerboard), a two-column metadata grid, and a bottom bar with an accent-filled Paste button and a bordered Quick Look button. Sensitive clips stay masked.
- Richer two-line rows by default: comfortable density is the default when none is stored, each row has a 32pt tile (source app icon with a kind badge, or a kind symbol on a tile tinted with that kind's own color; the tile fills with the kind color when the row is selected; images keep a 32pt thumbnail) and a second line of source app, time and kind. Kinds come from the same classifier as the detail pane, so code shows a code tile and "Code" (also JSON and markdown as Rich text, email and links), and plain text has its own blue instead of gray. Page Up/Down uses the real row height.
- One merged header: the 36pt title row and the separate search bar are now a single 44pt row with the section title and count, a large search field and the sidebar, pin, more and close buttons. Filter chips and search notices appear below it only when needed.
- Welcome tour rebuilt as a full-window hero per step: a large animated symbol, a large title and body text, progress dots, a prominent glass Continue button and glass Back, Skip and Grant buttons. The animation stops under Reduce Motion.
- Clip editor: title, tool row and Save bar float on glass over a calm window, the text or image sits in a rounded inset card, and Cancel and Save are glass buttons. The conflict banner, staged AI actions, AI instruction sheet and compare sheet use the same rounded cards and grouped forms.
- Category sheet and icon picker are grouped forms with a segmented Symbols, Emoji and Apps picker, a checkmark on the chosen color, and glass Cancel and Create buttons.
- Scripts, Snippets, Suggestions, Paste Stack, 1Password, AI Actions and the Assistant share one pane look: a large header with a capsule glass search field, rounded rows with a colored kind tile and two lines of text, and glass action buttons. The AI action editor and AI action sheet follow it.
- Empty, error and no-results states in these panes, the lock screen and the 1Password recovery states use the system unavailable-content layout with a symbol, a title, a description and a glass action. The lock screen pulses its padlock while it waits for Touch ID.
- Settings no longer shows New badges.
- One accent everywhere: switches, links, pickers and buttons in Settings, onboarding, editors, sheets and every pane use the theme accent instead of system blue.
- Panel header buttons are neutral glass circles; only the pin button takes the accent while the panel is pinned. In the detail pane only Paste is prominent and Quick Look is a plain glass button.
- Settings: Reset this pane, Export and Import moved from a bottom bar into a last section of each pane, so they no longer cover the last rows.
- Welcome tour: Continue and Get started are the accent-colored primary button.
- Empty states: titles are primary text over a secondary description, the Snippets list shows its full empty state in a short window, the detail pane is hidden while the clip list is empty, and a failed search shows the Search failed state.

## v2.3.0 - 2026-11-03 - UI and UX overhaul

Built and tested on macOS in CI ([run 41638763966](https://github.com/w159/clippy/actions/runs/41638763966), commit `1fc24b6`): `swift build`, 1388 XCTests (9 skipped, 0 failures; the suite ran 1233 tests before this branch), a UI harness that drives the real panel with synthetic key and mouse events and reads the rendered window with Vision OCR, an app-bundle build with a launch smoke test, and screenshots of every Settings pane, every panel pane, the clip editor, every sheet, the palette, onboarding and the real first launch in light and dark (`clippy-screenshots` and `clippy-contact-sheet.png` artifacts of that run).

### Search

Search was broken in six ways. The first CI run on the old code with the new tests ([run 41150351429](https://github.com/w159/clippy/actions/runs/41150351429)) failed 11 tests, and the harness reproduced the symptoms in the real panel.

- History hid every clip filed in a category, also while searching, so a filed clip could not be found from History. While a query is active History now lists every match, filed or not.
- Full-text search matched word prefixes only: "hub" missed github and "UserName" missed getUserName, while the category pane and the highlight used substring matching, so results differed by pane. Fragments inside words now match everywhere (text, title and OCR text). Results are word-start matches first, then fragments, newest first within each tier, grouped by day so the keyboard order equals the visual order.
- A query of only punctuation ("@", "$", "!!!") built no full-text pattern and returned every clip; "c++" became every word starting with c. Words with punctuation are now matched as literal text.
- When new results arrived the cursor stayed on the previously selected clip while the list scrolled to the top, so Return pasted a clip off screen. New results select the top match until the user moves the cursor.
- Return pressed within the 180 ms search debounce pasted the previous query's top clip. Return now runs the search at once and pastes the top match of what was typed.
- Typing while the list had focus moved focus to the search field, which selected its text, so the next key replaced the first ("deck" became "eck"). Characters typed from the list now go through the search field's own editor and every character is kept.
- Also: clearing the query left semantic match badges from the old search; a failed search empties the list instead of keeping stale results; the History and category badges count what their panes show while searching (a category no longer reads "1" beside an empty result).

### Found on the macOS screenshots

- The default theme follows macOS: Clean Light in light mode, GitHub Dark in dark mode (new `Automatic` preset). Before, dark mode kept the light palette and the filter chip labels and the search prompt were unreadable. Explicit theme choices are kept.
- Filter chips, toast text and the search prompt use explicit token colors.
- On the real first launch the onboarding glass card sat below an empty titlebar strip with the window buttons floating over the desktop. The card now fills the window, as the panel does; Skip for now (also Escape) closes it.
- Menus drawn with the borderless menu styles were tinted with the accent by AppKit, which also dropped their custom backgrounds: the Date, App and Category filters showed as gold text beside capsule chips, and the "More" glyphs turned gold beside neutral icons. Menus now draw their labels as written (`chromeMenuStyle()`), so every filter is a chip and every overflow glyph matches the icons beside it.
- Row and card actions are neutral until hovered (`RowActionButton`); the trash can turns red only while it is hovered, not on every selected row. The colored kind bar at the left edge of each row is gone; the kind icon already says it, and the selection outline is a 1 pt accent stroke.
- White text on the gold accent measured about 2.2:1. Accent buttons (Clear Search, Continue, Back Up Now, Run, Select and the AI and 1Password actions) now use `AccentButtonStyle`, which picks a black or white label by WCAG contrast for every theme and custom accent (at least 4.5:1, tested for every preset and accent theme) and stays filled when the window is inactive, so Continue no longer reads as disabled on first launch.
- Onboarding: the welcome step introduces the app (what it finds, keeps and pastes) under a hero icon. The footer has one filled action: Skip for now is a text button and the welcome step drops Skip this step, which meant the same as Continue. Step names no longer wrap.
- Settings: the New pill on a pane clears once that pane has been opened. The search field's App chip uses a window symbol, and the sidebar divider uses the system separator color.

### Every screen, reviewed on macOS

The CI harness now renders every Settings pane, every panel pane (Assistant, AI Actions, 1Password, Paste Stack, Scripts, Snippets), the clip editor, the category, smart collection, snippet and AI action sheets, the command palette and the AI actions manager, in light and dark. Two reviews of those screenshots ([run 41561854977](https://github.com/w159/clippy/actions/runs/41561854977) and [run 41565269109](https://github.com/w159/clippy/actions/runs/41565269109)) found the defects fixed here. The clip editor shot uses an injected in-memory store; the harness no longer touches the on-disk history.

- Settings tinted the whole window with the gold accent, so text buttons and links (About links, Copy diagnostics, Test connection, Export, Import, Reveal in Finder, Clear cache, Refresh) read at about 2:1 on the light surface. The window now uses `accentInk`, a darker accent that meets 4.5:1 on every surface for every preset and accent theme (tested). Toggles and sliders keep the bright accent so they match the panel and sheets.
- Segmented pickers drew white on gold. They are now drawn from tokens (`ClippySegmentedPicker`) with a contrast-picked label, and no segment truncates ("Accurate" in OCR read "Acc...").
- Sheets and editors used system blue for primary buttons, toggles, segmented controls and sliders. Save, Create and the other default actions use the accent button style; the controls use the accent.
- The Settings sidebar showed the selected pane in system blue. Selection is a token fill, with the selected state exposed to VoiceOver and arrow keys still moving between panes.
- Smart collection sheet: the title and labels were clipped and the kind checkboxes truncated ("T...", "Im..."). The kinds wrap in a flow layout.
- Clip editor: the line-number gutter rule ran the full window height, through the title field and footer.
- Snippets panel: footer buttons truncated and the search field sat on the window edge. Import and export are one menu.
- Assistant with AI off showed the header, a provider banner, the AI-off message and an active composer at once. It now shows one empty state with Open Settings. The Scripts panel empty state had near-white text on white.
- AI Actions: every built-in offered Restore, including unmodified ones. Restore appears only on a changed action (`AIAction.isModifiedFromDefault`, tested). A new action no longer shows "The prompt template is empty" in red before any input.
- Settings no longer opens a pane with its first text field focused and selected.
- Capture: "Store file contents up to" showed no value when the stored size was not a menu option; 50 MB is an option and the picker always shows the value. Preview cache reads "0 bytes", not "Zero KB". Snippets: "Granted" no longer truncates. Scripts settings showed its empty state twice.
- Paste stack export and clear look disabled while the stack is empty, and 1Password's add button is disabled while the CLI is missing or signed out, so no control looks usable when it does nothing. Icon buttons dim whenever they are disabled.
- AI provider "Open provider docs" used the system link blue; it uses the accent text color.
- Settings rows forced the plain switch style, so their toggles kept the dark `accentInk` tint and looked brown in light mode while every other toggle was gold. Rows now apply the accent toggle style before the switch style.

### Design system

- One corner-radius system: `ClippyRadius` roles `panel` 16, `card` 12, `control` 8, `inset` 6 (`UI/DesignSystem/ClippyTokens.swift`). The panel glass was drawn at 24 and clipped at 12; both now use `panel`. No `cornerRadius:` literal is left outside the design gallery.
- Motion goes through `ClippyMotion` tokens and respects Reduce Motion in the search bar, settings rows, sidebar split, panes and reorder.
- Hard-coded `Color.orange`, `.red` and `Color.accentColor` replaced with semantic tokens (warning, danger, accent) in the search notice, category editor, audit log, smart collection editor and Scripts list.
- Onboarding and the paste-stack HUD now get the design-system environment, so they follow the user's theme instead of the default palette.
- The command palette scrim uses the elevation shadow color, so it dims in dark themes instead of lightening them. The collapsed category rail uses the same panel transparency as the expanded sidebar.
- New `CopyFormat.counted` helper; counts read "1 clip" and "2 clips" across Scripts, snippets, paste stack, OCR, preview, retention, archive import and export, and the audit log.

### Behavior

- Deleting a clip that fits the undo buffer happens at once with an Undo toast (Cmd+Z); only clips too large to keep for Undo still ask first, and the alert says why.
- The palette's Delete command acts on the whole multi-selection, as Cmd+Delete does, and is titled "Delete N Clips".
- Saving an assistant reply, a translation or a new 1Password secret reports failure instead of claiming success. 1Password create failures show a banner with Try Again.
- Settings: Rotate token in Security now goes through the MCP server controller, so the server restarts and installed clients get the new token (it used to change only the Keychain value). Both rotate buttons report the real outcome.
- Settings: About's Check for Updates button calls the Sparkle updater directly; the old main-menu lookup never found the item, so the button never appeared.
- Settings: deleting a backup asks first.
- Paste warnings about Accessibility access carry an "Open Privacy Settings" button; "AI isn't set up yet" carries "Open Settings", and the AI submenu offers the same instead of a dead-end text row. "Generate Titles" is hidden while AI is off.
- A search or history error with an empty list shows one error state, not a banner and an error state for the same error.
- The copy-only setting is renamed "Double-click and Return copy without pasting", which is what it governs; a single click only selects. Typing in Suggestions searches History. The VoiceOver default action on a row pastes it. A history update that leaves the visible window unchanged no longer re-runs the search.
- A clip whose image text recognition failed keeps that marker until the user clears it, instead of being retried on every launch.

### Performance

Measured on macOS CI (GitHub Actions macOS runner, best of 5) before this round (run 41598348619, commit c912b19) and after it (run 41609295874, commit 0e6dc8d); 1373 tests pass.

| Path | Before | After |
|---|---|---|
| Word search, 50k rich-text clips ('invoice') | 244.2 ms | 10.4 ms |
| No-match search, 50k rich-text clips (full scan) | 67.6 ms | 32.4 ms |
| Word search, 10k rich-text clips | 43.5 ms | 6.2 ms |
| Two-word search, 10k rich-text clips | 46.9 ms | 9.2 ms |
| Fragment search 'nvoic', 10k clips | 7.2 ms | 3.9 ms |
| Filter app:xcode / kind #image | 5.9 / 6.6 ms | 2.6 / 2.8 ms |
| Panel list fetch | 33.7 ms | 4.6 ms |
| Panel window cold load, 50k clips | 35.4 ms | 13.7 ms |
| Panel update after one edit (3000 filed rich clips) | 19.3 ms | 9.1 ms |
| Memory held by the panel window (3000 filed rich clips) | 34.4 MB | 0.0 MB |
| Launch (open and migrate, 50k clips) | 5.1 ms | 5.2 ms |
| Capture a new clip at 50k | 2.5 ms | 2.0 ms |

- Lists, search and the panel load rows without the RTF and HTML data; it loads when a clip is copied, pasted, edited or undone.
- Word search walks the date index and stops at the page size instead of fetching and sorting every match.
- Light rows decode by column position instead of Codable (300 rows: 5.9 ms to 2.0 ms in the same run).
- The panel's change stamps use the date index directly.
- The panel's reload after a restore (a fresh window load of 3,300 clips) takes 63 ms on CI (run 41613764477); the 104 to 107 ms figure printed by the window pulse test is the old SELECT * query kept there as the before side.
- Every write to `clips` (each capture, OCR result or rename) re-ran the panel's observation, which decoded every categorized clip, RTF and HTML blobs included. `ClipWindowLoader` now reads the window's (id, version) stamps and decodes only new or changed rows. With 3,000 filed rich-text clips, one edit costs 1 decoded row instead of 3,000: 33.13 ms instead of 161.18 ms per pulse on the CI Mac (best of 5, `ClipWindowLoaderTests.testOneEditCostsOneRowNotTheWholeWindow`).
- Versions live in a `clip_version` table bumped by a trigger on every update from any writer, the MCP server included. The first version of this kept the counter on `clips` itself; a trigger that updates `clips` from inside an update on `clips` re-ran the FTS5 sync triggers in an undefined order and corrupted the search index (SQLite error 11 on every edit, caught by CI). `testEditsKeepTheSearchIndexIntact` runs SQLite's integrity checks after title, OCR and raw SQL edits. A backup restore drops the loader's cache.
- Migration `v14-blobs-last` rebuilds `clips` once so `contentRTF` and `contentHTML` are the last two columns. SQLite keeps a row's large values in overflow pages after the columns in front of them, so with the blobs early every read of `createdAt`, `userTitle` or `ocrText` walked the rich-text pages. In a Python repro of the schema with 50k rich rows a no-match search scan read 145 MB before and 27.5 MB after (54-60 ms to 27 ms), and the window loader's fresh-row fetch 53 MB before and 12 MB after. Rows, ids, categories, versions, indexes, triggers, foreign keys and the search index are kept (`BlobsLastMigrationTests`). The rebuild took 3.9 s for 50k rich-text clips on CI.

### Copy and accessibility

- Batch bar: "Paste in Order", "Paste as One", "Generate Titles", "Delete"; the multi-select context menu uses the same words.
- Editor conflict actions name their outcome: "Use Stored" / "Keep Mine" (was "Reload", which silently discarded edits).
- Script Run confirmations are no longer styled as destructive.
- Title Case for buttons, menus and palette commands; "Try Again" everywhere instead of a mix with "Retry"; real ellipsis characters instead of three dots.
- Row hover buttons, row and card overflow menus, and Scripts icon buttons have accessibility labels. The category section "+" button has a 20 pt hit target, and category counts keep their contrast-adjusted color.
- README shortcut table and requirements corrected (macOS 26, Swift 6.2; Cmd+2...9 select categories).

### Errors, empty states and keyboard (final round)

- Errors are no longer silent. A failed store write (pin, delete, rename, category change) shows "Couldn't save that change. Try again." Smart search read failures show "Search failed" with a retry button instead of "No clips match". A failed Translate replace shows an error and keeps the sheet open. Smart collection load failures appear in the sidebar and in Settings instead of an empty list. Undo reports the categories it could not restore.
- Empty states say what to do next: Add Snippet, New Script, Refresh model catalog, and Try Again in Suggestions. Each route has its own copy. Link previews show loading and unavailable rows. Describe Image and CLI install failures name the specific cause.
- Keyboard: Shift-F10 or the Menu key opens the clip actions palette; Cmd-R renames; Shift-Cmd-C copies as plain text; Shift-Cmd-R reveals a sensitive clip; Cmd-Return toggles a row in a multi-selection; Tab and Shift-Tab move between sidebar, search and list; list focus returns after the preview closes; Return in the sidebar moves focus to the list; keys no longer leak into the list while a title is being renamed.
- Accessibility: the Clear search button is labeled; panel, script and 1Password borders use contrast-checked strokes (3:1, and 4.5:1 under Increase Contrast); decorative icons are hidden from VoiceOver; sidebar rows have a VoiceOver activate action; Reduce Motion uses fades consistently.
- Tests: AccessibilityContractTests, StoreErrorSurfacingTests, a panel keyboard journey, and empty and error state screenshots in the UI harness.
- Settings keyboard shortcuts (pane shortcuts, search by keyboard, Esc to close) were held back: the harness test failed on the macOS runner, so they are not in this release.

## v2.2.0 - 2026-09-30 - AI providers rebuilt

### Fixed

AI provider diagnosis (`docs/ai/diagnosis.md`), 17 causes:

1. Model and base URL were shared by all providers; each provider instance now has its own configuration.
2. Ollama's default model (`llama3.1`) was not installed and nothing listed installed models; models are now discovered from the server.
3. Thinking models returned empty output; reasoning is parsed, and hitting the token cap while thinking gives a clear error.
4. OpenAI `max_tokens` and non-default `temperature` were rejected by newer models; `max_completion_tokens` and temperature rules now follow the model, with a self-correcting retry.
5. `/v1` and other path segments were duplicated in base URLs; URLs are normalized per provider family.
6. Azure had one hardcoded route; classic deployments and v1 routes are both supported (Entra sign-in is not; use an API key).
7. Ollama Cloud, API keys and custom headers were unsupported; Ollama Cloud with a key works.
8. The privacy gate trusted the provider kind; it now checks the resolved host.
9. App Transport Security: plain-HTTP qualified hostnames (LAN IPs, `.local` names) were blocked in the packaged app. `scripts/make-app.sh` now sets `NSAllowsLocalNetworking` (narrow; internet hosts still need https; `NSAllowsArbitraryLoads` is not set). Checked: the built `Info.plist` contains the key. Not checked: a request to a non-loopback host from the built app.
10. Timeouts killed slow local models; first-token, idle and overall timeouts are now separate and configurable.
11. Errors were weak or misleading; failures are structured with remediation, and an interrupted reply is marked in the transcript.
12. Headers and generation parameters could not be customized; they can now, per provider.
13. Providers were a hardcoded five-case enum; they now come from a data-driven catalog.
14. There was no model discovery or picker; there is now a model browser.
15. The tool/agent path repeated the same problems; it now uses the same resolved provider and transport.
16. A denied Keychain read looked like a missing key (ad-hoc signed builds); it now has its own state and message.
17. Two divergent copies of the provider code; the legacy adapter and provider kind were removed.

Also fixed: Settings Reset and Import left the provider list stale until restart; the store now reloads from preferences.

- **Thinking models no longer return reasoning or empty titles.** Verified live on `glm-5.3-flash:cloud` through the local Ollama daemon: it ignores `think:false` and writes its reasoning into the reply, and with no `think` flag and a small budget it returns an empty reply. Quick Ollama actions now check the model's `/api/show` capabilities; thinking-capable models get `think:"low"` and a budget of at least 1024 tokens (retry ladder `low`, `false`, `true` with a larger budget, remembered per model). Only `message.content` is ever used as the answer. A title longer than 12 words or with several sentences is rejected and logged instead of saved, in both the single and bulk title paths. Live result after the fix: title "Pangram sentences about foxes and jugs", streamed reply "pong", connection test OK in about 1.3 s.
- **Model latency column measures real streaming.** The latency probe uses the normal chat stream; quick Ollama replies are held back while a leaked reasoning reply may still be discarded.

### Added

- Data-driven provider catalog of 25 providers.
- Multiple configured instances per provider.
- Per-provider custom headers, extra body JSON, generation parameters and timeouts.
- Model browser window with a sortable, filterable table and measured latency.
- Connection test with remediation hints.

### Verification

Covered by unit tests, mock servers and the local Ollama daemon. Authenticated hosted providers (OpenAI, Anthropic, Azure, OpenRouter and
the others) were NOT exercised with real credentials. Native Gemini supports text and streaming only (no tools). Bedrock and Vertex are deferred
(`docs/ai/providers-local-complex.md`). GitHub Models is retired upstream and hidden.

## v2.1.0 - 2026-09-30 - Design pass from Mobbin references

### Changed

- **Settings window resizes and no longer clips** (720x480 minimum, 1000x700 default, frame autosave bumped to `ClippySettingsWindow.v2`). Sidebar rows are compact so every pane is reachable; the pane title moved into the title bar; Reset/Export/Import are small neutral buttons; the Scripts pane fills the whole detail area; the script toolbar collapses in three tiers (labelled, icon-only, name on its own row) instead of clipping; the text-editor toolbar collapses into a More menu; AI actions open in a resizable sheet instead of a fixed 320pt disclosure; the shortcut Reset button only appears once a chord differs from its default. `CLIPPY_SETTINGS_SIZE=WxH` with `--screenshot-settings` captures any pane at a given size (`CLIPPY_SETTINGS_SECTION` picks the pane).
  Verified: swift test 1131 passing; all 17 panes screenshotted at 720x480, first screen only (content below the fold, other window sizes and light themes not yet inspected).

- **Design pass from Mobbin references** (`docs/design/06-mobbin-references.md`). Command palette: Recent first, muted section headers, trailing context labels, keycaps, a live footer of key hints, Tab/Shift-Tab to jump sections. Settings: grouped sidebar with NEW badges, 600pt centered column. Onboarding: dimmed upcoming steps, live-status permission rows, "What you get" checklist, quiet "Continue without granting". Assistant: collapsible tool step cards, step checklist, inline numbered approval card instead of a modal. Secrets (AI key, MCP token, 1Password values): reveal eye inside the field plus a separate Copy button. Sidebar group headers show counts and an add button. Deleting clips shows an Undo action on the toast.
  Verified by 1131 passing tests; not yet seen in a running GUI.

## v2.0.0 - 2026-09-29 - Clippy 2: redesigned panel, smarter, and much more capable

Major release. A ground-up UI/UX redesign (new design tokens, glass panel, grid and cards, sidebar,
settings shell), a wave of new features (paste stack, transforms and snippets, Quick Look and smart
collections, App Intents / `clippy://` URL scheme / CLI, semantic search, auto-file, translate), OCR and editor
upgrades, compliance and retention controls, MCP hardening, and the app target now builds in Swift 6 language mode.

Upgrade notes: existing installs update in-app through Sparkle and keep their history. Web search for the AI agent
is now off by default (opt in under Settings > AI). The old `clipColumns` setting migrates to the new grid
column mode. The redesigned UI, Accessibility capture, hotkeys, and Shortcuts registration have been verified
by automated tests and a launch smoke only; report anything that looks off.


### Added

- **Smart Suggestions: Clippy ranks your history by what you are doing right now.**
  When you open the panel, Clippy reads the app you were just using (name, window
  title, and the text around your cursor) through Accessibility and shows the most
  relevant clips in a new Suggestions pane, each with a plain-English reason
  ("Similar to what you're writing", "Shares words: lisbon, flight", "Copied from
  Mail"). Everything runs on this Mac: Apple's on-device NaturalLanguage sentence
  embeddings plus keyword overlap, recency, source-app affinity, and clip-kind fit
  (links and images are favored when you are writing a message). Nothing is sent
  anywhere, screen text is held in memory only and dropped when the panel closes,
  password fields and Ignored Apps are never read, and the feature is off by
  default. Press 1-9 in the pane to paste the Nth suggestion. Right-click any
  clip and choose **Find Similar Clips** to rank the history against that clip.
  Settings has a new **Intelligence** tab: master toggle, use of focused-field text
  (off = app name and window title only), how many suggestions to show, open the
  pane automatically, Accessibility status with a Grant Access button, and Clear
  suggestion cache. `Intelligence/*.swift`, `UI/SuggestionsPaneView.swift`,
  `UI/ClipStore.swift`, `UI/ClipListView.swift`, `UI/CategorySidePane.swift`,
  `Panel/PanelController.swift`, `Support/AppSettings.swift`, `UI/SettingsView.swift`.
  Ranking is covered by `Tests/ClippyTests/SuggestionEngineTests.swift`, including a
  real-embedder regression test: an earlier min-max scaling of the cosine let an
  unrelated shell command outrank a relevant link, so the score now uses absolute
  thresholds calibrated on sample data (a heuristic; see ROADMAP INT-03).
  The in-app behavior (Accessibility capture in a real app, the pane's visuals) has not
  been exercised end to end yet (ROADMAP INT-01).

### Changed

- **MCP hardened its interim SQLite guardrails while the app is still not the sole
  writer (ROADMAP ARCH-04).** This does not make the app the single writer; XPC or
  Unix-socket routing is still the open item. `openDatabase` no longer changes
  `journal_mode` (the app owns WAL setup) and now refuses to run against a database
  file that is missing or has an incompatible schema (`requireAppSchema` checks
  required tables/columns) instead of creating or migrating one, so a stale or
  pre-launch database fails closed rather than silently diverging from the app's
  migrator. Every `writesDatabase: true` tool (7 of the 22: `clippy_create_clip`,
  `clippy_update_clip`, `clippy_delete_clips`, `clippy_create_category`,
  `clippy_update_category`, `clippy_delete_category`, `clippy_assign_clips`) now runs
  inside `BEGIN IMMEDIATE` / `COMMIT`, with `ROLLBACK` on any thrown error, dispatched
  centrally by tool name rather than per-handler. `PRAGMA busy_timeout = 5000` (added
  previously) still applies so a short app write can finish before MCP's
  `BEGIN IMMEDIATE` proceeds instead of failing immediately with `SQLITE_BUSY`.
  `integrations/clippy-mcp/src/db.ts` (`openDatabase`, `requireAppSchema`,
  `inWriteTransaction`), `integrations/clippy-mcp/src/index.ts` (dispatch). Verified:
  `npm test` (WAL-contention wait, no-create/no-migration, and rollback checks),
  `npm run typecheck`, and the 22-tool vendored-bundle parity check all pass.

### Added

- **UI/UX redesign.** Updated the shared design tokens and glass components, panel shell, grid/cards, sidebar, settings shell, and Assistant, Scripts, and 1Password views, following the proposals in `docs/design/`. GUI visuals were not exercised in a running GUI.
- **Wave 4 features.** Added the paste stack, transforms and snippets, preview column/Quick Look and smart collections; App Intents, URL scheme and CLI; and semantic search, auto-file and translation.
- **Editors, search, keyboard, compliance and data layer.** Includes editor improvements, search and keyboard interaction updates, compliance/retention work, and data-layer fixes.

### Changed

- **OCR first-use and activity feedback.** Vision warm-up addresses the cold first request; extraction now exposes in-flight activity and avoids duplicate OCR results. (See v1.10.1 below for implementation detail.)
- **MCP writes remain guarded.** In addition to the interim protections above, MCP uses `BEGIN IMMEDIATE` and a 5-second busy timeout, and does not run database migrations. The app is still not the single writer (ARCH-04).
- **Swift concurrency mode.** The `Clippy` target is in Swift 6 language mode; `ClippyCLICore`, `clippy-cli`, and `ClippyTests` remain in Swift 5 mode (ARCH-02).

### Verification and limitations

- `swift test`: 1111 tests, 1 skipped (opt-in Vision test), 0 failures.
- **Not exercised in a running GUI:** GUI visuals, Accessibility capture, hotkeys, Shortcuts/App Intents registration, and Spotlight donation. Mobbin MCP was unavailable (401 OAuth); the redesign is based on web research. `docs/design/05-reference-gaps.md` lists what to pull from Mobbin later.

## v1.10.1 - 2026-09-29 - Extract Text no longer looks hung

### Docs

- **ROADMAP rebuilt from a full 2026-09-29 audit.** It combines a live build walkthrough
  (72 screenshots in `.atlas/evidence/2026-09-29-ui-audit/`), per-area code audits, and
  201 claims checked against the code (31 refuted and listed so they are not
  re-reported). The result is 188 gap items across 17 areas, each with evidence and a
  fix direction, plus a phased delivery plan starting with data-loss and compliance
  items.

### Fixed

- **Extract Text no longer looks hung on the first use after the models go
  cold.** The first Vision text-recognition request after the OS has evicted
  its loaded models (observed once at ~14 minutes) pays a one-time
  system-level model load (measured ~24s on current macOS; not paid on every
  launch) while every later request takes
  ~0.03s, and nothing on screen indicated work was happening - so the first
  Extract Text appeared dead and users clicked twice. Two fixes:
  `OCRService.warmUp()` now runs one throwaway recognition on a tiny
  in-memory image on a utility queue at launch and on every panel show (the
  user's "about to interact" signal; concurrent calls collapse into the
  in-flight one) and logs its duration; and the in-flight clip now shows a
  real activity indicator - Extract Text state moved to
  `ClipStore.ocrInFlightClipIDs` (survives the panel being rebuilt, doubles
  as a double-run guard so a second click can't insert a duplicate "Clippy
  OCR" row) driving an "Extracting Text…" spinner scrim over the card's
  image preview, with a matching VoiceOver accessibility value. The OCR
  pasteboard write is now suppressed from re-capture (`ignoreNextChange`,
  same as paste) so it no longer adds a duplicate "Clippy" text row.
  OCR start/finish (elapsed seconds, result kind) and the Extract Text request
  are logged at info level in the storage category.
  `Support/OCRService.swift`, `AppDelegate.swift`, `Panel/PanelController.swift`,
  `UI/ClipCardView.swift`, `UI/ClipListView.swift`, `UI/ClipStore.swift`.

## v1.10.0 - 2026-09-28 - Real previews and OCR for image file clips

### Added

- **File clips that are actually images now get a real preview and Extract
  Text.** Some capture flows (Finder, Preview, screenshot tools) put a file
  URL on the pasteboard alongside the image bytes, so Clippy captured them as
  a plain file clip with no preview and no OCR. `ClipboardMonitor` now checks
  whether a captured file's extension is a decodable image
  (`ClipboardMonitor.isImageFile`) and, if so, has `MediaStore` generate a
  thumbnail and pixel dimensions for it via ImageIO
  (`imageThumbnail(forFileAt:hash:)`), without changing `contentKind` away
  from `.file` so paste/move/reveal-in-Finder behavior is unaffected. A new
  `Clip.isImageLike` (real image clips, or file clips carrying a
  `thumbFilename`) drives both `ClipCardView`'s preview and the Extract Text
  menu item in `ClipListView`. `Sources/Clippy/Capture/ClipboardMonitor.swift`,
  `Sources/Clippy/Storage/MediaStore.swift`, `Sources/Clippy/Storage/ClipKind.swift`,
  `Sources/Clippy/UI/ClipStore.swift`, `Sources/Clippy/UI/ClipCardView.swift`,
  `Sources/Clippy/UI/ClipListView.swift`.

## v1.9.0 - 2026-09-16 - Apple Intelligence, and an MCP server that actually works

Full analysis, with evidence: docs/audits/2026-09-16-clippy-ai-mcp-uiux-analysis.md

### Fixed

- **Five of the eight MCP tools never reached the model.** `clippy_search`,
  `clippy_list_recent`, `clippy_get`, `clippy_delete`, and `clippy_set_category` had
  their schemas serialized with `zodToJsonSchema(..., { target: "openApi3" })`, which
  emits the draft-04 boolean form `"exclusiveMinimum": true` for
  `z.number().int().positive()`. MCP clients validate against draft-07+, where the
  keyword must be numeric, and drop a failing tool from the tool list **with no error**
  - so the server looked healthy while search, read, and delete simply did not exist.
  Only the three tools with no numeric parameter survived. Target is now `jsonSchema7`,
  and `test/smoke.mjs` walks every advertised schema and fails the build on a
  non-numeric `exclusiveMinimum`/`exclusiveMaximum`. `integrations/clippy-mcp/src/index.ts`.

- **Writes made over MCP were invisible to the running app.** GRDB's `ValueObservation`
  does not detect commits from another connection, and `scripts.json` / `ai-actions.json`
  are held in memory by the app, so an external write was not merely unseen - the next
  in-app save overwrote it. `Storage/ExternalChangeWatcher.swift` polls SQLite's
  `data_version` (unchanged for the reading connection's own commits, so Clippy's own
  captures never trip it) and the two files' modification dates, then calls
  `Database.notifyChanges(in: .fullDatabase)`. Changes now appear within about two
  seconds. `Storage/ClipDatabase.swift`, `Support/JSONFileStore.swift`.

- **Copying a folder in Finder failed every time, silently.**
  `ClipboardMonitor.captureFileIfPresent` filtered candidates on
  `attributesOfItem[.size] > 0`, which is non-zero for a directory, then handed them to
  `MediaStore.storeFile`, where `Data(contentsOf:)` throws EISDIR. No clip, no capture
  sound, nothing surfaced: **1273 of the 1313 lines in the user's log were this one
  error**, from 2026-07-12 to 2026-09-02. `ClipboardMonitor.classify` now checks
  `isDirectoryKey` and keeps folders as a path reference, and skips iCloud items whose
  bytes are not downloaded instead of failing on them. A copy where every item fails now
  logs one summary line. `Capture/ClipboardMonitor.swift`,
  `Tests/ClippyTests/FileCaptureClassificationTests.swift`.

- **One unreadable iCloud archive disabled sync permanently.** `sync()` ran
  `pullIfPresent` and the export inside a single `do`, so a parse failure on the remote
  file skipped the export - which meant the bad file was never replaced and every later
  sync hit the same error. Seen in the field 2026-06-17 to 06-23, from a build predating
  the TOML escaping fix. An unparseable archive is now quarantined (moved aside, not
  deleted) and the export proceeds. `Integrations/ICloudSyncService.swift`.

- **Fresh clips showed "in 0s"**, future tense, because
  `Date.RelativeFormatStyle(presentation: .numeric)` rounds a sub-second interval to zero
  and keeps the sign. Anything under a minute now reads "now", via a shared
  `Support/RelativeTime.swift` used by both the clip card and the scripts panel.

- `PRAGMA busy_timeout = 5000` on the MCP connection. Two writers share the file; without
  it a write landing while the app holds the lock fails immediately with `SQLITE_BUSY`.

### Added

- **Apple Intelligence as an AI provider**, on device, via Foundation Models
  (`AI/AppleIntelligenceProvider.swift`). No API key, no endpoint, and nothing copied
  leaves the Mac - which is what makes capture-time AI defensible where the clipboard
  carries client data. Gated on `SystemLanguageModel.default.availability`, with the
  reason surfaced in Settings when it is not ready. It is now the default provider.
  Tool calling is deliberately not implemented and the type says so: Foundation Models
  wants compile-time `@Generable` argument types while `AITool` carries a runtime JSON
  schema. Chat, AI actions, and auto-titling all work; the assistant cannot call Clippy's
  own tools while this provider is selected.

- **22 MCP tools** across clips, categories, scripts, and AI actions, replacing eight
  read-mostly ones. New: `clippy_update_clip`, `clippy_update_category`,
  `clippy_delete_category`, `clippy_assign_clips` and `clippy_delete_clips` (batched, up
  to 500 per call), `clippy_stats`, and full CRUD over scripts and AI actions - the two
  JSON stores the server previously could not see at all. Descriptions were rewritten to
  say when to reach for a tool and how tools compose, rather than describing table rows.
  The five old names remain as deprecated aliases on their original schemas.

- **`clip-automation` skill** in the Claude Code plugin, covering when to write a script
  versus an AI action and the rules for each.

- **CI workflow** (`.github/workflows/ci.yml`) running `swift build`, `swift test`, and
  the MCP typecheck and smoke test on every push, plus a check that the plugin's vendored
  server bundle is in sync with `src/`. Clippy cannot be built on a machine with only the
  Command Line Tools - SwiftUI's `@State` is an external macro whose plugin ships with
  Xcode - and until now the release workflow was the only thing that ran the tests.

### Security

- **Scripts created or edited over MCP land disabled.** Clippy executes scripts as the
  signed-in user, so a tool that could both write and enable one would be a path from any
  connected MCP client to arbitrary shell. `Script.isEnabled` defaults to true (existing
  scripts are unaffected) but is forced false for anything the MCP server writes, and
  `ScriptRunner.run` refuses a disabled script at the single chokepoint every caller
  funnels through. There is deliberately no MCP parameter to enable one; editing
  re-disables, because the approval was for the previous body. Settings gained an
  "Enabled" toggle and the panel greys out the run button.

- **Capture-time auto-titling now requires a local provider.** It fires on every copy, so
  with a hosted provider it would post every password and client record passing through
  the clipboard to a third party. `AppSettings.canAutoSuggestTitles` gates it on Apple
  Intelligence or Ollama, and Settings says so rather than leaving a toggle that is on
  and quietly does nothing.

- MCP search and list results return 300-character previews; full clip text requires
  `clippy_get_clip` on a named id.

- Every MCP call writes an audit line to stderr - timestamp, outcome, tool name, and
  argument key names, never values - which the app captures.

### Notes

- The MCP fix reaches the running server only after this build installs: the live server
  is the copy inside `Clippy.app/Contents/Resources/clippy-mcp/`, written by
  `scripts/make-app.sh`. MCP clients also negotiate their tool list at startup, so
  restart the client after updating.

## 2026-08-14 - Dropped copies from slow multi-flavor pasteboard writers

### Fixed
- Copies from apps that fill the pasteboard in stages are no longer dropped. An app
  bumps `changeCount` on `clearContents()` and writes the data up to a few hundred ms
  later; the poll retired the change on that first empty look, so the copy was lost for
  good - no clip, no mascot bounce, no capture sound. `tick()` now retires a change only
  once the pasteboard actually resolved, with a 2s grace so an unsupported flavor cannot
  spin the poll. Sources/Clippy/Capture/ClipboardMonitor.swift:90 (`tick`), :121 (`retire`),
  :135 (`captureCurrentPasteboard` now returns resolved/not-yet).
  - Deliberate skips (`org.nspasteboard.ConcealedType`, ignored source bundle IDs, images
    over the size cap) still retire immediately and are never re-read. Retrying one would
    re-examine it after the frontmost app changed, which is how a password copy would end
    up in history.
  - `ClipboardMonitor` takes an injectable `NSPasteboard` (defaults to `.general`) and
    `tick()` is internal, so the capture path is drivable headlessly.
    Tests/ClippyTests/ClipboardMonitorRaceTests.swift.
- Evidence, measured against a 300ms fill gap with the 600ms poll interval:
  before 5 of 6 copies dropped, after 0 of 6. A 1.2s gap is captured; a concealed-type
  write is still never captured. docs/evidence/capture-race-2026-08-14.md.

### Known, not fixed here
- `captureFileIfPresent` retires the change even when every file save throws, so a failed
  file copy is silent (no clip, no sound). Pre-existing.
- `skipNextChange` is consumed by whichever change the next tick observes. A user copy
  landing in the same poll window as Clippy's own paste-write is swallowed. Pre-existing.

## 2026-06-23 - UI-freeze fixes (capture/search off main thread), status-bar icon, AI Actions panel nav, duplicate-file cleanup

### Fixed
- Clipboard capture no longer blocks the UI: text/file/image DB writes moved off the
  main thread onto a serial `captureQueue` (DispatchQueue .userInitiated). Sources/Clippy/Capture/ClipboardMonitor.swift:29
  (queue declaration), :131/:218/:287 (async dispatch sites). Thread-safety holds:
  all four DB methods touch only the serial GRDB DatabaseQueue
  (Sources/Clippy/Storage/ClipDatabase.swift:122); @Published hops back to MainActor.
- FTS search no longer blocks the UI: `searchClips` now runs on a background queue with
  a monotonic `refilterToken` that discards stale results when the query changes mid-flight.
  Sources/Clippy/UI/ClipStore.swift:37 (token), :390-402 (background dispatch),
  :376 (MainActor.run hop). Closes the 2026-06-22 audit finding at
  docs/audits/2026-06-22-clippy-uiux-audit.md:56.
- Status bar icon no longer renders at half size: switched to a point-size symbol
  configuration so the paperclip fills the status-item cell. Sources/Clippy/Support/StatusBarIcon.swift:18.
  Addresses docs/audits/2026-06-22-clippy-uiux-audit.md:22 and :515.
- `swift test` no longer fails with duplicate `XCTestCase` redeclarations: removed three
  untracked iCloud-collision ` 2` files (Tests/ClippyTests/AppDefaultTests 2.swift,
  Tests/ClippyTests/ReorderIDsTests 2.swift, integrations/clippy-mcp/node_modules 2
  symlink). Tracked originals are unchanged.

### Added
- New `.aiActions` panel nav row, wired end-to-end: enum case
  (Sources/Clippy/UI/PanelSelection.swift:14), side-pane row
  (Sources/Clippy/UI/CategorySidePane.swift:258-270), main-pane render and empty-state
  (Sources/Clippy/UI/ClipListView.swift:119, :441, :1083).

### Note
- `swift test` under iCloud Drive fails codesign with "resource fork / Finder information
  detritus" until extended attributes are stripped. Run `xattr -cr .build` before invoking
  `swift test`. Recorded as a lesson; no docs/lessons/ folder exists yet.

### Verification
- `swift build` -> Build complete! (3.87s).
- `swift test` (after `xattr -cr .build`) -> Executed 301 tests, with 0 failures (exit 0),
  2026-06-23.

## 2026-06-16 - Overhaul wave (settings regression, themes, sounds, logging, drag/drop, AI, SwiftUI modernization)

### Fixed
- CRITICAL: settings and edits no longer silently do nothing. AppSettings
  declared its own `let objectWillChange = ObservableObjectPublisher()`, which
  suppressed Swift's auto-wiring of every `@Published` property to the publisher,
  so the 8 `@Published` settings (polling interval, MCP, font size, panel
  opacity, capture sound, keystroke threshold, 1Password clear delay, MCP port)
  mutated UserDefaults but never told any view to re-render. Removing the line
  restores live updates. Proven with a standalone Combine repro and a regression
  test (AppSettingsObservationTests) that exercises the real AppSettings.
- Drag-and-drop: category reorder no longer swallowed. Category rows stacked two
  `dropDestination(for: String.self)`; SwiftUI drops do not cascade, so
  `reorder:cat:` tokens were rejected. Collapsed to one routed drop destination
  (pure router with unit tests). Clip-card drags now use simultaneousGesture so
  the tap no longer claims the mouse-down before the drag can start.
- AI Assistant: the Azure `YOUR-RESOURCE` placeholder endpoint now yields a
  precise "not configured" message instead of an opaque DNS error. Audit found
  the network path was otherwise functional; the dominant "never worked" cause
  was the settings regression above (the enable toggle was a no-op). Anthropic
  default model refreshed to `claude-haiku-4-5`.

### Added
- Configurable log level (verbose/debug/info/warning/error) in Settings >
  General; ClippyLog gates both the os.Logger and file sinks on the threshold.
- Every Apple system sound is now selectable as the capture sound: the full
  CoreAudio SystemSounds tree (Finder, Dock, System UI, Siri, FaceTime,
  Telephony, Accessibility, Ink) enumerated from disk and grouped, plus the
  curated highlights (about 95 sounds, up from about 27).
- Theme per-token overrides: any color token can be tweaked on top of ANY preset
  (no longer gated behind the Custom preset), with per-row and global Reset.
  success/danger are now overridable. Nord polar-night values corrected to the
  canonical palette; Tokyo Night preset added (canonical hex).
- Theme-shaded, animated SF Symbols app-wide: hierarchical/palette rendering from
  ThemeTokens, with Reduce-Motion-gated effects on real state transitions
  (pin/copy/run completion, icon swaps, AI streaming, 1Password refresh).

### Changed
- SwiftUI SDK alignment (behavior-preserving): main-thread UI hops moved from
  DispatchQueue to structured concurrency (Task { @MainActor } / Task.sleep(for:));
  foregroundColor -> foregroundStyle; cornerRadius -> clipShape(.rect); user
  search -> localizedStandardContains; numeric Text via format API; AI actions
  empty state -> native ContentUnavailableView. Serial-queue locks, completion
  contracts, and real-time keystroke timing deliberately left as-is.

### Not yet done (tracked for a follow-up)
- Apple Intelligence (Foundation Models) and MLX on-device providers, plus the
  macOS 26 deployment-floor raise they require (coupled; the floor only pays off
  once those APIs are adopted, and there are no dead #available gates to remove).
- AppSettings/stores migration from ObservableObject to @Observable (internal;
  must rewire the Combine `$` projections first).

## 2026-06-16 - Deduplication wave + reliability fixes (PATHFINDER U1-U6 + F-trace)

### Fixed
- AI agent (Azure path): tool-result messages are now correctly shaped for the
  OpenAI-compatible API on the round-cap summary turn. Previously the non-agentic
  complete() sent the raw "__tool_result__:" sentinel string as a user message,
  which Azure would reject or misread. Regression test in WireMessagesTests.
- AI agent: tool-execution failures are now logged (ClippyLog) at both the
  streaming and non-streaming catch sites; the model-facing result is unchanged.
- MCP server restart no longer spuriously reports the port as in use; stop() now
  waits for the old process to exit (bounded 2s, off the main thread) before
  rebinding. Startup stderr is now captured even when /health answers quickly.
- MCP Node server no longer leaks HTTP sessions for dropped clients: an idle TTL
  reaper reclaims abandoned sessions while never reclaiming a session whose SSE
  stream is still open.
- Subprocess: fixed a latent data race on the stderr drain buffer in launch();
  the McpInstallService runCLI path no longer does sequential blocking pipe reads
  (removes a potential deadlock on chatty processes).

### Changed
- Internal deduplication pass (independently verified; test suite grew 192 -> 249):
  all process execution routes through one Subprocess runner (including ScriptRunner,
  which kept its timedOut/duration semantics); a generic JSONFileStore backs the
  Script and AI-action stores; a single pure reorderIDs drives category/clip drag
  ordering; an @AppDefault property wrapper replaces ~55 hand-written UserDefaults
  properties in AppSettings (keys and defaults unchanged); a StreamParser protocol
  shares the SSE framing across AI stream accumulators; hex-color parsing and the
  scripts pasteboard write are shared helpers. No user-facing behavior change.

## 2026-06-12 - Enterprise polish wave (branch feature/enterprise-polish)

### Fixed
- Status bar and Settings-header logo no longer renders with the top cut off. The lazy
  NSImage drawing handler ignored the destination rect, so on Retina backing stores the
  artwork filled only part of the buffer. Regression test renders the icon at 2x and
  asserts ink coverage in the top rows (StatusBarIconTests).
- Custom AI action set to "Copy to Clipboard" no longer silently overwrites the source
  clip; each output disposition now maps to its own proposal kind with regression tests.
- 1Password: copying a concealed field with no stored value is no longer a silent no-op
  (button disabled with an explanatory tooltip).
- Settings window is resizable (min 780x580); stale "Planned" MCP badge and leftover
  scaffolding captions removed.

### Added
- Scripts in the main panel: new "Scripts" sidebar section listing all saved scripts with
  run, live status, stdout/stderr/exit/duration output, copy output, and save-output-as-clip.
  Settings management screen unchanged.
- OCR for image clips: "Extract Text" context-menu action (Apple Vision, accurate mode,
  automatic language detection). Recognized text is copied to the clipboard and saved as a
  new clip labeled "Clippy OCR"; success/empty/failure surfaced via a status banner.
- 1Password deep field access: full item detail (sections in vault order, custom labels,
  multiple concealed fields, usernames, URLs), per-field reveal toggle and copy, TOTP
  fetched on demand, concealed-type pasteboard marker on every secret copy, optional
  clipboard auto-clear (default on, 90s, changeCount-guarded), op resolved via PATH.
- AI actions engine: user-definable actions (name, icon, prompt template with {clip} and
  {instruction}, temperature, max tokens, output disposition), seeded editable built-ins,
  managed in Settings > AI; AI submenu on text clips runs any action with diff-style
  approval where applicable.
- AI Assistant pane: chat surface in the sidebar driving an agentic tool-use loop
  (OpenAI, Anthropic, Ollama, Azure) with tools: search_clips, create_clip, list_scripts,
  run_script, execute_code. Script and code execution are default-OFF in Settings and
  always require per-call user confirmation showing exactly what will run. Code runs as
  the current user with a 30s timeout (no sandbox; the UI says so honestly).
- Settings > AI: Agent & Tools section (script/code execution toggles) and bundled MCP
  server setup block (integrations/clippy-mcp) for external agent access to clips.

### Changed
- Whole-app UI polish pass (40-finding audit executed and independently verified):
  theme tokens replace hardcoded colors in OnePassword/Scripts/AI surfaces, consistent
  typography, keyboard shortcut disclosure (Cmd+E, Cmd+Delete), accessibility labels,
  consistent empty states.

### Tests
- Suite grew from 0 to 190 tests (icon rendering, OCR, 1Password parsing incl.
  adversarial fixtures, AI engine: template substitution, tool gating, loop termination,
  disposition mapping, registry filtering).
