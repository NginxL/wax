import AppKit
import XCTest

@testable import Spotiglass

/// The verdicts `scripts/latency-test.sh` and CI rely on (#656).
final class InteractionLatencyTests: XCTestCase {
    private typealias Measurement = InteractionLatency.Measurement

    // MARK: - Fade frames per display refresh (#937)

    private static let refresh60 = 1.0 / 60

    /// Two short passes with no sleep between them that land in one refresh: the probe used to
    /// time them as two frames under budget, though together they miss the refresh.
    func testTwoPassesInOneRefreshAddUp() {
        var frames = InteractionLatency.RefreshFrames(deadline: 100.0, period: Self.refresh60)
        frames.add(passStartedAt: 100.001, seconds: 0.010)
        frames.add(passStartedAt: 100.011, seconds: 0.009)
        XCTAssertEqual(frames.all.count, 1)
        XCTAssertEqual(frames.all[0], 19, accuracy: 0.001)
        XCTAssertFalse(fadeFrames(frames.all).isWithinBudget)
    }

    /// A pass that overran the refresh it started in leaves the next one already due, so the main
    /// thread doesn't sleep before the next pass. Summing passes without a sleep between them made
    /// those two one 28 ms frame; they are two refreshes' work.
    func testAPassThatOverranIsNotAddedToTheNextRefresh() {
        var frames = InteractionLatency.RefreshFrames(deadline: 100.0, period: Self.refresh60)
        frames.add(passStartedAt: 100.002, seconds: 0.020)  // commits at 100.022, in the next refresh
        frames.add(passStartedAt: 100.022, seconds: 0.008)  // starts right after it, no sleep
        frames.add(passStartedAt: 100.034, seconds: 0.003)  // after a sleep, one refresh further on
        XCTAssertEqual(frames.all.count, 3)
        XCTAssertEqual(frames.all[0], 20, accuracy: 0.001)
        XCTAssertEqual(frames.all[1], 8, accuracy: 0.001)
        XCTAssertEqual(frames.all[2], 3, accuracy: 0.001)
    }

    /// Refreshes follow the display link's deadline, not round numbers: a pass right after a
    /// deadline starts the next refresh, one right before it still belongs to that one.
    func testRefreshesFollowTheDisplayLinksDeadline() {
        let deadline = 250.0042
        var frames = InteractionLatency.RefreshFrames(deadline: deadline, period: Self.refresh60)
        frames.add(passStartedAt: deadline - 0.004, seconds: 0.003)
        frames.add(passStartedAt: deadline - 0.0005, seconds: 0.0004)
        frames.add(passStartedAt: deadline + 0.0005, seconds: 0.006)
        frames.add(passStartedAt: deadline + 0.010, seconds: 0.005)
        XCTAssertEqual(frames.all.count, 2)
        XCTAssertEqual(frames.all[0], 3.4, accuracy: 0.001)
        XCTAssertEqual(frames.all[1], 11, accuracy: 0.001)
        XCTAssertTrue(fadeFrames(frames.all).isWithinBudget)
    }

    private func fadeFrames(_ slowest: [Double]) -> Measurement {
        Measurement(
            id: "lyrics.toggle.frames",
            title: "fade",
            milliseconds: Array(repeating: slowest.max() ?? 0, count: 8),
            timedOut: 0,
            problems: [],
            budgetMilliseconds: 1000 * Self.refresh60
        )
    }

    func testProbeIsOffInANormalLaunch() {
        XCTAssertNil(InteractionLatency.reportURL(in: [:], screenshotModeActive: false))
        // Asked for, but not in screenshot mode: it would press keys in someone's real library.
        XCTAssertNil(
            InteractionLatency.reportURL(in: ["WAX_LATENCY_PROBE": "/tmp/report.json"], screenshotModeActive: false)
        )
        XCTAssertNil(InteractionLatency.reportURL(in: [:], screenshotModeActive: true))
    }

