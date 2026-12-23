# Clippy feature inventory

Every user-facing feature and operation of the Clippy macOS app, the tests that exercise it, and the CI result for each test. Branch feature/2.4.4-perf-reliability.

- Source commit: 046ee4d. CI run: GitHub Actions 47271884359 attempt 1 (conclusion: success). Logs: .atlas/staging/046ee4d-<job id>.log.
- Jobs read: 144836186510 (Swift build and tests, 'Swift job', short id 510), 144836186558 (App bundle, UI harness and screenshots on macOS 27, 558), 144836186078 (UI harness on macOS 26, 078), 144842707498 (Version comparison, 498), 144836186763 (MCP server, no XCTest output). 144836188263 (Settings open timing vs v2.4.3) was skipped by the workflow and has no log.
- Features (rows): 162. With a unit test: 155. With a UI harness test: 12 (rows can have both).
- Distinct named tests: 520. Passed 515, failed 0, skipped 5, not run on CI 0.
- Row status (all named tests of the row): passed 158, passed with some skipped 3, skipped 1, failed 0, not run 0.
- Result format: 'N passed (job ids)'. Test result read from `Test Case '-[ClippyTests.<Class> <test>]' passed|failed|skipped` lines. A test that passed in one job and was skipped in another counts as passed.
- Skips: UI harness tests skip on the Swift job without CLIPPY_UI_HARNESS=1; PanelHarnessTests sampling tests skip without CLIPPY_PERF_SAMPLE=1; Vision/OCR tests skip where Apple text recognition is unavailable on the runner.
- Map source: explorer-map-every feature map at HEAD afa8643 (157 rows); the 8 rows it marked 'none' now list the tests added in a606426 (Tests/ClippyTests/FeatureCoverageTests.swift). Rows added since: Settings pane loads, palette keys before focus, preview column anchor, search keystroke render counts and sampled phase timings.
- 'Where' is the test file of the first named test (the map gave no production file per row). A row lists at most 3 tests; '(+k more)' are further tests of the same row.

## New in 3.0

Branch feature/3.0.0. Swift job of CI run 49505791262 (commit 534dacb): 1725 tests, 43 skipped, 0 failures. Harness rows are filled from the macOS 27 and macOS 26 UI jobs.

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Smart actions: links, email, phone, address, dates | Tests/ClippyTests/SmartActionsTests.swift | SmartActionDetectorTests.testWebLinkOffersOpenAndCleanWhenTracked; SmartActionDetectorTests.testFutureDateWithATimeOffersATimedEvent; SmartActionDetectorTests.testStreetAddressOffersMaps (+12 more) | 15 passed (run 49505791262) |
| Smart actions: calendar invite (.ics) | Tests/ClippyTests/SmartActionsTests.swift | CalendarInviteTests.testTimedEventUsesUTCStampsAndCRLF; CalendarInviteTests.testAllDayEventUsesDateValues; CalendarInviteTests.testLongLinesFoldAt75Octets (+2 more) | 5 passed (run 49505791262) |
| Smart actions: QR codes in image clips | Tests/ClippyTests/SmartActionsTests.swift | QRCodeReaderTests.testReadsTheTextOfAQRCode; QRCodeReaderTests.testWebPayloadOffersOpenCleanAndCopy; QRCodeReaderTests.testAnImageWithoutACodeHasNoPayloads (+1 more) | 4 passed (run 49505791262) |
| Smart actions: cache, sensitive and file clips | Tests/ClippyTests/SmartActionsTests.swift | SmartActionCacheTests.testStoresAndEvictsTheOldestEntry; SmartActionCacheTests.testSensitiveAndFileClipsHaveNoActions; SmartActionCacheTests.testEditedTextIsADifferentKey | 3 passed (run 49505791262) |
| Smart actions: open, mail, call and Maps URLs; copy feedback | Tests/ClippyTests/SmartActionsTests.swift | SmartActionPerformerURLTests.testEmailCallAndMapsURLs; SmartActionPerformerURLTests.testCopyActionsCopyAndReportCopied; SmartActionPerformerURLTests.testOpenFailureIsReported (+1 more) | 4 passed (run 49505791262) |
| Smart actions: shown in the real inspector | Tests/ClippyTests/PanelHarnessTests+V3.swift | PanelHarnessTests.testSmartActionsInTheInspector | passed on macOS 27 and macOS 26 (run 49591644288) |
| Link cleaning: tracking removal, site rules, transform | Tests/ClippyTests/SmartActionsTests.swift | LinkCleanerTests.testRemovesCampaignAndClickParametersAndKeepsTheRest; LinkCleanerTests.testSiteParametersOnlyApplyOnTheirSite; LinkCleanerTests.testTheRemoveLinkTrackingTransformIsRegistered (+6 more) | 9 passed (run 49505791262) |
| Link cleaning: context menu item only for a tracked, non-sensitive link | Tests/ClippyTests/ClipContextMenuModelTests.swift | ClipContextMenuModelTests.testCleanLinkAppearsOnlyForATrackedLinkThatIsNotSensitive | 1 passed (run 49505791262) |
| Pause capture: timed, until resumed, toggle, timer | Tests/ClippyTests/CaptureControlsTests.swift | CapturePauseTests.testTimedPauseRecordsWhenItEndsAndResumesWhenDue; CapturePauseTests.testTheTimerResumesCaptureByItself; CapturePauseTests.testToggleAndResumeOnlyReportRealChanges (+3 more) | 6 passed (run 49505791262) |
| Pause capture: footer badge in the real panel | Tests/ClippyTests/PanelHarnessTests+V3.swift | PanelHarnessTests.testPausedCaptureBadge | passed on macOS 27 and macOS 26 (run 49591644288) |
| Forget recent clips: window, message, delete keeps pinned and frees media | Tests/ClippyTests/CaptureControlsTests.swift | ForgetRecentClipsTests.testDeletesOnlyRecentUnfiledClipsAndFreesTheirMedia; ForgetRecentClipsTests.testMessages; ForgetRecentClipsTests.testCutoffs | 3 passed (run 49505791262) |
| Palette: pause, resume, forget, copy clean link | Tests/ClippyTests/CaptureControlsTests.swift | CapturePaletteCommandsTests.testOffersPausesOrResumeAndAlwaysForget; CapturePaletteCommandsTests.testCommandsCallTheirHandlers; CapturePaletteCommandsTests.testCleanLinkOnlyForATrackedLink (+1 more) | 4 passed (run 49505791262) |
| Share: text, image and file clips, never sensitive | Tests/ClippyTests/CaptureControlsTests.swift | ClipShareItemTests.testTextClipsShareTheirTextButNotBlankText; ClipShareItemTests.testImageAndFileClipsShareAnExistingFile; ClipContextMenuModelTests.testShareIsOfferedForEveryKindButNotForSensitiveClips | 3 passed (run 49505791262) |
| Universal Clipboard source label | Tests/ClippyTests/CaptureControlsTests.swift | UniversalClipboardSourceTests.testRemoteMarkerNamesUniversalClipboard | 1 passed (run 49505791262) |

