import XCTest
@testable import Clippy

/// Pins the redesigned Settings structure: sidebar order, where every key and search anchor lives,
/// folded-pane mapping for saved selections, and that nothing hides settings behind a collapsed group.
@MainActor
final class SettingsStructureTests: XCTestCase {
    private typealias Keys = AppSettings.Keys
    private typealias Capture = CapturePreferences.Key

    private var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Clippy")
    }

    private func scratchDefaults() -> (UserDefaults, String) {
        let name = "SettingsStructureTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    // MARK: Sidebar

    func testSidebarSectionsAndPanesInOrder() {
        let layout = SettingsPaneSection.all.map { ($0.title, $0.panes) }
        XCTAssertEqual(layout.map(\.0), ["Clippy", "Clipboard", "Intelligence", "Privacy & Extensions"])
        XCTAssertEqual(layout[0].1, [.general, .appearance, .paste])
        XCTAssertEqual(layout[1].1, [.capture, .history, .data, .snippets, .editor])
        XCTAssertEqual(layout[2].1, [.ai, .intelligence])
        XCTAssertEqual(layout[3].1, [.security, .integrations, .scripts, .about])
        XCTAssertEqual(SettingsPaneID.allCases.map(\.rawValue),
                       ["general", "appearance", "paste", "capture", "history", "data", "snippets", "editor",
                        "ai", "intelligence", "security", "integrations", "scripts", "about"])
    }

    func testNewPanesHaveTitlesAndIcons() {
        XCTAssertEqual(SettingsPaneID.paste.title, "Paste")
        XCTAssertEqual(SettingsPaneID.paste.icon, "doc.on.clipboard.fill")
        XCTAssertEqual(SettingsPaneID.history.title, "History")
        XCTAssertEqual(SettingsPaneID.history.icon, "clock.arrow.circlepath")
        XCTAssertEqual(SettingsPaneID.data.title, "Backup & Data")
        XCTAssertEqual(SettingsPaneID.security.title, "Privacy & Security")
    }

    // MARK: Folded panes

    func testLegacyPaneIdsMapToTheirNewHome() {
        let expected: [String: SettingsPaneID] = ["preview": .appearance, "pasteStack": .paste, "semantic": .intelligence,
                                                  "automation": .integrations, "ocr": .capture]
        for (legacy, pane) in expected {
            XCTAssertNil(SettingsPaneID(rawValue: legacy), "\(legacy) is no longer a pane")
            XCTAssertEqual(SettingsPaneID(legacyRawValue: legacy), pane, legacy)
        }
        for pane in SettingsPaneID.allCases { XCTAssertEqual(SettingsPaneID(legacyRawValue: pane.rawValue), pane) }
        XCTAssertNil(SettingsPaneID(legacyRawValue: "no-such-pane"))
    }

    func testSavedLegacySelectionOpensTheNewPane() {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        for (legacy, pane) in [("preview", SettingsPaneID.appearance), ("pasteStack", .paste), ("semantic", .intelligence),
                               ("automation", .integrations), ("ocr", .capture)] {
            defaults.set(legacy, forKey: SettingsShellModel.selectedPaneKey)
            XCTAssertEqual(SettingsShellModel(requestedSection: "", paneDefaults: defaults).selection, pane, "stored \(legacy)")
            defaults.removeObject(forKey: SettingsShellModel.selectedPaneKey)
            XCTAssertEqual(SettingsShellModel(requestedSection: legacy, paneDefaults: defaults).selection, pane, "requested \(legacy)")
        }
    }

    func testSearchEntriesForFoldedPanesPointAtTheNewPane() {
        let expected: [String: SettingsPaneID] = ["preview": .appearance, "pasteStack": .paste, "semantic": .intelligence,
                                                  "automation": .integrations, "ocr": .capture]
        for (id, pane) in expected {
            let entry = SettingsSearchCatalog.entries.first { $0.id == id }
            XCTAssertEqual(entry?.pane, pane.rawValue, id)
        }
    }

    // MARK: Keys

    /// The exportable key set, listed key by key. Moving a control between panes must not
    /// add or drop a persisted key. The last group lists keys that Settings controls write
    /// and that earlier panes did not list (so Reset and Export skipped them and Import rejected them).
    func testExportableKeysAreTheSameSetAsBeforeTheRedesign() {
        let before: [String] = [
            // General
            Keys.pastePlainTextByDefault, Keys.movePastedItemToTop, Keys.clickCopyOnly, Keys.keystrokeSpeed,
            Keys.keystrokeWarnThreshold, Keys.maxHistoryItems, Keys.allowMultipleCategories, Keys.hideOnClickAway,
            Keys.hideAfterPaste, Keys.hideOnEscape, Keys.panelFloatLevel, Keys.panelPinned, Keys.logLevel,
            ExternalEditorPreference.defaultsKey, StatusItemPreferences.clickBehaviorKey,
            // Appearance
            Keys.themePreset, Keys.appearanceMode, Keys.accentTheme, Keys.panelMaterial, Keys.panelOpacity,
            Keys.customIsDark, Keys.cardStyle, Keys.cardColorMode, Keys.cardTintStrength,
            Keys.highContrastCardText, Keys.showAppIcons, Keys.showSectionHeaders, Keys.fontFamily,
            Keys.fontSizeBase, Keys.positionMode, Keys.panelWidth, Keys.panelHeight, Keys.rememberPanelSize,
            GridPreferences.columnModeKey, GridPreferences.densityKey,
            // Capture
            Keys.pollingIntervalMs, Keys.captureImages, Keys.maxImageSizeMB, Keys.captureFiles, Keys.maxFileSizeMB,
            Keys.captureSoundEnabled, Keys.captureSoundName, Keys.captureSoundID, Keys.captureSoundVolume,
            Keys.ignoredBundleIDs, Capture.captureOnLaunch, Capture.typeBlocklist, Capture.sensitiveAutoClearSeconds,
            Capture.autoClearDeletesHistory, Capture.pasteProfiles,
            // AI
            Keys.aiEnabled, AIProviderStore.Keys.instances, AIProviderStore.Keys.activeID,
            Keys.aiProvider, Keys.aiModel, Keys.aiBaseURL, Keys.aiAzureAPIVersion,
            Keys.aiAutoSuggestTitles, Keys.aiAgentAllowScripts, Keys.aiAgentAllowCodeExecution, Keys.aiAgentAllowWebSearch,
            // Suggestions
            Keys.suggestionsEnabled, Keys.suggestionsLimit, Keys.suggestionsUseWindowText, Keys.suggestionsAutoOpen,
            // Integrations
            Keys.onePasswordEnabled, Keys.onePasswordVault, Keys.onePasswordAutoClearClipboard,
            Keys.onePasswordAutoClearDelaySecs, Keys.iCloudSyncEnabled, Keys.mcpEnabled, Keys.mcpPort,
            // OCR
            Capture.ocrLanguages,
            // Preview
            PreviewColumnPreferences.enabledKey, PreviewColumnPreferences.widthKey, LinkPreviewPreferences.enabledKey,
            LinkPreviewPreferences.allowKey, LinkPreviewPreferences.denyKey, ImageViewerPreference.defaultsKey,
            // Snippets
            "clippy.snippets.expansionEnabled", "clippy.snippets.triggerMode", "clippy.snippets.caseSensitive",
            "clippy.snippets.excludedBundleIDs", "clippy.snippets.allowEnvPlaceholder",
            // Semantic
            "clippy.semantic.enabled", "clippy.semantic.autoFile.enabled", "clippy.semantic.autoFile.foundationRefinement",
            // Automation
            AutomationSettings.urlSchemeWritesKey, AutomationSettings.spotlightIndexingKey,
            // Editor (zoom, line numbers, preview, and wrap/spell/smart per code and prose)
            "clippy.editor.fontSize", "clippy.editor.showLineNumbers", "clippy.editor.previewVisible",
            "clippy.editor.wrap.code", "clippy.editor.wrap.prose", "clippy.editor.spellCheck.code",
            "clippy.editor.spellCheck.prose", "clippy.editor.smartSubstitutions.code", "clippy.editor.smartSubstitutions.prose",
            // App lock and retention rules
            "security.appLock.enabled", "security.appLock.idleMinutes", "security.retention.rules",
            // Paste stack and copy-twice-to-append
            "paste.append.enabled", "paste.append.window", "paste.append.separator", "paste.stack.order",
            "paste.merge.separator",
            // Refine with Apple Intelligence, and the history storage ceiling
            "clippy.suggestions.useFoundationModels", "storage.clipCeiling",
            // 3.0: link cleaning on capture
            Capture.cleanLinks,
            // Whether the command line tool and MCP server may use an encrypted history
            HistoryBridgePreference.key,
        ] + HotKeyAction.allCases.flatMap { [$0.defaultsKey, $0.disabledKey] }
            + SettingsPaneID.colorOverrideKeys
        XCTAssertEqual(SettingsPaneID.allExportableKeys, Set(before))
    }

    func testEveryKeyBelongsToExactlyOnePane() {
        let all = SettingsPaneID.allCases.flatMap(\.keys)
        XCTAssertEqual(all.count, Set(all).count, "a key listed by two panes would be reset by both")
    }

    func testKeysFollowTheirControls() {
        XCTAssertTrue(SettingsPaneID.general.keys.contains(Keys.positionMode))
        XCTAssertTrue(SettingsPaneID.general.keys.contains(Keys.panelWidth))
        XCTAssertFalse(SettingsPaneID.appearance.keys.contains(Keys.positionMode))
        XCTAssertTrue(SettingsPaneID.paste.keys.contains(Keys.pastePlainTextByDefault))
        XCTAssertTrue(SettingsPaneID.paste.keys.contains(Capture.pasteProfiles))
        XCTAssertTrue(SettingsPaneID.history.keys.contains(Keys.maxHistoryItems))
        XCTAssertTrue(SettingsPaneID.data.keys.contains(Keys.iCloudSyncEnabled))
        XCTAssertFalse(SettingsPaneID.integrations.keys.contains(Keys.iCloudSyncEnabled))
        XCTAssertTrue(SettingsPaneID.security.keys.contains(Capture.sensitiveAutoClearSeconds))
        XCTAssertFalse(SettingsPaneID.capture.keys.contains(Capture.sensitiveAutoClearSeconds))
        XCTAssertTrue(SettingsPaneID.editor.keys.contains(ExternalEditorPreference.defaultsKey))
        XCTAssertTrue(SettingsPaneID.about.keys.contains(Keys.logLevel))
        XCTAssertTrue(SettingsPaneID.appearance.keys.contains(LinkPreviewPreferences.enabledKey))
        XCTAssertTrue(SettingsPaneID.integrations.keys.contains(AutomationSettings.spotlightIndexingKey))
        XCTAssertTrue(SettingsPaneID.intelligence.keys.contains("clippy.semantic.enabled"))
    }

    // MARK: Source layout

    /// Source files that render each pane, relative to Sources/Clippy/UI. A catalog row's anchor must appear in one.
    private static let paneSources: [SettingsPaneID: [String]] = [
        .general: ["Settings/GeneralSettingsTab.swift", "Settings/ShortcutsSettingsSection.swift"],
        .appearance: ["Settings/AppearanceSettingsTab.swift", "Settings/GridSettingsSection.swift",
                      "Preview/PreviewSettingsSections.swift"],
        .paste: ["Settings/Panes/PasteSettingsPane.swift", "PasteStack/PasteStackSettingsSections.swift"],
        .capture: ["Settings/CaptureSettingsTab.swift", "Settings/CaptureSettingsTab+Policy.swift",
                   "Settings/CaptureAppPicker.swift", "Settings/Panes/OCRSettingsSections.swift"],
        .history: ["Settings/Panes/HistorySettingsPane.swift", "Settings/Panes/DataStorageSection.swift",
                   "Settings/Panes/DataSmartCollectionsSection.swift", "Settings/Panes/SecurityRetentionSection.swift"],
        .data: ["Settings/Panes/DataSettingsPane.swift", "Settings/Panes/DataBackupSection.swift",
                "Settings/Panes/DataArchiveSection.swift", "Settings/Panes/DataICloudSection.swift",
                "Settings/Panes/DataMaintenanceSection.swift"],
        .snippets: ["Snippets/SnippetsSettingsPane.swift"],
        .editor: ["Settings/Panes/EditorSettingsPane.swift"],
        .ai: ["Settings/AISettingsTab.swift", "Settings/AI/AIMasterSection.swift", "Settings/AI/AIProviderListSection.swift",
              "Settings/AI/AIProviderDetailSection.swift", "Settings/AI/AIProviderAdvancedSection.swift",
              "Settings/AI/AIConnectionTestSection.swift"],
        .intelligence: ["Settings/Panes/IntelligenceSettingsPane.swift", "SemanticSettings/SemanticSettingsSections.swift"],
        .security: ["Settings/Panes/SecuritySettingsPane.swift", "Settings/Panes/SecurityAppLockSection.swift",
                    "Settings/Panes/SecurityEncryptionSection.swift",
                    "Settings/Panes/SecuritySensitiveSection.swift", "Settings/Panes/SecuritySandboxSection.swift",
                    "Settings/Panes/SecurityAuditSection.swift"],
        .integrations: ["Settings/IntegrationsSettingsTab.swift", "Settings/IntegrationsSettingsTab+MCP.swift",
                        "Automation/AutomationSettingsSections.swift"],
        .scripts: ["ScriptsView.swift"],
        .about: ["Settings/AboutSettingsPane.swift"],
    ]

    private func uiText(_ relative: String) throws -> String {
        let url = sources.appendingPathComponent("UI").appendingPathComponent(relative)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw XCTSkip("sources not reachable from the test bundle")
        }
        return text
    }

    func testEveryCatalogRowIsRenderedByItsPane() throws {
        XCTAssertEqual(Set(Self.paneSources.keys), Set(SettingsPaneID.allCases))
        var texts: [SettingsPaneID: String] = [:]
        for (pane, files) in Self.paneSources {
            texts[pane] = try files.map { try uiText($0) }.joined(separator: "\n")
        }
        for entry in SettingsSearchCatalog.entries where entry.id.contains(".") {
            let pane = try XCTUnwrap(SettingsPaneID(rawValue: entry.pane), entry.id)
            let text = try XCTUnwrap(texts[pane])
            // sizePicker(...) forwards its id to .settingsRow(id), so its literal sits at the call site.
            let declared = text.contains("settingsRow(\"\(entry.id)\")") || text.contains("id: \"\(entry.id)\"")
            XCTAssertTrue(declared, "\(entry.id) is listed under \(pane.rawValue) but that pane's views do not anchor it")
        }
    }

    func testNoCollapsedGroupsInSettingsSources() throws {
        let fm = FileManager.default
        var files: [URL] = []
        for dir in ["UI/Settings", "UI/Automation", "UI/PasteStack", "UI/Preview", "UI/SemanticSettings"] {
            let root = sources.appendingPathComponent(dir)
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil) else {
                throw XCTSkip("sources not reachable from the test bundle")
            }
            for case let url as URL in walker where url.pathExtension == "swift" { files.append(url) }
        }
        files.append(sources.appendingPathComponent("UI/SettingsView.swift"))
        XCTAssertGreaterThan(files.count, 30)
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(text.contains("DisclosureGroup("), "\(url.lastPathComponent) hides settings in a collapsed group")
            XCTAssertFalse(text.contains("SettingsAdvanced"), "\(url.lastPathComponent) uses the removed Advanced section")
        }
    }
}