    func testProbeWritesWhereTheScriptAsks() {
        XCTAssertEqual(
            InteractionLatency.reportURL(in: ["WAX_LATENCY_PROBE": "/tmp/wax/report.json"], screenshotModeActive: true),
            URL(fileURLWithPath: "/tmp/wax/report.json")
        )
        // A relative path would land wherever the app happened to start.
        XCTAssertNil(InteractionLatency.reportURL(in: ["WAX_LATENCY_PROBE": "report.json"], screenshotModeActive: true))
    }

    /// The times my work Mac logged for play/pause before #645 was fixed: 50-610 ms per press.
    func testPlayPauseTimesFrom645FailTheBudget() {
        let before645 = Measurement(
            id: "playback.toggle.key", title: "Space", milliseconds: [52, 610, 140, 95, 71, 88, 230], timedOut: 0
        )
        XCTAssertFalse(before645.isWithinBudget)
        XCTAssertEqual(before645.median, 95)
        XCTAssertEqual(before645.gated, 230)
    }

    /// One stalled frame on a shared CI machine is dropped; a second slow try fails.
    func testOneSlowTryIsForgivenButNotTwo() {
        let oneStall = Measurement(id: "a", title: "a", milliseconds: [31, 33, 30, 97, 32, 34, 31], timedOut: 0)
        XCTAssertTrue(oneStall.isWithinBudget)
        XCTAssertEqual(oneStall.gated, 34)

        let twoStalls = Measurement(id: "a", title: "a", milliseconds: [31, 33, 61, 97, 32, 34, 31], timedOut: 0)
        XCTAssertFalse(twoStalls.isWithinBudget)
        XCTAssertEqual(twoStalls.gated, 61)
    }

    func testExactlyTheBudgetPasses() {
        XCTAssertTrue(Measurement(id: "a", title: "a", milliseconds: [50, 50, 50], timedOut: 0).isWithinBudget)
        XCTAssertFalse(Measurement(id: "a", title: "a", milliseconds: [50.1, 50.1, 50.1], timedOut: 0).isWithinBudget)
    }

    /// A press that never shows counts as the slowest try: one is forgiven like a stall, two fail.
    func testAnInteractionThatNeverShowedCountsAsTheSlowestTry() {
        let once = Measurement(id: "a", title: "a", milliseconds: [20, 21, 22, 20, 21, 20, 21], timedOut: 1)
        XCTAssertTrue(once.isWithinBudget)
        XCTAssertEqual(once.gated, 22)
        let twice = Measurement(id: "a", title: "a", milliseconds: [20, 21, 22, 20, 21, 20], timedOut: 2)
        XCTAssertFalse(twice.isWithinBudget)
        let never = Measurement(id: "a", title: "a", milliseconds: [], timedOut: 8)
        XCTAssertFalse(never.isWithinBudget)
        XCTAssertNil(never.median)
    }

    /// The long playlist right after it opened on my Mac: 60 rows of its 1000 songs, too few for
    /// the first long-list step to get ready (#864). The steps wait until all of them are there.
    func testTheLongPlaylistIsReadyOnlyOnceItsListHoldsEverySong() {
        XCTAssertFalse(InteractionLatencyProbe.listHoldsWholePlaylist(rows: 60, songs: 1000))
        XCTAssertFalse(InteractionLatencyProbe.listHoldsWholePlaylist(rows: nil, songs: 1000))
        XCTAssertTrue(InteractionLatencyProbe.listHoldsWholePlaylist(rows: 1000, songs: 1000))
        XCTAssertFalse(InteractionLatencyProbe.listHoldsWholePlaylist(rows: 400, songs: nil))
        XCTAssertTrue(InteractionLatencyProbe.listHoldsWholePlaylist(rows: 401, songs: nil))
    }