## Capture and OCR

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Capture: Clipboard poll, race, flavors | Tests/ClippyTests/ClipboardMonitorRaceTests.swift | ClipboardMonitorRaceTests.testCopyIsNotDroppedWhenPasteboardFillsInAfterTheFirstPoll; CaptureFlavorTests.testPDFOnlyPasteboardBecomesAnImageClipWithThePDFPreserved; CaptureFlavorTests.testColorOnlyPasteboardBecomesAHexClip | 3 passed (job 510) |
| Capture: Own-write and paste recapture guard | Tests/ClippyTests/CaptureMonitorPolicyTests.swift | CaptureMonitorPolicyTests.testOwnWriteIsSkippedAndAForeignCopyRightAfterIsKept; CaptureFlavorTests.testPasteIsNotRecapturedButTheNextForeignCopyIs | 2 passed (job 510) |
| Capture: App exclusions and blocked types | Tests/ClippyTests/CaptureMonitorPolicyTests.swift | CaptureMonitorPolicyTests.testShouldSkipHonorsBlocklistEqualityAndConformance; CaptureMonitorPolicyTests.testBlocklistedTypeStopsCapture; CaptureMonitorPolicyTests.testCopyStraddlingAnAppSwitchIsSkippedWhenEitherAppIsIgnored | 3 passed (job 510) |
| Capture: Ignored-apps editor | Tests/ClippyTests/SettingsShellLogicTests.swift | SettingsShellLogicTests.testAddRemoveCaseInsensitive; SettingsShellLogicTests.testBundleIDParsing | 2 passed (job 510) |
| Capture: Sensitive detection (keys, cards, SSN, IBAN, entropy) | Tests/ClippyTests/SensitiveContentTests.swift | SensitiveContentTests.testVendorKeyFormatsAreDetected; SensitiveContentTests.testLuhnValidCardsAreDetectedWithSeparators; SensitiveContentTests.testIBANMod97 | 3 passed (job 510) |
| Capture: Sensitive flag precedence and store | Tests/ClippyTests/SensitiveContentTests.swift | SensitiveContentTests.testClipFlagPrefersOverrideThenStoredFlagThenDetection; SensitiveContentTests.testFlagStorePersistsAndPrunes | 2 passed (job 510) |
| Capture: Sensitive capture: flag, auto-clear, notice | Tests/ClippyTests/CaptureMonitorPolicyTests.swift | CaptureMonitorPolicyTests.testSensitiveCaptureIsFlaggedAndAutoClearedWithANotification; CaptureMonitorPolicyTests.testAutoClearLeavesAChangedClipboardAlone | 2 passed (job 510) |
| Capture: Notification banner (CaptureNotifier.post) | Tests/ClippyTests/FeatureCoverageTests.swift | CaptureNotifierTests.testPostDeliversTitleAndBodyWhenAuthorized; CaptureNotifierTests.testPostDoesNothingOutsideAnAppBundle; CaptureNotifierTests.testPostIsSuppressedWhenTheUserDeniedNotifications | 3 passed (job 510) |
| Capture: Capture on launch (opt-in) | Tests/ClippyTests/CaptureMonitorPolicyTests.swift | CaptureMonitorPolicyTests.testCaptureOnLaunchIsOptIn | 1 passed (job 510) |
| Capture: Capture sound | Tests/ClippyTests/CaptureSoundTests.swift | CaptureSoundTests.testAllSoundCasesHaveNonEmptyRawValue; CaptureSoundTests.testCaptureSoundLabelMatchesRawValue; CaptureSoundTests.testCaptureSoundRawValueRoundTrips (+12 more) | 15 passed (job 510) |
| Capture: Source-app attribution | Tests/ClippyTests/CaptureMonitorPolicyTests.swift | CaptureMonitorPolicyTests.testPasteboardSourceHintWinsOverActivationHistory; CaptureMonitorPolicyTests.testActivationHistoryIsTheFallbackAndIgnoreListSeesEveryCandidate | 2 passed (job 510) |
| Capture: Image capture, dedupe, thumbnails | Tests/ClippyTests/ImageClipTests.swift | ImageClipTests.testImageDedupeBumpsTimestampInsteadOfDuplicating; MediaStoreTests.testStoreWritesImageAndThumbnail; MediaStoreThumbnailTests.testTallImageIsFitNotCropped | 3 passed (job 510) |
| Capture: File clip capture (reference, dedupe) | Tests/ClippyTests/ClipFileStorageTests.swift | ClipFileStorageTests.testReferenceOnlyFileClipPersistsPathWithoutBytes; ClipFileStorageTests.testDuplicateFileClipIsDeduped; FileCaptureClassificationTests.testDirectoryIsViableButNotAByteCopy (+4 more) | 7 passed (job 510) |
| Capture: Recopy bumps timestamp | Tests/ClippyTests/DataIntegrityTests.swift | DataIntegrityTests.testRecopyReportsABumpNotAnInsert | 1 passed (job 510) |
| OCR: Extract text from one image, explicit save | Tests/ClippyTests/OCRServiceTests.swift | OCRServiceTests.testRecognizesTextInImage; OCRExtractTests.testExtractReturnsTextWithoutTouchingPasteboardOrDatabase; OCRExtractTests.testSaveOCRTextIsExplicitAndSingleInsert | 2 passed, 1 skipped (job 510); skipped: Vision/OCR unavailable on runner |
| OCR: Batch over history (progress, cancel) | Tests/ClippyTests/OCRBatchTests.swift | OCRBatchTests.testProcessesSequentiallyWithProgress; OCRBatchTests.testCancelStopsBeforeNextFile; OCRIndexerTests.testIndexesAllImagesSeriallyWithRateLimit | 3 passed (job 510) |
| OCR: Background indexer (sensitive skip, warm-up) | Tests/ClippyTests/OCRIndexerTests.swift | OCRIndexerTests.testSkipsSensitiveImagesAndNeverRetriesThemInPass; OCRIndexerTests.testColdModelsRequestWarmUpAndStop; OCRIndexerTests.testCapturedNotificationTriggersPass | 3 passed (job 510) |
| OCR: PDF text and scanned pages | Tests/ClippyTests/OCRPDFTests.swift | OCRPDFTests.testTextLayerIsUsedWithoutVision; OCRPDFTests.testPageLimitIsHonoured; OCRPDFTests.testUnreadablePDFFails | 3 passed (job 510) |
| OCR: Results presentation (scrim, sheet, banner) | Tests/ClippyTests/OCRPresenterTests.swift | OCRPresenterTests.testScrimFollowsRunLifecyclePerClip; OCRPresenterTests.testTextOutcomeOpensSheetAndIsNotReturnedForBanner; OCRPresenterTests.testFailureIsReturnedForBannerAndClearsScrim | 3 passed (job 510) |
| OCR: Preferences and warm-up policy | Tests/ClippyTests/OCRPreferencesTests.swift | OCRPreferencesTests.testDefaults; OCRWarmupPolicyTests.testNoteImageVisibleWarmsOnceThenThrottles; OCRWarmupPolicyTests.testPanelDidShowIsNoOpWithoutImageClips (+3 more) | 6 passed (job 510) |
| OCR: OCR text in search | Tests/ClippyTests/SearchDatabaseTests.swift | SearchDatabaseTests.testOCRTextIndexedAcrossInsertUpdateDelete; SearchDatabaseTests.testFragmentsMatchTitleAndRecognisedText | 2 passed (job 510) |

