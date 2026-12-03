import SwiftUI
import XCTest
import GRDB
@testable import Clippy

/// Behavior fixes for pinning, category filing, category undo, rename failures, the context menu and the
/// palette paste target. Each test names the assertion that failed on the old code.
@MainActor
final class CategoryBehaviorFixTests: XCTestCase {
    private func waitFor(_ description: String, timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) {
        let done = expectation(description: description)
        let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { timer in
            if condition() { timer.invalidate(); done.fulfill() }
        }
        wait(for: [done], timeout: timeout)
        timer.invalidate()
    }

    private func execute(_ sql: String, on db: ClipDatabase) throws {
        try db.dbQueue.write { try $0.execute(sql: sql) }
    }

    private func makeCategory(_ db: ClipDatabase, _ name: String) throws -> Int64 {
        try XCTUnwrap(try db.createCategory(named: name, colorHex: "#007AFF", iconKind: .symbol, iconValue: "tag").id)
    }

    private func clipValue(id: Int64, text: String = "clip") -> Clip {
        var clip = makeTextClip(text)
        clip.id = id
        return clip
    }

    // MARK: - 1. Pin label and action agree

    /// Old code: togglePin only toggled the starter category, so a clip filed only in "Work" (label "Unpin")
    /// gained the starter and stayed pinned; the wait for an empty membership timed out.
    func testUnpinLeavesEveryCategoryAndPinJoinsTheStarter() throws {
        let db = try makeTestDatabase(self)
        let clipID = try db.insertTextClip("note", sourceAppName: "Test")
        let workID = try makeCategory(db, "Work")
        try db.setClip(clipID, inCategory: workID, true)
        let store = ClipStore(database: db)
        waitFor("membership observed") { store.membership[clipID]?.contains(workID) == true }
        let clip = clipValue(id: clipID, text: "note")
        XCTAssertTrue(store.isPinned(clip), "filed in a category: the menu says Unpin")

        store.togglePin(clip)

        waitFor("unpinned") { (store.membership[clipID] ?? []).isEmpty }
        XCTAssertFalse(store.isPinned(clip), "after Unpin the label must flip back to Pin")
        XCTAssertEqual(try db.membershipMap()[clipID] ?? [], [])

        store.togglePin(clip)
        let starterID = try XCTUnwrap(try db.starterCategoryID())
        waitFor("pinned") { store.membership[clipID] == [starterID] }
        XCTAssertTrue(store.isPinned(clip))
    }

    // MARK: - 2. New Category from a clip honors single-category mode

    /// Old code filed the clip with addClip, so it ended in "Work" and the new category; membership never became [new].
    func testNewCategoryFromClipFilesThroughSingleCategoryMode() throws {
        let settings = AppSettings.shared
        let saved = settings.allowMultipleCategories
        settings.allowMultipleCategories = false
        defer { settings.allowMultipleCategories = saved }
        let db = try makeTestDatabase(self)
        let clipID = try db.insertTextClip("note", sourceAppName: "Test")
        let workID = try makeCategory(db, "Work")
        try db.setClip(clipID, inCategory: workID, true)
        let store = ClipStore(database: db)
        waitFor("membership observed") { store.membership[clipID]?.contains(workID) == true }

        let created = store.createCategory(
            named: "Fresh", colorHex: "#FF0000", iconKind: .symbol, iconValue: "star", filing: clipID)

        let freshID = try XCTUnwrap(created?.id)
        waitFor("filed into the new category only") { store.membership[clipID] == [freshID] }
    }

    // MARK: - 3. Category delete / undo

