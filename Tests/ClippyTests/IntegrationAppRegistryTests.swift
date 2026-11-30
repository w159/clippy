import XCTest
@testable import Clippy

final class IntegrationAppRegistryTests: XCTestCase {
    // The redesign folded preview, pasteStack, semantic, automation and ocr into other panes and added paste and history.
    private let feature: [SettingsPaneID] = [.paste, .history, .snippets]

    func testPanesAreRegisteredInSidebarOrder() {
        let all = SettingsPaneID.allCases
        let expected: [SettingsPaneID] = [.general, .appearance, .paste, .capture, .history, .data, .snippets, .editor,
                                          .ai, .intelligence, .security, .integrations, .scripts, .about]
        XCTAssertEqual(all, expected)
        for pane in feature { XCTAssertTrue(all.contains(pane)) }
        XCTAssertEqual(all.last, .about)
    }

    func testFeaturePanesHaveTitleIconAndSearchableEntry() {
        for pane in feature {
            XCTAssertFalse(pane.title.isEmpty)
            XCTAssertFalse(pane.icon.isEmpty)
            let entries = SettingsSearchCatalog.entries.filter { $0.pane == pane.rawValue }
            XCTAssertFalse(entries.isEmpty, pane.rawValue)
            XCTAssertFalse(entries.flatMap(\.keywords).isEmpty, pane.rawValue)
        }
    }

    func testSearchFindsFeaturePanesByKeyword() {
        // Searches for folded panes land on the pane that now holds them.
        let cases: [(String, SettingsPaneID)] = [("text expansion", .snippets), ("quick look", .appearance),
                                                  ("paste next", .paste), ("url scheme", .integrations),
                                                  ("translate", .intelligence), ("text recognition", .capture)]
        for (query, pane) in cases {
            let hits = SettingsSearchIndex.search(query, in: SettingsSearchCatalog.entries)
            XCTAssertTrue(hits.contains { $0.entry.pane == pane.rawValue }, query)
        }
    }

    func testPaneIdsAndIconsAreUnique() {
        XCTAssertEqual(Set(SettingsPaneID.allCases.map(\.rawValue)).count, SettingsPaneID.allCases.count)
        XCTAssertEqual(Set(SettingsPaneID.allCases.map(\.icon)).count, SettingsPaneID.allCases.count)
    }

    func testPasteStackNextHotKeyActionIsUniqueAndUnbound() {
        let ids = HotKeyAction.allCases.map(\.carbonID)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertNil(HotKeyAction.pasteStackNext.defaultChord)
        XCTAssertEqual(HotKeyAction.action(forCarbonID: HotKeyAction.pasteStackNext.carbonID), .pasteStackNext)
    }
}