## Panel, search and browsing

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Panel: Open, close, toggle | Tests/ClippyTests/PanelReuseTests.swift | PanelReuseTests.testTwoHideShowCyclesEachResetThroughTheGeneration; PanelInteractionPolicyTests.testSecondCmdKClosesAndRefocuses; PanelHarnessTests.testKeyboardOnlyJourneys | 2 passed, 1 skipped (job 078/510/558); skipped: needs CLIPPY_UI_HARNESS=1 |
| Panel: Geometry, off-screen clamp, display memory | Tests/ClippyTests/PanelGeometryTests.swift | PanelGeometryTests.testOriginOffScreenIsSlidBackInsideWithMargin; PanelGeometryTests.testDisplayMemoryRoundTripsAndPrunesDisconnectedDisplays; PanelLayoutTests.testMinimumSizeTable | 3 passed (job 510) |
| Search: Syntax parser (quotes, -negation, app:, #kind, dates, sizes) | Tests/ClippyTests/SearchGrammarTests.swift | SearchGrammarTests.testQuotedPhrase; SearchGrammarTests.testNegation; SearchGrammarTests.testKindAppInOperators | 3 passed (job 510) |
| Search: Execution, ranking, title and OCR matching | Tests/ClippyTests/SearchDatabaseTests.swift | SearchDatabaseTests.testWordMatchesRankAboveFragmentsAndNewestComesFirst; SearchRobustnessTests.testTiersAreOrderedAndPagedAcrossTheBoundary; SearchVisibleNameTests.testVisibleNameMatchesUntitledAndTitledClips | 3 passed (job 510) |
| Search: Relevance order, short terms, typo fallback, match snippet | Tests/ClippyTests/SearchRelevanceTests.swift | SearchRelevanceTests.testOrderIsTitleThenWordsThenFragmentsThenSourceApp; SearchRelevanceTests.testCorrectionFindsTheNearestIndexedWord; SearchStorePipelineTests.testMisspelledQueryShowsTheNearestWordsResultsAndSaysSo | 3 passed (v2.4.5 local run) |
| Search: Filter chips (app, kind, date, category) | Tests/ClippyTests/PanelChromeFilterChipTests.swift | PanelChromeFilterChipTests.testTypedKindShowsAsChipFilter; PanelChromeFilterChipTests.testDatePresetsRoundTripAndToggleOff; PanelChromeFilterChipTests.testMultipleChipsAndClearAll | 3 passed (job 510) |
| Search: Result grouping, relevance, Tab section jump | Tests/ClippyTests/PanelInteractionPolicyTests.swift | PanelInteractionPolicyTests.testSearchResultsGroupByDayNewestDayFirst; PaletteLayoutTests.testTabJumpsBetweenSectionsAndWraps; PanelHarnessTests.testSearchKeepsRelevanceOrderForReturn | 3 passed (job 078/510/558) |
| Preview: Preview column (show, width, collapse, temp files) | Tests/ClippyTests/PreviewLogicTests.swift | PreviewLogicTests.testColumnIsOnByDefaultButHonorsAnExplicitOff; PreviewLogicTests.testSidebarCollapsesForPreviewBeforeListGetsTooNarrow; PreviewLogicTests.testTempFilesArePrivateAndCleanedUp | 3 passed (job 510) |
| Preview: URL policy, sensitive masking | Tests/ClippyTests/PreviewLogicTests.swift | PreviewLogicTests.testURLSanitizer; PreviewLogicTests.testHostPolicy; PreviewLogicTests.testSensitiveClipNeverCarriesContent | 3 passed (job 510) |
| Preview: Quick Look on Space | Tests/ClippyTests/PanelHarnessTests.swift | PanelHarnessTests.testKeyboardOnlyJourneys | 1 passed (job 078/510/558) |
| Preview: Preview column keeps its own scroll anchor | Tests/ClippyTests/PreviewAndFeatureStateTests.swift | PreviewAndFeatureStateTests.testPreviewColumnScrollAnchorIsNotAClipIdentity | 1 passed (job 510) |
| Context menu: Items per clip kind, sensitive gating | Tests/ClippyTests/ClipContextMenuModelTests.swift | ClipContextMenuModelTests.testAtMostThreeGroupsForEveryKind; ClipContextMenuModelTests.testSensitiveClipGetsNoFeatureItems; IntegrationUIMenuTests.testTextClipItems | 3 passed (job 510) |
| Card: Masking, header plan | Tests/ClippyTests/ClipCardModelTests.swift | ClipCardModelTests.testMaskedAccessibilityNeverContainsContentOrTitle; ClipCardModelTests.testHeaderPlanDropsAppNameFirstAndKeepsTimestamp | 2 passed (job 510) |
| Palette: Ranking and built-in commands | Tests/ClippyTests/CommandPaletteRankerTests.swift | CommandPaletteRankerTests.testPrefixBeatsWordStartBeatsSubstringBeatsSubsequence; CommandPaletteRankerTests.testBuiltInCommandsFollowSelectionState | 2 passed (job 510) |
| Palette: Escape closes the palette whatever has focus; keys never act on the list behind it | Tests/ClippyTests/PanelHarnessTests.swift | PanelHarnessTests.testPaletteClosesOnEscapeWhenItsFieldLacksFocus; KeyboardPoliciesTests.testPanelPaletteStateRoutesEscapeOnlyWhileOpen; KeyboardPoliciesTests.testPaletteKeyRouting | 3 passed (job 078/510/558) |
| Panel: Status banner and toast timing | Tests/ClippyTests/PanelChromeStatusPolicyTests.swift | PanelChromeStatusPolicyTests.testAutoDismissTimingPerSeverity; PanelChromeStatusPolicyTests.testSeverityMapsToBannerSeverity | 2 passed (job 510) |
| Pin: Pin and unpin | Tests/ClippyTests/CategoryBehaviorFixTests.swift | CategoryBehaviorFixTests.testUnpinLeavesEveryCategoryAndPinJoinsTheStarter; CategoryTests.testToggleStarterMembership; CategoryTests.testDeletingStarterThenPinningRecreatesIt | 3 passed (job 510) |
| Clips: Clip reorder with rollback | Tests/ClippyTests/CategoryBehaviorFixTests.swift | CategoryBehaviorFixTests.testFailedClipReorderRestoresThePreviousOrder; ClipDatabaseReorderTests.testMoveClipPersistsSortOrder; ReorderIDsTests.testDragEarlier | 3 passed (job 510) |
| Smart collections: CRUD, rules, paging, draft validation | Tests/ClippyTests/SmartCollectionTests.swift | SmartCollectionTests.testCRUDAndOrdering; SmartCollectionTests.testRuleEvaluation; SmartCollectionTests.testEvaluationPagesUntilLimit (+1 more) | 4 passed (job 510) |
| History: Older-history paging past 300 (Retry, reset) | Tests/ClippyTests/KeyboardAndHistoryFixTests.swift | KeyboardAndHistoryFixTests.testRequestOlderPageAppendsPagesUntilTheOldestClip; KeyboardAndHistoryFixTests.testCursorAtTheLastLoadedRowTriggersTheLoad; KeyboardAndHistoryFixTests.testFailedPageBlocksAutomaticLoadsUntilRetry (+1 more) | 4 passed (job 510) |
| Spotlight: Indexable filter | Tests/ClippyTests/IntentQueryMapperTests.swift | IntentQueryMapperTests.testGrammarPassThroughAndNormalization; IntentQueryMapperTests.testLimitClamp; IntentQueryMapperTests.testSensitiveExclusion (+1 more) | 4 passed (job 510) |
| Menu bar: Recent-clips menu and icon | Tests/ClippyTests/StatusItemMenuModelTests.swift | StatusItemMenuModelTests.testTakesNewestLimitInOrder; StatusItemMenuModelTests.testSensitiveClipsAreOmittedWithoutConsumingSlots; StatusBarIconTests.testPausedAndActiveDiffer | 3 passed (job 510) |
| Appearance: Themes, card styles, contrast | Tests/ClippyTests/ThemeTests.swift | ThemeTests.testAutomaticPresetResolvesByAppearance; AppearanceTests.testCardStyleFilledRoundTrips; DesignSystemTests.testEveryPresetPassesSemanticTextAndNonTextContrast | 3 passed (job 510) |
| Accessibility: Labels and contrast | Tests/ClippyTests/AccessibilityContractTests.swift | AccessibilitySourceScanTests.testIconOnlyButtonsAndMenusCarryAccessibilityLabel; ResolvedContrastFloorTests.testStandardContrastStrokesReach3AndTextReaches4_5 | 2 passed (job 510) |
| Grid: Grid layout | Tests/ClippyTests/GridMetricsTests.swift | GridMetricsTests.testAutoColumnsTable; GridMetricsTests.testAutoNeverExceedsFitAndNeverDropsBelowOne; GridMetricsTests.testAutoWideCardsStayNearMax (+7 more) | 10 passed (job 510) |
| Panel UI: Dark, empty and error state screenshots | Tests/ClippyTests/PanelHarnessTests.swift | PanelHarnessTests.testDarkPanelScreenshots; PanelHarnessTests.testEmptyAndErrorStateScreenshots | 2 passed (job 078/498/510/558) |
| Panel UI: Search-result row click and paste button | Tests/ClippyTests/PanelHarnessTests.swift | PanelHarnessTests.testSearchResultRowIsClickableAndItsPasteButtonWorks | 1 passed (job 078/510/558) |
| Panel: Min size and layout | Tests/ClippyTests/PanelLayoutTests.swift | PanelLayoutTests.testMinimumSizeTable; PanelShellTests.testMinimumSizeSumsRailCardAndGutters | 2 passed (job 510) |

## Keyboard, hotkeys and undo

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Keyboard: List and grid navigation (arrows, Home/End, Page) | Tests/ClippyTests/KeyboardGridNavigatorTests.swift | KeyboardGridNavigatorTests.testLeftRightWrapAcrossRows; KeyboardGridNavigatorTests.testHomeEnd; KeyboardGridNavigatorTests.testPageMovesClampToFirstAndLastRow | 3 passed (job 510) |
| Keyboard: Cursor render (one row per arrow press) | Tests/ClippyTests/ClipListCursorRenderTests.swift | ClipListCursorRenderTests.testOneDownArrowRendersOnlyTheOldAndTheNewRow; ClipListCursorRenderTests.testShiftDownArrowRendersAtMostThreeRows; ClipCursorModelTests.testCommitFollowsTheCursorClipAndAnchorsIt (+2 more) | 5 passed (job 078/510/558) |
| Keyboard: Escape, Cmd+K, search-field routing | Tests/ClippyTests/KeyboardPoliciesTests.swift | KeyboardPoliciesTests.testEscapeStateMachine; KeyboardPoliciesTests.testSearchFieldOnlyWhereItWorks; PanelInteractionPolicyTests.testEscapeRespectsSettingAndPin | 3 passed (job 510) |
| Keyboard: Multi-select (Shift, Cmd-click, select all) | Tests/ClippyTests/KeyboardRangeSelectionTests.swift | KeyboardRangeSelectionTests.testShiftExtendGrowsThenShrinksFromAnchor; KeyboardRangeSelectionTests.testCommandToggleKeepsOthersAndShiftKeepsCommitted; KeyboardRangeSelectionTests.testSelectAllAndCollapse | 3 passed (job 510) |
| Keyboard: Quick paste chords Cmd+1..9 | Tests/ClippyTests/KeyboardPoliciesTests.swift | KeyboardPoliciesTests.testQuickPasteIndexMapping; ClipCardModelTests.testQuickPasteDigitBounds | 2 passed (job 510) |
| Undo: Delete and Undo (Cmd+Z) | Tests/ClippyTests/KeyboardAndHistoryFixTests.swift | KeyboardAndHistoryFixTests.testFailedUndoPutsTheBatchBack; KeyboardAndHistoryFixTests.testFailedDeleteLeavesNoUndoStep; KeyboardAndHistoryFixTests.testPartialDeleteRecordsUndoOnlyForTheDeletedClip (+1 more) | 4 passed (job 510) |
| Undo: Snapshot eligibility (too large vs unreadable, batch count) | Tests/ClippyTests/KeyboardAndHistoryFixTests.swift | KeyboardAndHistoryFixTests.testSnapshotSeparatesTooLargeFromUnreadable; KeyboardAndHistoryFixTests.testBatchWithPartialSnapshotSaysHowManyCanBeUndone; KeyboardUndoBufferTests.testOversizedMediaIsNotSnapshotted | 3 passed (job 510) |
| Undo: Snapshot read off the main actor | Tests/ClippyTests/KeyboardAndHistoryFixTests.swift | KeyboardAndHistoryFixTests.testSnapshotsAreReadOffTheMainActor | 1 passed (job 510) |
| Hotkeys: Paste-stack and global paste hotkeys, DB error | Tests/ClippyTests/PasteFeedbackTests.swift | PasteFeedbackTests.testHotkeyLookupDistinguishesADatabaseErrorFromAnEmptyHistory; IntegrationAppRegistryTests.testPasteStackNextHotKeyActionIsUniqueAndUnbound | 2 passed (job 510) |
| Hotkeys: Chords, conflicts, persistence | Tests/ClippyTests/HotKeyChordTests.swift | HotKeyChordTests.testEncodeDecodeRoundTrip; HotKeyChordTests.testKnownConflictsAreDetected; HotKeyChordTests.testCenterRejectsDuplicateAcrossActionsAndSystemChords | 3 passed (job 510) |
| Hotkeys: Panel default on a new install and after an update | Tests/ClippyTests/PanelShortcutDefaultTests.swift | PanelShortcutDefaultTests.testNewInstallGetsTheNewDefaultAndKeepsItOnLaterLaunches; PanelShortcutDefaultTests.testUpdateKeepsTheOldDefaultOfSomeoneWhoNeverChangedIt; PanelShortcutDefaultTests.testUpdateLeavesARecordedShortcutUntouched (+6 more); real app: ci/shortcut-upgrade-check.sh | 9 passed (run 51219173077); real app: 7 launches as expected on macOS 27, 4 of them after running the released 3.0.0 |
| Hotkeys: Shortcut shared with other apps is explained | Tests/ClippyTests/PanelShortcutDefaultTests.swift | PanelShortcutDefaultTests.testMessageNamesTheOtherUseAndTheWayOut; PanelShortcutDefaultTests.testMessageOnlyOffersResetWhereThereIsADefault; PanelHarnessTests.testSharedShortcutIsExplainedUntilReset (+2 more) | 5 passed (run 51219173077) |

## Paste

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Paste: Paste selected clip (plain or rich) | Tests/ClippyTests/PasteServiceTests.swift | PasteServiceTests.testMissingAccessibilityDegradesToCopyOnly; PasteProfileDecisionTests.testTerminalsGetPlainOnEveryTextRoute; PasteFeedbackTests.testCleanPasteIsSilentAndEveryFailureHasItsOwnWording | 3 passed (job 510) |
| Paste: Result banner (failed, copied-only, hidden-panel toast) | Tests/ClippyTests/PasteFeedbackTests.swift | PasteFeedbackTests.testConnectedServiceDeliversAFailedPasteToTheBanner; PasteFeedbackTests.testCopiedOnlyBecauseAccessibilityIsOffSaysSoAndHowToGrantIt; PasteFeedbackTests.testHiddenPanelGetsAToastInsteadOfAnUnseenBanner | 3 passed (job 510) |
| Paste: Send as Keystrokes | Tests/ClippyTests/PasteFeedbackTests.swift | PasteFeedbackTests.testSendAsKeystrokesWithoutAccessibilityTouchesNothingAndTellsTheUser; PasteFeedbackTests.testPreflightChecksTrustAndText | 2 passed (job 510) |
| Paste: Cancel typing with Escape | Tests/ClippyTests/PasteFeedbackTests.swift | PasteFeedbackTests.testEscapeStopsTyping | 1 passed (job 510) |
| Paste: Rich read failure pastes plain text | Tests/ClippyTests/PasteFeedbackTests.swift | PasteFeedbackTests.testRichContentReadFailurePastesPlainTextAndSaysSo; PasteFeedbackTests.testNoFormattingNoticeWhenPlainTextWasAskedFor; PasteProfileDecisionTests.testRichOverrideWinsExceptForExplicitPlainHotkey | 3 passed (job 510) |
| Paste: Image paste to clipboard | Tests/ClippyTests/PasteFeedbackTests.swift | PasteFeedbackTests.testUnwritableImageFailsBeforeTheClipboardIsCleared; PasteFeedbackTests.testFailedImageWriteRestoresThePreviousClipboard; PasteServiceTests.testMissingImageBytesFailWithoutKeystrokeOrClobberingTheClipboard | 3 passed (job 510) |
| Paste: Stored-file fallback reads injected media store | Tests/ClippyTests/PasteFeedbackTests.swift | PasteFeedbackTests.testStoredFileFallbackReadsTheInjectedMediaStore | 1 passed (job 510) |
| Paste: File clip paste (copy or move) | Tests/ClippyTests/PasteServiceTests.swift | PasteServiceTests.testMoveKeystrokeIsOnlySentToFinder; ClipFileStorageTests.testStoreFileCopiesBytesIntoMediaStore | 2 passed (job 510) |
| Paste: Activation wait, pasteboard privacy | Tests/ClippyTests/PasteServiceTests.swift | PasteServiceTests.testActivationWaiterCompletesOnNotificationAndOnTimeout; PasteServiceTests.testTargetNeverActivatingTimesOutWithoutKeystroke; PasteServiceTests.testPrivacyAccessReportsAllowedOnAScratchPasteboard | 3 passed (job 510) |
| Paste stack: FIFO, LIFO, reorder, refuse sensitive | Tests/ClippyTests/PasteStackTests.swift | PasteStackTests.testFIFOPopsOldestFirst; PasteStackTests.testLIFOPopsNewestFirst; PasteStackTests.testSensitiveClipsAreRefusedWithReason | 3 passed (job 510) |
| Paste stack: Keeps item until a paste is delivered | Tests/ClippyTests/PasteFeedbackTests.swift | PasteFeedbackTests.testPasteStackKeepsTheItemUntilAPasteWasDelivered | 1 passed (job 510) |
| Paste: Append clipboard to clip | Tests/ClippyTests/ClipAppendPolicyTests.swift | ClipAppendPolicyTests.testAppendsInsideWindowFromSameApp; ClipAppendPolicyTests.testSensitiveAndDisabledAndRecopyInsert; PasteFeedbackTests.testAppendRefusalsAreTyped | 3 passed (job 510) |
| Paste: Merge selected clips | Tests/ClippyTests/PasteFeedbackTests.swift | PasteFeedbackTests.testMergeRefusalsAreTypedAndHaveMessages; PasteFeedbackTests.testMergeSelectedSavesTheMergedClip; PasteFeedbackTests.testMergeReportsLeftOutSensitiveClipsAndSaveFailure | 3 passed (job 510) |
| Paste: Palette Paste and multi-select paste | Tests/ClippyTests/CategoryBehaviorFixTests.swift | CategoryBehaviorFixTests.testPalettePasteTargetsTheWholeSelection | 1 passed (job 510) |
| Paste: Cmd+Return and Cmd+R in search field | Tests/ClippyTests/KeyboardAndHistoryFixTests.swift | KeyboardAndHistoryFixTests.testCommandRenameAndReturnAreGuardedBySource | 1 passed (job 510) |
| Paste: Combined and sequence paste | Tests/ClippyTests/PasteServiceTests.swift | PasteServiceTests.testMissingImageBytesFailWithoutKeystrokeOrClobberingTheClipboard; RemainingDefectTests.testPasteCombinedTellsTheUserHowManyClipsWereSkipped; RemainingDefectTests.testSequencePastesEveryClipInOrderThenReportsPasted (+1 more) | 4 passed (job 510) |
| Transforms: Text transforms | Tests/ClippyTests/TextTransformTests.swift | TextTransformTests.testCaseTransforms; TextTransformTests.testEncodings; TextTransformTests.testHashes | 3 passed (job 510) |
| Transforms: Chains and regex capture | Tests/ClippyTests/TransformChainTests.swift | TransformChainTests.testCompositionRunsInOrder; TransformChainTests.testFailureStopsAtStep; TransformChainTests.testRegexCaptureGroupsAndSafetyCaps | 3 passed (job 510) |

## Categories and sidebar

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Categories: Create, rename, validate | Tests/ClippyTests/CategoryTests.swift | CategoryTests.testCategoryCRUDAndMembership; DataLayerDatabaseTests.testCreateAndRenameCategoryRejectDuplicatesAndEmptyNames; DataLayerStoreTests.testExistingNamesExcludesTheCategoryBeingRenamed | 3 passed (job 510) |
| Categories: New category from a clip (single-category mode) | Tests/ClippyTests/CategoryBehaviorFixTests.swift | CategoryBehaviorFixTests.testNewCategoryFromClipFilesThroughSingleCategoryMode | 1 passed (job 510) |
| Categories: File clip into a category | Tests/ClippyTests/DataIntegrityTests.swift | DataIntegrityTests.testFileClipMovesInOneStepAndLeavesOtherCategories; DataIntegrityTests.testDeletingACategoryKeepsItsClipsThroughTheNextCapture | 2 passed (job 510) |
| Categories: Delete category and undo | Tests/ClippyTests/CategoryBehaviorFixTests.swift | CategoryBehaviorFixTests.testFailedCategoryDeleteRecordsNoUndoAndSurfacesTheError; CategoryBehaviorFixTests.testSuccessfulCategoryDeleteIsUndoable; CategoryBehaviorFixTests.testFailedUndoKeepsTheEntryForARetry | 3 passed (job 510) |
| Categories: Category reorder and undo (no-op drop) | Tests/ClippyTests/SidebarBehaviorTests.swift | SidebarBehaviorTests.testReorderUndoRestoresOriginalOrder; ClipDatabaseReorderTests.testMoveCategoryPersistsSortOrder; CategoryBehaviorFixTests.testNoOpReorderIsDetected | 3 passed (job 510) |
| Sidebar: Keys Up, Down, Return, Tab, Delete | Tests/ClippyTests/FeatureCoverageTests.swift | SidebarKeyCommandTests.testDownArrowMovesFocusToTheNextRowAndUpArrowToThePreviousOne; SidebarKeyCommandTests.testArrowsClampAtTheEndsAndStartAtTheFirstRowWhenNothingIsFocused; SidebarKeyCommandTests.testReturnActivatesTheFocusedRow (+4 more) | 7 passed (job 510) |
| Sidebar: Space activates focused row | Tests/ClippyTests/FeatureCoverageTests.swift | SidebarKeyCommandTests.testSpaceActivatesTheFocusedRowLikeReturn; SidebarKeyCommandTests.testCommandZUndoesOnlyWhenThereIsSomethingToUndo | 2 passed (job 510) |
| Sidebar: Cmd+Z category undo | Tests/ClippyTests/CategoryBehaviorFixTests.swift | CategoryBehaviorFixTests.testCommandZIsTheSidebarUndoShortcut | 1 passed (job 510) |
| Sidebar: Counts, auto-collapse, width | Tests/ClippyTests/SidebarCountsCacheTests.swift | SidebarCountsCacheTests.testSnapshotMatchesOldComputation; SidebarBehaviorTests.testAutoCollapseUsesBreakpointAndExplicitCollapse; SidebarBehaviorTests.testHistoryCountMatchesUnfiledClips | 3 passed (job 510) |

## Clip editing and translation

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Clip edit: Rename (Cmd+R) | Tests/ClippyTests/CategoryBehaviorFixTests.swift | CategoryBehaviorFixTests.testFailedClipRenamePublishesAMessage; RenameOutcomeTests.testEmptyClears; PanelInteractionPolicyTests.testDuplicateRenameCancelsOnFocusLossButRejectsOnReturn | 3 passed (job 510) |
| Clip edit: Edit text (save, conflict, drafts) | Tests/ClippyTests/ClipEditorSupportTests.swift | ClipEditorSupportTests.testSaveWritesTextAndTitleTogether; ClipEditorSupportTests.testConflictEvaluation; ClipEditorSupportTests.testDraftRoundTripReplacesPerClipAndRemoves | 3 passed (job 510) |
| Clip edit: Edit gating (Cmd+E, menu, sensitive) | Tests/ClippyTests/KeyboardAndHistoryFixTests.swift | KeyboardAndHistoryFixTests.testEditIsOfferedOnlyForNonSensitiveTextClips; CategoryBehaviorFixTests.testContextMenuOffersNoEditForSensitiveText | 2 passed (job 510) |
| Clip edit: Rich text editor, RTF/HTML export | Tests/ClippyTests/EditorRichExportTests.swift | EditorRichExportTests.testSaveRichWritesRTFAndDropsHTML; EditorRichExportTests.testRTFRoundTripKeepsTextAndBold; EditorRichExportTests.testSanitizeHTMLRemovesNetworkAndScriptVectors | 3 passed (job 510) |
| Clip edit: Code editor, syntax highlight, indent | Tests/ClippyTests/CodeEditorTests.swift | CodeEditorTests.testBracketMatching; CodeEditorTests.testShiftLinesIndentAndOutdent; EditorGrammarTests.testSQL | 3 passed (job 510) |
| Clip edit: Image edit (rotate, flip, crop) | Tests/ClippyTests/ImageEditingTests.swift | ImageEditingTests.testRotate90SwapsDimensions; ImageEditingTests.testCropClampsAndResizes; ImageCropMathTests.testApplyingRatioKeepsCenterAndFitsBounds (+9 more) | 12 passed (job 510) |
| Clip edit: Image zoom | Tests/ClippyTests/ImageZoomMathTests.swift | ImageZoomMathTests.testFitScaleShrinksLargeImagesByLimitingAxis; ImageZoomMathTests.testZoomStepsClampToRange | 2 passed (job 510) |
| Clip edit: Edit saved in the image app returns to the clip | Tests/ClippyTests/ImageViewerTests.swift | ImageViewerTests.testEditSavedInTheImageAppUpdatesTheClip | 1 passed (v2.4.5 local run) |
| Clip edit: External editor for text clips | Tests/ClippyTests/ExternalEditorSessionTests.swift | ExternalEditorSessionTests.testStartWritesFileAndArmsWatcher; ExternalEditorSessionTests.testBurstOfEventsIsDebouncedIntoOneWrite; ExternalEditorSessionTests.testPushFromAppReportsWriteFailure | 3 passed (job 510) |
| Translate: Translate clip, sensitive gate | Tests/ClippyTests/TranslationSupportTests.swift | TranslationSupportTests.testGateRefusesSensitiveUntilConfirmedAndEmpty; TranslationSupportTests.testDetectionAndSameLanguage; TranslationSupportTests.testLanguageMappingHandlesChineseScriptsAndUndetermined | 3 passed (job 510) |

## Snippets, scripts and 1Password

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Snippets: Trigger matching | Tests/ClippyTests/TriggerMatcherTests.swift | TriggerMatcherTests.testDelimiterModeExpandsOnSpaceReturnTab; TriggerMatcherTests.testImmediateMode; TriggerMatcherTests.testLongestMatchWins | 3 passed (job 510) |
| Snippets: Expansion (key tap, text replace) | Tests/ClippyTests/FeatureCoverageTests.swift | SnippetExpansionTests.testTypingATriggerDeletesTheAbbreviationAndTypesTheBody; SnippetExpansionTests.testDelimiterModeAlsoDeletesTheDelimiterThatCommittedTheTrigger; SnippetExpansionTests.testCursorPlaceholderMovesTheCaretBackByTheTextAfterIt (+6 more) | 9 passed (job 510) |
| Snippets: Store (persist, quarantine, import/export) | Tests/ClippyTests/SnippetStoreTests.swift | SnippetStoreTests.testRoundTripPersistsAllFields; SnippetStoreTests.testCorruptFileIsQuarantinedNotOverwritten; SnippetStoreTests.testImportExportSkipsDuplicateAbbreviations | 3 passed (job 510) |
| Snippets: Templates (dates, clipboard, fields) | Tests/ClippyTests/SnippetTemplateTests.swift | SnippetTemplateTests.testDatesUseInjectedClock; SnippetTemplateTests.testFillFieldsOrderedAndDeduplicated; SnippetTemplateTests.testCursorOffsetCountsCharactersFromEnd | 3 passed (job 510) |
| Snippets: Snippets pane | Tests/ClippyTests/PanelHarnessTests.swift | PanelHarnessTests.testSettingsPaneScreenshots | 1 passed (job 078/498/510/558) |
| Scripts: Run: args, env, stdin, timeout, cancel | Tests/ClippyTests/ScriptsRunnerTests.swift | ScriptsRunnerTests.testTimeoutStopsSleepWithSigterm; ScriptsRunnerTests.testCancelEscalatesAndReportsCancelled; ScriptsRunnerTests.testGrandchildInTheProcessGroupIsKilledWithTheScript | 3 passed (job 510) |
| Scripts: Output and clip I/O | Tests/ClippyTests/ScriptTests.swift | ScriptRunnerTests.testRunsAndCapturesStdout; ScriptRunnerTests.testReceivesClipOnStdin; ScriptsPanelTests.testInsertTextClipCreatesRow | 3 passed (job 510) |
| Scripts: Library, quarantine, history, disabled | Tests/ClippyTests/ScriptsModelTests.swift | ScriptsModelTests.testStoreQuarantinesBadEntryInsteadOfLosingEverything; DisabledScriptTests.testDisabledScriptDoesNotRun | 2 passed (job 510) |
| Scripts: External editor | Tests/ClippyTests/FeatureCoverageTests.swift | ScriptExternalEditorTests.testOpenWritesThePrivateTempFileAndLaunchesTheEditorOnIt; ScriptExternalEditorTests.testOpenReportsFailureWhenNoEditorCouldBeLaunched; ScriptExternalEditorTests.testReopeningReusesTheSameFileInsteadOfWritingANewOne (+2 more) | 5 passed (job 510) |
| Scripts: Sandbox (deny writes, network) | Tests/ClippyTests/SandboxProfileTests.swift | SandboxProfileTests.testDefaultProfileDeniesEverythingAndHasNoNetworkRule; SandboxIntegrationTests.testWriteOutsideScratchIsDenied; SandboxIntegrationTests.testNetworkConnectIsDeniedByDefaultButAllowedWhenRequested | 3 passed (job 510) |
| 1Password: Lookup and create secret | Tests/ClippyTests/OnePasswordViewModelTests.swift | OnePasswordViewModelTests.testCreateSecretSendsValueOnStdinNeverInArgv; OnePasswordViewModelTests.testReadyWhenItemsReturned; OnePasswordItemDetailTests.testAPICredential_fieldsWithoutSections (+26 more) | 29 passed (job 510) |

## AI and intelligence

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Intelligence: Semantic search (opt-in, embeddings, only when no keyword hit) | Tests/ClippyTests/SemanticGatingTests.swift | SemanticGatingTests.testAvailabilityRequiresOptInThenAssets; EmbeddingCacheTests.testRoundTripAcrossInstances; SearchRelevanceTests.testSemanticPassNeverReordersOrPadsKeywordResults | 3 passed (v2.4.5 local run) |
| Intelligence: Related-clip suggestions and feedback | Tests/ClippyTests/SuggestionEngineTests.swift | SuggestionEngineTests.testRelatedClipOutranksUnrelated; SuggestionPaneLogicTests.testFeedbackActionsAffectEngineAndUndo; SuggestionDismissalsTests.testNeverSuggestRemovesClipFromRankAndRelated | 3 passed (job 510) |
| Intelligence: Second-stage rerank | Tests/ClippyTests/SuggestionSecondStageTests.swift | SuggestionSecondStageTests.testStageNeverInvokedWhenDisabled; SuggestionSecondStageTests.testTimeoutFallsBackToBaseRanking | 2 passed (job 510) |
| Intelligence: Auto-file suggestions | Tests/ClippyTests/AutoFileTests.swift | AutoFileTests.testSuggesterSkipsSensitiveDismissedAndNeverFilesItself; AutoFileTests.testDismissalIsPerPairAndReversible | 2 passed (job 510) |
| Intelligence: Screen context reader | Tests/ClippyTests/ContextReaderStatsTests.swift | ContextReaderStatsTests.testThreeConsecutiveTimeoutsSkipForTenMinutes | 1 passed (job 510) |
| AI: Run action (prompt render, dispositions) | Tests/ClippyTests/AIEngineTests.swift | AIServiceRunActionTests.testRunActionSendsRenderedPromptToProvider; AIServiceRunActionTests.testRunActionCopyToClipboardMapsToCorrectKind; AIActionTemplateTests.testBuildPromptSubstitutesClipAndInstruction | 3 passed (job 510) |
| AI: Custom and built-in actions | Tests/ClippyTests/AIActionModifiedTests.swift | AIActionModifiedTests.testShippedBuiltInsAreNotModified; AIActionStoreTests.testAddAndDeleteCustomAction; AIActionEditorSupportTests.testInsertingPlacesVariableOnOwnLine | 3 passed (job 510) |
| AI: Title and category suggestion | Tests/ClippyTests/AITests.swift | AITests.testSuggestTitleSendsSystemAndUserAndSanitizes; AITests.testSuggestCategoryMapsBackToProvidedName; AITests.testSuggestCategoryReturnsNilOnNone | 3 passed (job 510) |
| AI: Rewrite and diff preview | Tests/ClippyTests/AITests.swift | AITests.testRewriteIncludesInstructionInPrompt; AIStreamingLogicTests.testWordDiffMarksOnlyChangedWords; AIStreamingLogicTests.testDiffIsShownOnlyForInPlaceRewrites | 3 passed (job 510) |
| AI: Assistant chat, tool loop, confirmations | Tests/ClippyTests/AIAssistantViewModelTests.swift | AIAssistantViewModelTests.testToolTurnIsRecordedStructurallyAndReplayed; AIAssistantViewModelTests.testPendingConfirmationIsDeniedOnStop; AIAgentLoopTests.testConfirmationDeniedToolDoesNotRun | 3 passed (job 510) |
| AI: Streaming and interruption | Tests/ClippyTests/AIStreamingLogicTests.swift | AIStreamingLogicTests.testOpenAIStreamReportsUsage; AIAssistantViewModelTests.testInterruptedReplyPreservesPartialTextAndRetryDoesNotReplayIt; StreamParserTests.testAllConformToStreamParser (+10 more) | 13 passed (job 510) |
| AI: Providers, keychain, migration | Tests/ClippyTests/AIProviderStoreTests.swift | AIProviderStoreTests.testMigratesOpenAIAndCopiesKey; AIProviderStoreTests.testKeychainDeniedIsReportedNotMissing; URLNormalizerTests.testTable | 3 passed (job 510) |
| AI: Model catalog and pricing | Tests/ClippyTests/ModelCatalogTests.swift | ModelCatalogTests.testRealOllamaTagsAndShow; ModelCatalogTests.testRealOpenRouterPricing; ModelCatalogTests.testAnthropicPaginationAndCapabilities | 3 passed (job 510) |
| AI: Web search tool | Tests/ClippyTests/AIEngineTests.swift | WebSearchToolTests.testParsesRedirectAndEntities; WebSearchToolTests.testExecuteFormatsInjectedResults; WebSearchToolTests.testExecuteRequiresQuery | 3 passed (job 510) |
| AI: Apple Intelligence provider | Tests/ClippyTests/AppleIntelligenceProviderTests.swift | AppleIntelligenceProviderTests.testEmptyHistoryFlattensToEmptyString; AppleIntelligenceProviderTests.testMultiTurnHistoryIsLabelled; AppleIntelligenceProviderTests.testSingleTurnIsPassedThroughVerbatim | 3 passed (job 510) |

## Settings, onboarding and updates

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Login: Launch at login | Tests/ClippyTests/FeatureCoverageTests.swift | LaunchAtLoginTests.testEnablingRegistersTheLoginItem; LaunchAtLoginTests.testEnablingWhenAlreadyEnabledDoesNotRegisterAgain; LaunchAtLoginTests.testDisablingUnregistersAnEnabledOrPendingApprovalItem (+4 more) | 7 passed (job 510) |
| Managed: Forced (MDM) settings | Tests/ClippyTests/ManagedPreferencesTests.swift | ManagedPreferencesTests.testForcedKeyMakesAISwitchSetterANoOp; ManagedPreferencesTests.testForcedMcpEnabledRejectsWriteWithoutEmittingIt; SettingsShellLogicTests.testForcedStateDisablesAndLocks | 3 passed (job 510) |
| Updates: Sparkle update check | Tests/ClippyTests/FeatureCoverageTests.swift | UpdateCheckModelTests.testButtonStartsExactlyOneUpdateCheck; UpdateCheckModelTests.testButtonIsDisabledWhileTheUpdaterCannotCheck | 2 passed (job 510) |
| Onboarding: Steps, skip, versioned re-show | Tests/ClippyTests/OnboardingModelTests.swift | OnboardingModelTests.testStepOrderAndAdvance; OnboardingModelTests.testSkipAllFinishesAndMarksRemainingSkippable; OnboardingModelTests.testOlderCompletedVersionRetriggersOnboarding (+1 more) | 4 passed (job 510) |
| Settings: Pane registry and sidebar (14 panes) | Tests/ClippyTests/SettingsStructureTests.swift | SettingsStructureTests.testSidebarSectionsAndPanesInOrder; SettingsStructureTests.testLegacyPaneIdsMapToTheirNewHome; SettingsShellLogicTests.testSidebarSectionsCoverEveryPaneOnce | 3 passed (job 510) |
| Settings: Search jump | Tests/ClippyTests/SettingsShellLogicTests.swift | SettingsShellLogicTests.testExactTitleOutranksPrefixAndKeyword; SettingsShellLogicTests.testKeywordFindsRowAndBlankQueryReturnsNothing; SettingsStructureTests.testSearchEntriesForFoldedPanesPointAtTheNewPane | 3 passed (job 510) |
| Settings: Pane control keys (reset and export scope) | Tests/ClippyTests/SettingsStructureTests.swift | SettingsStructureTests.testEveryKeyBelongsToExactlyOnePane; SettingsStructureTests.testKeysFollowTheirControls; SettingsAndSecurityFixTests.testEveryControlKeyIsListedByThePaneThatShowsIt | 3 passed (job 510) |
| Settings: Reset This Pane action | Tests/ClippyTests/FeatureCoverageTests.swift | SettingsResetPaneTests.testResettingAPaneRemovesExactlyThatPanesKeysFromItsSuite; SettingsResetPaneTests.testResettingAPaneLeavesManagedKeysAlone; SettingsResetPaneTests.testResettingAPaneRefreshesTheObservedMirrorsToDefaults (+1 more) | 4 passed (job 510) |
| Settings: Lazy mount and pane-switch latency | Tests/ClippyTests/PanelHarnessTests+LatencyMeasure.swift | SettingsLatencyHarnessTests.testLatencySettingsPaneSwitches; SettingsLatencyHarnessTests.testLatencySettingsDetailVariants; SettingsKeyboardHarnessTests.testSettingsKeyboardJourney | 3 passed (job 078/510/558) |
| Settings: Slow pane loads off the main thread, cached once, refreshed per visit | Tests/ClippyTests/SettingsPaneCostTests.swift | SettingsPaneCostTests.testActivationHookRunsOnEveryActivation; SettingsPaneCostTests.testOCRLanguageListLoadIsCachedForTheProcess; SettingsPaneCostTests.testOnceCacheComputesOnceAndReturnsTheSameValue (+4 more) | 6 passed, 1 skipped (job 510); skipped: needs CLIPPY_UI_HARNESS=1 |
| Settings: Pane screenshots (all panes) | Tests/ClippyTests/PanelHarnessTests.swift | PanelHarnessTests.testSettingsPaneScreenshots | 1 passed (job 078/498/510/558) |

## Security

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Audit: Hash chain verify, export, CSV | Tests/ClippyTests/AuditLogTests.swift | AuditLogTests.testChainVerifiesAndFirstLineAnchorsToGenesis; AuditLogTests.testExportMergesStreamsAndEscapesCSV; SettingsAndSecurityFixTests.testAuditExportReportsEntriesItCouldNotRead | 3 passed (job 510) |
| Retention: Preview, apply, TTL rules | Tests/ClippyTests/RetentionServiceTests.swift | RetentionServiceTests.testPreviewListsOnlyExpiredClipsAndDoesNotDelete; RetentionServiceTests.testApplyDeletesExpiredAndWritesAuditWithIDsOnly; RetentionServiceTests.testPinnedClipsSurviveUnlessRuleIncludesThem | 3 passed (job 510) |
| Retention: Rule save, toggles, scheduled run | Tests/ClippyTests/SettingsAndSecurityFixTests.swift | SettingsAndSecurityFixTests.testFailedEncodeNeverClearsStoredRules; SettingsAndSecurityFixTests.testRetentionTogglesDoNotSwallowRefusedEdits; SettingsAndSecurityFixTests.testScheduledRunReportsClipsItCouldNotDeleteOnce | 3 passed (job 510) |
| App Lock: Enable, lock, unlock, idle relock | Tests/ClippyTests/AppLockTests.swift | AppLockTests.testStartsLockedWhenEnabledAndUnlockedWhenDisabled; AppLockTests.testIdleTimeoutRelocksAndActivityResetsTheClock; AppLockTests.testSuccessfulAuthenticationUnlocks | 3 passed (job 510) |
| App Lock: Lock on enable, failure reasons | Tests/ClippyTests/SettingsAndSecurityFixTests.swift | SettingsAndSecurityFixTests.testEnablingAppLockLocksImmediately; SettingsAndSecurityFixTests.testNoPasscodeIsExplainedInsteadOfFailedOrCancelled; SettingsAndSecurityFixTests.testLockScreenShowsTheReasonTheAttemptFailed | 3 passed (job 510) |

## Storage, backup and sync

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Data: Clear history | Tests/ClippyTests/DataIntegrityTests.swift | DataIntegrityTests.testClearHistoryKeepsMediaAFiledClipStillUses | 1 passed (job 510) |
| iCloud: Sync, download wait, two-Mac convergence | Tests/ClippyTests/DataLayerSyncTests.swift | DataLayerSyncTests.testTwoMacsConvergeThroughTheSharedPackage; DataLayerSyncTests.testWaitTimesOutInsteadOfLettingACallerWriteOverAnUndownloadedItem; ICloudSyncTests.testForcedSyncWritesArchivePackageWithoutCrashing | 3 passed (job 510) |
| Export: Archive package and TOML round trip | Tests/ClippyTests/ClippyArchiveTests.swift | ClippyArchiveTests.testExportImportRoundTrip; DataLayerArchiveTests.testPackageRoundTripCarriesImagesAndFileClipsToAnotherDatabase; DataLayerArchiveTests.testImportRejectsTraversalAndAbsoluteMediaPaths | 3 passed (job 510) |
| Export: Import rollback | Tests/ClippyTests/DataLayerDatabaseTests.swift | DataLayerDatabaseTests.testFailedImportRollsBackEverything | 1 passed (job 510) |
| Export: Sensitive clips left out | Tests/ClippyTests/SensitiveExportTests.swift | SensitiveExportTests.testSensitiveClipsAreLeftOutOfTheExportByDefault; SensitiveExportTests.testFullBackupCanIncludeSensitiveClipsExplicitly | 2 passed (job 510) |
| Backup: Database backup and restore | Tests/ClippyTests/DataLayerDatabaseTests.swift | DataLayerDatabaseTests.testBackupThenRestoreBringsDeletedClipsBack; DataLayerDatabaseTests.testRestoreRefusesACorruptSnapshotAndLeavesLiveDataAlone | 2 passed (job 510) |
| Export: Settings preferences file | Tests/ClippyTests/SettingsShellLogicTests.swift | SettingsShellLogicTests.testExportExcludesSecretsAndUnknownKeys; SettingsShellLogicTests.testImportRejectsUnknownSecretAndManagedKeys; SettingsShellLogicTests.testRoundTripPreservesTypes | 3 passed (job 510) |
| Storage: Ceiling and eviction | Tests/ClippyTests/DataLayerDatabaseTests.swift | DataLayerDatabaseTests.testCeilingEvictsOldestButNeverPinnedOrCategorizedClips; EvictionTests.testCapEvictionSkipsCategorizedClips; DataLayerStoreTests.testStoreWarnsAtNinetyPercentOfTheConfiguredCeiling | 3 passed (job 510) |
| Storage: Media orphan sweep | Tests/ClippyTests/MediaStoreTests.swift | MediaStoreTests.testSweepOrphansRemovesOnlyUnreferencedFiles; SettingsAndSecurityFixTests.testFailedSweepKeepsTheOrphanCountAndNamesTheCause | 2 passed (job 510) |
| Storage: Storage usage display | Tests/ClippyTests/SettingsAndSecurityFixTests.swift | SettingsAndSecurityFixTests.testStorageUsageFailureIsShownNotBlank; SettingsPaneCostTests.testStorageUsageLoadRunsOffTheMainThread | 2 passed (job 510) |
| Upgrade: Migrations and upgrade safety | Tests/ClippyTests/UpgradeSafetyTests.swift | UpgradeSafetyTests.testPreV12DatabaseIsBackedUpThenMigratedWithRowsAndBlobsIntact; ClipTitleTests.testV4MigrationUpgradePathFromV3; BlobsLastMigrationTests.testBlobsLastMigrationKeepsEveryRow | 3 passed (job 510) |
| Store: Window loader and lazy rich content | Tests/ClippyTests/ClipWindowLoaderTests.swift | ClipWindowLoaderTests.testOnlyChangedRowsAreDecoded; LazyRichContentTests.testPlainClipIsNeverMarkedOmitted; LazyRichContentTests.testUndoDeleteOfALightClipRestoresBlobs | 3 passed (job 510) |
| Store: Title display, relative time | Tests/ClippyTests/ClipTitleTests.swift | ClipTitleTests.testDisplayTitleUsesUserTitleWhenSet; RelativeTimeTests.testJustCreatedReadsAsNow | 2 passed (job 510) |
| Store: Write-error surfacing | Tests/ClippyTests/StoreErrorSurfacingTests.swift | StoreErrorSurfacingTests.testFailedBackgroundWriteIsPublishedOnce; StoreErrorSurfacingTests.testReplaceClipReportsFailureAndSuccess; StoreErrorSurfacingTests.testUndoReportsCategoryRestoreFailures | 3 passed (job 510) |

## MCP and automation

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| MCP: Server start, stop, restart | Tests/ClippyTests/McpLifecycleTests.swift | McpLifecycleTests.testStartLaunchesOnceAndSecondStartIsANoOp; McpLifecycleTests.testStopEscalatesToKillWhenTheChildIgnoresTerminate; McpLifecycleTests.testRestartStopsTheOldChildBeforeLaunchingTheNewOne | 3 passed (job 510) |
| MCP: Port validation | Tests/ClippyTests/McpServerControllerTests.swift | McpServerControllerTests.testMcpPortClampsToValidRangeOnWrite; McpServerControllerTests.testIsPortFreeRejectsOutOfRangePortsWithoutCrashing | 2 passed (job 510) |
| MCP: Bearer token | Tests/ClippyTests/McpTokenTests.swift | McpTokenTests.testFirstUseGeneratesAndPersistsTokenInStore; McpTokenTests.testRotateReplacesTokenAndPersistsIt; McpTokenTests.testStoreFailureSurfacesInsteadOfReturningAnUnpersistedToken | 3 passed (job 510) |
| MCP: Client install, remove, preview | Tests/ClippyTests/McpInstallServiceTests.swift | McpInstallServiceTests.testInstallIsIdempotent; McpInstallServiceTests.testUnparseableConfigIsRefusedBackedUpAndLeftByteIdentical; McpInstallServiceTests.testPreviewDoesNotWriteAndMasksTheToken | 3 passed (job 510) |
| MCP: Resync on port change | Tests/ClippyTests/McpInstallServiceTests.swift | McpInstallServiceTests.testResyncRewritesOnlyInstalledClientsWithTheNewPort | 1 passed (job 510) |
| MCP: Audit stream | Tests/ClippyTests/AuditLogTests.swift | AuditLogTests.testMcpStreamIsVerifiedAndTamperingWithItIsDetected | 1 passed (job 510) |
| CLI: clippy command-line arguments | Tests/ClippyTests/CLIArgumentsTests.swift | CLIArgumentsTests.testCommands; CLIArgumentsTests.testOptions; CLIArgumentsTests.testCLIAddURLIsAcceptedByApp | 3 passed (job 510) |
| URL: clippy:// scheme | Tests/ClippyTests/URLSchemeTests.swift | URLSchemeTests.testValidActions; URLSchemeTests.testRejections; URLSchemeTests.testConfirmationPolicy | 3 passed (job 510) |
| App Intents: Search, latest, add (query mapping) | Tests/ClippyTests/IntentQueryMapperTests.swift | IntentQueryMapperTests.testGrammarPassThroughAndNormalization; IntentQueryMapperTests.testSensitiveExclusion; IntentQueryMapperTests.testLimitClamp | 3 passed (job 510) |

## Performance

| Feature | Where (file) | Test(s) | CI result |
|---|---|---|---|
| Performance: Panel open, scroll, typing latency | Tests/ClippyTests/PanelHarnessTests.swift | PanelHarnessTests.testPerfPanelOpenAndScroll; PanelHarnessTests.testLatencySearchTyping; PerfBenchmarkTests.testBenchmarksOn10kClips (+8 more) | 11 passed (job 078/510/558) |
| Performance: Sampled phase timings (panel open and close, typing, Settings panes) | Tests/ClippyTests/PanelHarnessTests.swift | PanelHarnessTests.testSampledPanelOpenClose; PanelHarnessTests.testSampledSearchTypingAndDelete; SettingsLatencyHarnessTests.testSampledSettingsPaneCycle (+1 more) | 4 passed (job 078/510/558) |
| Performance: Settings open timing (cold and warm opens, each pane's first visit) | Tests/ClippyTests/SettingsOpenTimingTests.swift | SettingsOpenTimingTests.testSettingsOpenPhases; SettingsOpenTimingTests.testSettingsPaneFirstVisits | 2 skipped (job 510); skipped: needs CLIPPY_UI_HARNESS=1 Runs only in the dispatch-only A/B job; last run: 47264492193 (12 rounds, both runners, success). |

## Defects fixed in this branch

Fix commit 63f52a5 (fix: make broken paste, category, keyboard and settings operations work) added the fix tests listed here; the commit for each fix is taken from the test file's introducing commit, not from a per-line blame. Ids are from the explorer inventories (43ed, fb8a, 6721, 4718) in .atlas/.run/board/reports/. Inventory rows not listed (43ed A12, A19, A23; fb8a A7, A11, A13-A17, A19) have no pinning test and are not claimed fixed. Rows 2.4.4 R1-R5 and K1 were found while testing every feature for 2.4.4; K1 was a CI flake on macOS 26 (run 47176724067, job 144540493459); its test failed on the code before 4b06cf5 (run 47204268729, job 144604034283: Escape hid the panel and the palette stayed).

| Id | Defect | Fix commit | Test | CI result |
|---|---|---|---|---|
| 43ed A1 | Paste failure and copy-only results never reached the banner (PasteService.onResult unassigned) | 63f52a5 | PasteFeedbackTests.testConnectedServiceDeliversAFailedPasteToTheBanner | passed (510) |
| 43ed A2 | Send as Keystrokes without Accessibility typed nothing and overwrote the clipboard silently | 63f52a5 | PasteFeedbackTests.testSendAsKeystrokesWithoutAccessibilityTouchesNothingAndTellsTheUser | passed (510) |
| 43ed A3 | cancelTyping() had no caller, a running typing run could not be stopped | 63f52a5 | PasteFeedbackTests.testEscapeStopsTyping | passed (510) |
| 43ed A4 | Pin label used any category membership but toggle only changed the starter category | 63f52a5 | CategoryBehaviorFixTests.testUnpinLeavesEveryCategoryAndPinJoinsTheStarter | passed (510) |
| 43ed A5 | Older history past 300 rows had no UI path to load more | 63f52a5 | KeyboardAndHistoryFixTests.testRequestOlderPageAppendsPagesUntilTheOldestClip | passed (510) |
| 43ed A6 | New Category from a clip bypassed single-category mode | 63f52a5 | CategoryBehaviorFixTests.testNewCategoryFromClipFilesThroughSingleCategoryMode | passed (510) |
| 43ed A7 | Category delete recorded undo before the delete and kept it on failure | 63f52a5 | CategoryBehaviorFixTests.testFailedCategoryDeleteRecordsNoUndoAndSurfacesTheError | passed (510) |
| 43ed A8 | Sidebar documented Cmd+Z but the key handler had no Z case | 63f52a5 | CategoryBehaviorFixTests.testCommandZIsTheSidebarUndoShortcut | passed (510) |
| 43ed A9 | Sidebar documented Space to activate a row but the key handler had no space case | 63f52a5; pinned in a606426 | SidebarKeyCommandTests.testSpaceActivatesTheFocusedRowLikeReturn | passed (510) |
| 43ed A10 | Clip rename failure was swallowed, field closed with no message | 63f52a5 | CategoryBehaviorFixTests.testFailedClipRenamePublishesAMessage | passed (510) |
| 43ed A11 | Undo delete showed success before the write and dropped the batch on failure | 63f52a5 | KeyboardAndHistoryFixTests.testFailedUndoPutsTheBatchBack | passed (510) |
| 43ed A13 | Rich-content read failure pasted plain text with no notice | 63f52a5 | PasteFeedbackTests.testRichContentReadFailurePastesPlainTextAndSaysSo | passed (510) |
| 43ed A14 | Image paste cleared the pasteboard before setData could fail | 63f52a5 | PasteFeedbackTests.testUnwritableImageFailsBeforeTheClipboardIsCleared | passed (510) |
| 43ed A15 | File-paste fallback used ClipDatabase.shared.media instead of the injected store | 63f52a5 | PasteFeedbackTests.testStoredFileFallbackReadsTheInjectedMediaStore | passed (510) |
| 43ed A16 | Append and merge refusals and DB errors were swallowed (try?) | 63f52a5 | PasteFeedbackTests.testMergeRefusalsAreTypedAndHaveMessages; PasteFeedbackTests.testAppendRefusalsAreTyped | passed (510) |
| 43ed A17 | Context menu offered Edit for sensitive clips that cards hide | 63f52a5 | CategoryBehaviorFixTests.testContextMenuOffersNoEditForSensitiveText | passed (510) |
| 43ed A18 | Palette Paste used only selectedClip, Return pastes the whole selection | 63f52a5 | CategoryBehaviorFixTests.testPalettePasteTargetsTheWholeSelection | passed (510) |
| 43ed A20 | Category reorder recorded an undo entry for a no-op drop | 63f52a5 | CategoryBehaviorFixTests.testNoOpReorderIsDetected | passed (510) |
| 43ed A21 | Optimistic clip reorder never rolled back on a failed write | 63f52a5 | CategoryBehaviorFixTests.testFailedClipReorderRestoresThePreviousOrder | passed (510) |
| 43ed A22 | Cmd+R and Return renamed the selected clip while typing in the search field | 63f52a5 | KeyboardAndHistoryFixTests.testCommandRenameAndReturnAreGuardedBySource | passed (510) |
| 43ed A24 | Global paste hotkeys hid a DB error behind try? | 63f52a5 | PasteFeedbackTests.testHotkeyLookupDistinguishesADatabaseErrorFromAnEmptyHistory | passed (510) |
| fb8a A1 | Undo snapshot of a partial batch did not say how many clips can be undone | 63f52a5 | KeyboardAndHistoryFixTests.testBatchWithPartialSnapshotSaysHowManyCanBeUndone | passed (510) |
| fb8a A2 | Failed undo popped the batch and did not put it back | 63f52a5 | KeyboardAndHistoryFixTests.testFailedUndoPutsTheBatchBack | passed (510) |
| fb8a A3 | Failed delete left an undo step for clips that still exist | 63f52a5 | KeyboardAndHistoryFixTests.testFailedDeleteLeavesNoUndoStep | passed (510) |
| fb8a A4 | Undo snapshots read blobs on the main actor | 63f52a5 | KeyboardAndHistoryFixTests.testSnapshotsAreReadOffTheMainActor | passed (510) |
| fb8a A5 | Append clipboard returned a Bool nobody read, refusals gave no message | 63f52a5 | PasteFeedbackTests.testAppendRefusalsAreTyped | passed (510) |
| fb8a A6 | Merge dropped sensitive clips and swallowed save errors | 63f52a5 | PasteFeedbackTests.testMergeReportsLeftOutSensitiveClipsAndSaveFailure | passed (510) |
| fb8a A8, A9 | Category undo recreated duplicates and dropped the entry when recreate failed | 63f52a5 | CategoryBehaviorFixTests.testFailedUndoKeepsTheEntryForARetry | passed (510) |
| fb8a A10 | Older-history load finishing after reset re-appended its rows | 63f52a5 | KeyboardAndHistoryFixTests.testLoadFinishingAfterResetDropsItsResults | passed (510) |
| fb8a A12 | Paste stack consumed an item on a copy-only result | 63f52a5 | PasteFeedbackTests.testPasteStackKeepsTheItemUntilAPasteWasDelivered | passed (510) |
| fb8a A18 | Cmd+R fired in the search field | 63f52a5 | KeyboardAndHistoryFixTests.testCommandRenameAndReturnAreGuardedBySource | passed (510) |
| fb8a A20 | Delete alert said too large when the snapshot read failed | 63f52a5 | KeyboardAndHistoryFixTests.testSnapshotSeparatesTooLargeFromUnreadable | passed (510) |
| 6721 A | Orphan AppSettings accessors and writes with no reader | 63f52a5 | SettingsAndSecurityFixTests.testDeadAccessorsAndWritesAreGone | passed (510) |
| 6721 B | Persisted keys missing from the pane key lists (Reset, Export, Import skipped them) | 63f52a5 | SettingsAndSecurityFixTests.testEveryControlKeyIsListedByThePaneThatShowsIt | passed (510) |
| 6721 C | Enabling App Lock did not lock | 63f52a5 | SettingsAndSecurityFixTests.testEnablingAppLockLocksImmediately | passed (510) |
| 6721 C | Retention rule encode failure wrote nil and cleared all rules | 63f52a5 | SettingsAndSecurityFixTests.testFailedEncodeNeverClearsStoredRules | passed (510) |
| 6721 C | Failed media sweep reset the orphan count and dropped the cause | 63f52a5 | SettingsAndSecurityFixTests.testFailedSweepKeepsTheOrphanCountAndNamesTheCause | passed (510) |
| 6721 C | Storage usage failure showed a blank | 63f52a5 | SettingsAndSecurityFixTests.testStorageUsageFailureIsShownNotBlank | passed (510) |
| 6721 C | Audit export dropped unreadable entries but reported a clean count | 63f52a5 | SettingsAndSecurityFixTests.testAuditExportReportsEntriesItCouldNotRead | passed (510) |
| 4718 | App Lock test with no passcode said failed or cancelled | 63f52a5 | SettingsAndSecurityFixTests.testNoPasscodeIsExplainedInsteadOfFailedOrCancelled | passed (510) |
| 2.4.4 R1 | Context menu and card rename did not release list focus like Cmd+R | 6200b9c | RemainingDefectTests.testRenameBeginReleasesPanelFocus | passed (510) |
| 2.4.4 R2 | Move Here promised a move in every app; a paste outside Finder did not say it was a copy | 6200b9c | RemainingDefectTests.testMoveHereTitleDoesNotPromiseAMoveEverywhere; RemainingDefectTests.testMoveOutsideFinderTellsTheUserItWasACopy | passed (510) |
| 2.4.4 R3 | Crash drafts dropped formatting-only edits | 6200b9c | RemainingDefectTests.testFormattingOnlyEditProducesADraftWithItsRTF; RemainingDefectTests.testDraftRTFSurvivesEncodingAndOldDraftsStillDecode | passed (510) |
| 2.4.4 R4 | Combined paste did not say how many non-text or blank clips it left out | 6200b9c | RemainingDefectTests.testSkippedCountAndNoteCoverImagesAndBlanks; RemainingDefectTests.testPasteCombinedTellsTheUserHowManyClipsWereSkipped | passed (510) |
| 2.4.4 R5 | Sequence paste had no test and left the wrong clip on the clipboard when the target never activated | 6200b9c | RemainingDefectTests.testSequencePastesEveryClipInOrderThenReportsPasted; RemainingDefectTests.testEmptySequenceFailsWithNothingToPasteAndSendsNothing; RemainingDefectTests.testSequenceStopsAtAClipThatCannotBeWrittenAndReportsWhy; RemainingDefectTests.testSequenceStopsWhenTheActiveAppChangesMidway; RemainingDefectTests.testSequenceThatNeverActivatesTheTargetLeavesTheFirstClipOnTheClipboard | passed (510) |
| 2.4.4 K1 | Escape did nothing while the actions palette was open but its field had no focus (CI flake on macOS 26), and keys that reached the list while the palette was open acted on the list | 123d6cf, 4b06cf5 | PanelHarnessTests.testPaletteClosesOnEscapeWhenItsFieldLacksFocus; KeyboardPoliciesTests.testPanelPaletteStateRoutesEscapeOnlyWhileOpen; KeyboardPoliciesTests.testPaletteKeyRouting | passed (078,510,558); passed (510) |

Defect rows: 46. Pinning tests passed 56, failed 0, skipped 0, not run 0.