    /// Old code recorded the undo entry before deleting, so a failed delete left `canUndo` true.
    func testFailedCategoryDeleteRecordsNoUndoAndSurfacesTheError() throws {
        let db = try makeTestDatabase(self)
        let workID = try makeCategory(db, "Work")
        try execute("CREATE TRIGGER block_cat_delete BEFORE DELETE ON category BEGIN SELECT RAISE(ABORT, 'forced'); END", on: db)
        let store = ClipStore(database: db)
        waitFor("category observed") { store.categories.contains { $0.id == workID } }
        let undo = CategoryUndo(backend: ClipStoreCategoryBackend(store: store))
        let work = try XCTUnwrap(store.categories.first { $0.id == workID })

        let deleted = undo.delete(work, orderBefore: [workID], members: [])

        XCTAssertFalse(deleted)
        XCTAssertFalse(undo.canUndo, "a delete that did not happen must not be undoable")
        XCTAssertNotNil(store.categoryError, "the failure must reach the banner")
        XCTAssertTrue(store.categories.contains { $0.id == workID })
    }

    func testSuccessfulCategoryDeleteIsUndoable() {
        let backend = FakeBackend()
        let undo = CategoryUndo(backend: backend)
        XCTAssertTrue(undo.delete(category(id: 5), orderBefore: [5], members: [9]))
        XCTAssertTrue(undo.canUndo)
        XCTAssertEqual(backend.deleted, [5])
    }

    /// Old code popped the entry before `recreate`; a failed restore returned false and the entry was gone (canUndo false).
    func testFailedUndoKeepsTheEntryForARetry() {
        let backend = FakeBackend()
        let undo = CategoryUndo(backend: backend)
        undo.recordDelete(category(id: 5), orderBefore: [4, 5], members: [9])
        backend.recreateSucceeds = false

        XCTAssertFalse(undo.undo())
        XCTAssertTrue(undo.canUndo, "the failed restore must not drop the undo step")
        XCTAssertTrue(backend.memberships.isEmpty)

        backend.recreateSucceeds = true
        XCTAssertTrue(undo.undo())
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(backend.memberships, ["9:100"])
    }

    /// Old code could not express this: every drop pushed an entry. Moving 3 to the end of [1,2,3] changes nothing.
    func testNoOpReorderIsDetected() {
        XCTAssertEqual(CategoryUndo.movedOrder([1, 2, 3], moving: 3, before: SidebarDropTarget.endSentinel), [1, 2, 3])
        XCTAssertEqual(CategoryUndo.movedOrder([1, 2, 3], moving: 2, before: 3), [1, 2, 3])
        XCTAssertEqual(CategoryUndo.movedOrder([1, 2, 3], moving: 1, before: SidebarDropTarget.endSentinel), [2, 3, 1])
    }

    // MARK: - 4. Sidebar shortcuts

    func testCommandZIsTheSidebarUndoShortcut() {
        XCTAssertTrue(SidebarShortcut.isUndo(characters: "z", modifiers: .command))
        XCTAssertTrue(SidebarShortcut.isUndo(characters: "Z", modifiers: .command))
        XCTAssertFalse(SidebarShortcut.isUndo(characters: "z", modifiers: []))
        XCTAssertFalse(SidebarShortcut.isUndo(characters: "z", modifiers: [.command, .shift]))
        XCTAssertFalse(SidebarShortcut.isUndo(characters: "x", modifiers: .command))
    }

    // MARK: - 5. Rename failure reaches the banner

    /// Old code logged and returned false; `categoryError` stayed nil.
    func testFailedClipRenamePublishesAMessage() throws {
        let db = try makeTestDatabase(self)
        let clipID = try db.insertTextClip("note", sourceAppName: "Test")
        try execute("CREATE TRIGGER block_rename BEFORE UPDATE ON clips BEGIN SELECT RAISE(ABORT, 'forced'); END", on: db)
        let store = ClipStore(database: db)

        let renamed = store.renameClip(clipValue(id: clipID), userTitle: "Title")

        XCTAssertFalse(renamed)
        XCTAssertNotNil(store.categoryError)
    }

    // MARK: - 6. Context menu hides Edit for sensitive clips