    func testMedianOfAnEvenCount() {
        XCTAssertEqual(Measurement(id: "a", title: "a", milliseconds: [10, 40, 20, 30], timedOut: 0).median, 25)
    }

    func testAReportWithNothingMeasuredFails() {
        let empty = InteractionLatency.Report(
            appVersion: "1", configuration: "Release", frameMilliseconds: 16.7, measurements: [], setupFailure: nil
        )
        XCTAssertFalse(empty.passes)
        let brokenSetup = InteractionLatency.Report(
            appVersion: "1", configuration: "Release", frameMilliseconds: 16.7,
            measurements: [Measurement(id: "a", title: "a", milliseconds: [10, 10, 10], timedOut: 0)],
            setupFailure: "the library never loaded"
        )
        XCTAssertFalse(brokenSetup.passes)
        XCTAssertEqual(brokenSetup.summaryLines()[1], "setup failed: the library never loaded")
    }

    func testReportRoundTripsAndSaysWhatIsSlow() throws {
        let report = InteractionLatency.Report(
            appVersion: "0.8.62", configuration: "Release", frameMilliseconds: 16.7,
            measurements: [
                Measurement(
                    id: "playback.toggle.key", title: "Space pauses or resumes", milliseconds: [39, 40, 39], timedOut: 0
                ),
                Measurement(
                    id: "palette.open", title: "⌘K opens the command palette", milliseconds: [83, 87, 129], timedOut: 1,
                    problems: ["not shown after 3 s (palette closed)"]
                ),
            ],
            setupFailure: nil
        )
        XCTAssertFalse(report.passes)
        let decoded = try JSONDecoder().decode(InteractionLatency.Report.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(decoded, report)
        let lines = report.summaryLines()
        XCTAssertEqual(lines[0], "Wax 0.8.62 (Release), one frame = 16.7 ms included: over budget")
        XCTAssertTrue(lines[1].hasPrefix("ok   playback.toggle.key"))
        XCTAssertTrue(lines[2].hasPrefix("SLOW palette.open"))
        XCTAssertTrue(lines[2].contains("1 never showed: not shown after 3 s (palette closed)"))
    }

    /// The scrubber on #1185's full run: 8 of 8 tries with "key window none", because a test
    /// run's window on the same Mac had the keyboard. Reported as a setup failure with its own
    /// words, never as a slow interaction (#1195).
    func testTriesWithoutAKeyWindowAreASetupFailureNotASlowInteraction() {
        let lost = "the app had no key window in 8 tries: another app kept the keyboard (key window none)"
        let scrub = Measurement(
            id: "player.scrub", title: "Click in the scrubber", milliseconds: [], timedOut: 0, setupProblem: lost
        )
        XCTAssertFalse(scrub.isWithinBudget)
        let report = InteractionLatency.Report(
            appVersion: "0.8.258", configuration: "Release", frameMilliseconds: 16.7, measurements: [scrub],
            setupFailure: nil
        )
        XCTAssertFalse(report.passes)
        XCTAssertTrue(report.summaryLines()[0].hasSuffix("a check couldn't run: the app had no key window"))
        let line = report.summaryLines()[1]
        XCTAssertTrue(line.hasPrefix("SETUP player.scrub"), line)
        XCTAssertTrue(line.contains("setup failed: \(lost)"), line)
        XCTAssertFalse(line.contains("never showed"), line)

        // Tries done again once the app had its window back count like any other.
        let redone = Measurement(id: "a", title: "a", milliseconds: [20, 21, 22], timedOut: 0, triesRedone: 2)
        XCTAssertTrue(redone.isWithinBudget)
    }

    /// ⌥⌘S, ⌥⌘R, ⌘→ and ⌘[ live only in the menu bar, and SwiftUI's menu bar items ignore a key
    /// made with `NSEvent.keyEvent`: in screenshot mode none of them ever did anything (#677). The
    /// probe's keys are made as the keyboard's are, from a Core Graphics event, on the key that
    /// types each character on this Mac's layout. `scripts/latency-test.sh` checks that the menu
    /// bar answers them.
    @MainActor
    func testProbeKeysAreTheKeyboardsKeys() {
        let keys: [InteractionLatencyProbe.Key] = [.s, .r, .k, .m, .q, .l, .f, .comma]
        for key in keys {
            let code = InteractionLatencyProbe.keyCode(for: key)
            guard
                let down = InteractionLatencyProbe.keyEvent(
                    code: code, [.command, .option], arrow: false, keyDown: true),
                let up = InteractionLatencyProbe.keyEvent(
                    code: code, [.command, .option], arrow: false, keyDown: false)
            else { return XCTFail("no key event for \(key)") }
            XCTAssertNotNil(down.cgEvent)
            XCTAssertEqual(down.type, .keyDown)
            XCTAssertEqual(up.type, .keyUp)
            XCTAssertEqual(down.charactersIgnoringModifiers, key.characters, "\(key) is on another key on this layout")
            XCTAssertEqual(
                down.modifierFlags.intersection([.command, .option, .shift, .control]), [.command, .option])
        }

        let right = InteractionLatencyProbe.keyEvent(
            code: InteractionLatencyProbe.keyCode(for: .rightArrow), [.command], arrow: true, keyDown: true
        )
        XCTAssertEqual(right?.charactersIgnoringModifiers, InteractionLatencyProbe.Key.rightArrow.characters)
        XCTAssertEqual(right?.modifierFlags.intersection([.command, .option, .shift, .control]), [.command])
    }

    /// The menu bar moves a shortcut whose character the layout can't type (Back's ⌘[ is ⌘ö on a
    /// Swiss German keyboard), so the probe looks up the key for the character the item shows.
    @MainActor
    func testProbeFindsTheKeyThatTypesACharacter() {
        for character in ["s", "r", "k", ","] {
            guard let code = InteractionLatencyProbe.keyCode(typing: character) else {
                return XCTFail("no key types \(character)")
            }
            XCTAssertEqual(
                InteractionLatencyProbe.keyEvent(code: code, [], arrow: false, keyDown: true)?
                    .charactersIgnoringModifiers,
                character
            )
        }
        XCTAssertNil(InteractionLatencyProbe.keyCode(typing: "\u{2603}"), "no key types a snowman")
    }

    /// The probe clicks Play or Pause in the player bar only (#680). A Home card or a song row
    /// with a Play button found first in the window would otherwise take the click, and
    /// `playback.toggle.click` would time out instead of timing play/pause.
    @MainActor
    func testPlayPauseIsLookedUpInThePlayerBarOnly() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = content
        // A Home card first in the window, with the same label.
        let page = NSView(frame: NSRect(x: 0, y: 120, width: 800, height: 480))
        let cardPlay = NSButton(frame: NSRect(x: 40, y: 300, width: 44, height: 44))
        cardPlay.setAccessibilityLabel("Play")
        page.addSubview(cardPlay)
        content.addSubview(page)
        // The bar along the bottom, its button inside a group as in the app.
        let bar = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 114))
        let controls = NSView(frame: bar.bounds)
        let barPlay = NSButton(frame: NSRect(x: 380, y: 60, width: 28, height: 28))
        barPlay.setAccessibilityLabel("Play")
        controls.addSubview(barPlay)
        controls.addSubview(ScrubberTrackCanvasView(frame: NSRect(x: 200, y: 20, width: 400, height: 18)))
        bar.addSubview(controls)
        content.addSubview(bar)

        // Where the probe clicks: the middle of the frame it found.
        func clicks(_ frame: NSRect?, _ button: NSButton) -> Bool {
            guard let frame else { return false }
            return window.convertToScreen(button.convert(button.bounds, to: nil)).contains(
                NSPoint(x: frame.midX, y: frame.midY))
        }
        XCTAssertTrue(InteractionLatencyProbe.playerBar(in: content) === bar)
        let frame = try XCTUnwrap(InteractionLatencyProbe.playerBarFrame(in: window, labelledAnyOf: ["Pause", "Play"]))
        XCTAssertTrue(clicks(frame, barPlay))
        // Searched in the whole window, the card comes first.
        XCTAssertTrue(
            clicks(InteractionLatencyProbe.accessibilityFrames(under: content, labelledAnyOf: ["Play"]).first, cardPlay)
        )
    }

    /// `settings.shortcut` (#800) presses ⌃⌥⇧J in the Keyboard page's field for Refresh, the
    /// way the probe makes a key, and waits for the field to show it as key caps. Each try then
    /// puts ⌘R back, or 7 of the 8 tries would find ⌃⌥⇧J already there. The chord must be free:
    /// on a taken one the field asks to replace instead of saving, and the try never shows.
    @MainActor
    func testShortcutStepRecordsItsChordAndPutsTheOldOneBack() throws {
        let store = CommandPaletteKeymapStore(
            settingsStore: SpotiglassSettingsStore(fileURL: makeCommandPaletteTestsTempSettingsURL()))
        let commandID = InteractionLatencyProbe.shortcutStepCommandID
        let before = try XCTUnwrap(store.primaryShortcut(for: commandID), "Refresh has ⌘R by default")
        var conflicts: [String] = []
        let field = HotkeyRecorderField(
            commandID: commandID,
            keymapStore: store,
            onRecordingChange: { _ in },
            onCaptureConflict: { _, other in conflicts.append(other) },
            onApplied: {}
        )
        let coordinator = HotkeyRecorderField.Coordinator(field)
        let view = RecorderKeyContainerView(frame: NSRect(x: 0, y: 0, width: 220, height: 32))
        view.coordinator = coordinator
        let new = try XCTUnwrap(InteractionLatencyProbe.shortcutStepShortcut)
        let chord = InteractionLatencyProbe.shortcutStepChord

        for _ in 0..<2 {
            view.testing_beginKeyCapture()
            XCTAssertTrue(view.isRecording)
            let press = try XCTUnwrap(
                InteractionLatencyProbe.keyEvent(code: chord.code, chord.modifiers, arrow: false, keyDown: true))
            coordinator.handleKeyDown(press, in: view)
            // The field saves it right after the frame that shows it (#815).
            let deadline = Date().addingTimeInterval(2)
            while view.savingShortcut != nil, Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }

            XCTAssertEqual(conflicts, [], "⌃⌥⇧J is taken")
            XCTAssertNil(store.lastError)
            XCTAssertFalse(view.isRecording)
            XCTAssertEqual(view.content, .keys(new.displayChips))
            XCTAssertEqual(store.primaryShortcut(for: commandID), new)

            try InteractionLatencyProbe.restoreShortcut(before, of: commandID, in: store)
            XCTAssertEqual(store.primaryShortcut(for: commandID), before)
            XCTAssertEqual(view.content, .keys(before.displayChips))
        }

        // A command with no shortcut goes back to none.
        try store.clearBinding(commandID: commandID)
        try store.setBinding(commandID: commandID, shortcut: new, replaceConflicting: false)
        try InteractionLatencyProbe.restoreShortcut(nil, of: commandID, in: store)
        XCTAssertNil(store.primaryShortcut(for: commandID))
    }

    /// The probe opens a Settings page by its row in Settings' sidebar, which has no Account row
    /// (#30). Counting Account put Keyboard one row too far down, past the last row, so
    /// `settings.shortcut` never found its page (#800).
    func testSettingsPagesAreClickedByTheirSidebarRow() {
        XCTAssertEqual(SpotiglassSettingsView.sidebarRows, [.equalizer, .appearance, .keyboard])
        XCTAssertFalse(SpotiglassSettingsView.sidebarRows.contains(.account))
    }
}