    /// Old code: no `isSensitive` input, Edit was always offered for text.
    func testContextMenuOffersNoEditForSensitiveText() {
        func actions(sensitive: Bool) -> Set<ClipContextMenuAction> {
            let clip = clipValue(id: 1)
            return Set(ClipContextMenuModel(ClipContextMenuContext(
                kind: .text, isImageLike: false, offersShowInTimeline: true, suggestionsEnabled: true,
                features: ClipFeatureMenuPolicy.items(for: clip, isSensitive: sensitive),
                isSensitive: sensitive)).allActions)
        }
        XCTAssertTrue(actions(sensitive: false).contains(.edit))
        XCTAssertFalse(actions(sensitive: true).contains(.edit))
    }

    // MARK: - 7. Palette Paste acts on the selection

    /// Old code pasted `selectedClip` only; the target for a 2-clip selection must be both clips.
    func testPalettePasteTargetsTheWholeSelection() {
        let first = clipValue(id: 1, text: "a")
        let second = clipValue(id: 2, text: "b")
        XCTAssertEqual(PalettePasteTarget.resolve(actionable: [first, second], cursor: first), .many([first, second]))
        XCTAssertEqual(PalettePasteTarget.resolve(actionable: [second], cursor: first), .one(second))
        XCTAssertEqual(PalettePasteTarget.resolve(actionable: [], cursor: first), .one(first))
        XCTAssertEqual(PalettePasteTarget.resolve(actionable: [], cursor: nil), .nothing)
    }

    // MARK: - 8. Failed reorder rolls back

    /// Old code left the optimistic order in `categoryClipOrder` after the write failed.
    func testFailedClipReorderRestoresThePreviousOrder() throws {
        let db = try makeTestDatabase(self)
        let categoryID = try makeCategory(db, "Work")
        for text in ["a", "b", "c"] {
            let id = try db.insertTextClip(text, sourceAppName: "Test")
            try db.setClip(id, inCategory: categoryID, true)
        }
        let store = ClipStore(database: db)
        waitFor("order observed") { store.categoryClipOrder[categoryID]?.count == 3 }
        let before = try XCTUnwrap(store.categoryClipOrder[categoryID])
        try execute("CREATE TRIGGER block_reorder BEFORE UPDATE ON clip_category BEGIN SELECT RAISE(ABORT, 'forced'); END", on: db)

        store.moveClip(before[2], inCategory: categoryID, before: before[0])
        XCTAssertNotEqual(store.categoryClipOrder[categoryID], before, "the drop is shown immediately")

        waitFor("failure published") { store.categoryError != nil }
        XCTAssertEqual(store.categoryClipOrder[categoryID], before, "a failed write must restore the old order")
    }

    // MARK: - Fixtures

    private func category(id: Int64) -> Clippy.Category {
        Clippy.Category(id: id, name: "C\(id)", colorHex: "#112233", iconKind: .symbol, iconValue: "folder",
                        sortOrder: Int(id), isStarter: false, createdAt: .distantPast)
    }

    private final class FakeBackend: CategoryUndoBackend {
        var recreateSucceeds = true
        var deleteSucceeds = true
        var deleted: [Int64] = []
        var memberships: [String] = []
        func recreate(_ category: Clippy.Category) -> Clippy.Category? {
            guard recreateSucceeds else { return nil }
            var restored = category
            restored.id = 100
            return restored
        }
        func setMember(clipID: Int64, categoryID: Int64, isMember: Bool) {
            if isMember { memberships.append("\(clipID):\(categoryID)") }
        }
        func move(categoryID: Int64, before targetID: Int64) {}
        func delete(_ category: Clippy.Category) -> Bool {
            guard deleteSucceeds else { return false }
            if let id = category.id { deleted.append(id) }
            return true
        }
    }

    /// Old code recorded the entry before the delete result was known, so a failed delete still left an entry.
    func testFakeBackendFailedDeleteRecordsNothing() {
        let backend = FakeBackend()
        backend.deleteSucceeds = false
        let undo = CategoryUndo(backend: backend)
        XCTAssertFalse(undo.delete(category(id: 5), orderBefore: [5], members: []))
        XCTAssertFalse(undo.canUndo)
    }
}
