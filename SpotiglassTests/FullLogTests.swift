import AppKit
import Foundation
import SwiftUI
import XCTest

@testable import Spotiglass

/// The log holds everything Wax does (#734): no call fails without a line, a blocked main thread
/// says what it was doing, a song change says why, and no secret gets in.
@MainActor
final class FullLogTests: XCTestCase {
    // MARK: - Calls

    /// The error MusicKit's player gives for a song it won't load, with the error beneath it: the
    /// read fails, and the log file has a line with all of it.
    func testAFailingMusicKitCallLeavesALineWithTheWholeError() async throws {
        let marker = "read \(UUID().uuidString)"
        let underlying = NSError(
            domain: "MPErrorDomain", code: 5, userInfo: [NSLocalizedDescriptionKey: "The item is not available"])
        let failure = NSError(
            domain: MusicKitApplicationPlayer.playerErrorDomain,
            code: MusicKitApplicationPlayer.prepareToPlayFailedCode,
            userInfo: [NSLocalizedDescriptionKey: "Failed to prepare to play", NSUnderlyingErrorKey: underlying]
        )

        do {
            _ = try await MusicKitContentSource.logged("library playlists \(marker)") { () async throws -> Int in
                throw failure
            }
            XCTFail("The read must fail")
        } catch {}

        let lines = try SpotiglassLogReader.lines(containing: marker)
        XCTAssertTrue(
            lines.contains { $0.contains("[calls] → #") && $0.contains("MusicKit library playlists") }, "\(lines)")
        let failed = try XCTUnwrap(lines.first { $0.contains("[ERROR] [calls] ← #") }, "\(lines)")
        XCTAssertTrue(failed.contains("MusicKit library playlists \(marker) failed after"), failed)
        XCTAssertTrue(failed.contains("MPMusicPlayerControllerErrorDomain 6: Failed to prepare to play"), failed)
        XCTAssertTrue(failed.contains("underlying: MPErrorDomain 5: The item is not available"), failed)
    }

    /// Offline, an API request fails before any answer: the log file has the request, how long it
    /// took and the error.
    func testAFailingHTTPRequestLeavesALineWithTheWholeError() async throws {
        let marker = UUID().uuidString
        let client: HTTPClient = FailingURLProtocol.session()
        FailingURLProtocol.outcome = .error(URLError(.timedOut))
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player?marker=\(marker)")!)
        request.setValue("Bearer secret-token-\(marker)", forHTTPHeaderField: "Authorization")

        do {
            _ = try await client.data(for: request)
            XCTFail("The request must fail")
        } catch {}

        let lines = try SpotiglassLogReader.lines(containing: marker)
        let failed = try XCTUnwrap(lines.first { $0.contains("[ERROR] [calls] ← #") }, "\(lines)")
        XCTAssertTrue(
            failed.contains("HTTP GET https://api.spotify.com/v1/me/player?marker=\(marker) failed after"), failed)
        XCTAssertTrue(failed.contains("\(NSURLErrorDomain) \(URLError.timedOut.rawValue)"), failed)
        XCTAssertFalse(lines.joined().contains("secret-token"), "A token reached the log: \(lines)")
    }

    /// A server error is an answer, not a thrown error: it still gets an error line with its status.
    func testAnHTTPServerErrorIsLoggedAsAFailure() async throws {
        let marker = UUID().uuidString
        let client: HTTPClient = FailingURLProtocol.session()
        FailingURLProtocol.outcome = .status(503)

        let (_, response) = try await client.data(
            for: URLRequest(url: URL(string: "https://lyrics.example/api/get?m=\(marker)")!))

        XCTAssertEqual(response.statusCode, 503)
        let lines = try SpotiglassLogReader.lines(containing: marker)
        XCTAssertTrue(lines.contains { $0.contains("[ERROR] [calls]") && $0.contains("status 503") }, "\(lines)")
    }

    /// LRCLIB answers 404 for a song it has no lyrics for: an answer, not a failure, so no error
    /// line for every such song.
    func testAnExpectedStatusIsNotLoggedAsAFailure() async throws {
        let marker = UUID().uuidString
        FailingURLProtocol.outcome = .status(404)

        let (_, response) = try await CallLog.http(
            URLRequest(url: URL(string: "https://lyrics.example/api/get-cached?m=\(marker)")!),
            session: FailingURLProtocol.session(),
            expected: [404]
        )

        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 404)
        let lines = try SpotiglassLogReader.lines(containing: marker)
        XCTAssertTrue(
            lines.contains {
                $0.contains("[INFO] [calls] ← #") && $0.contains("done after") && $0.contains("status 404")
            }, "\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("[ERROR]") }, "\(lines)")
    }

    /// Codes, tokens and cookies never reach the log, whatever carries them.
    func testSecretsAreHidden() {
        let text = SpotiglassLog.redactSecrets(
            "GET https://x.test/cb?code=AQB123&state=abc&access_token=xyz refresh_token=r1 Authorization: Bearer abc.def Cookie: sp_dc=1"
        )
        for secret in ["AQB123", "xyz", "r1", "abc.def", "sp_dc"] {
            XCTAssertFalse(text.contains(secret), "\(secret) is in \(text)")
        }
        XCTAssertTrue(text.contains("state=abc"), text)
        // Every cookie in a header, also the ones after a `;` or a joined `, Set-Cookie` (#974).
        let cookies = SpotiglassLog.redactSecrets(
            "Cookie: sp_dc=dcOne; sp_key=keyOne\nSet-Cookie: sp_t=tTwo; Path=/; Expires=Wed, 21 Oct 2026 07:28:00 GMT, sp_dc=dcTwo; Path=/\nAccept: */*"
        )
        for secret in ["dcOne", "keyOne", "tTwo", "dcTwo"] {
            XCTAssertFalse(cookies.contains(secret), "\(secret) is in \(cookies)")
        }
        XCTAssertTrue(cookies.contains("Accept: */*"), cookies)
        // An error's code is no secret.
        let error = SpotiglassLog.redactSecrets(#"Error Domain=NSURLErrorDomain Code=-1001 "The request timed out.""#)
        XCTAssertTrue(error.contains("Code=-1001"), error)
        // Only a code may be a bare number; a numeric password or token is still hidden.
        let numeric = SpotiglassLog.redactSecrets("https://x.test/a?password=1234&token=987654")
        XCTAssertFalse(numeric.contains("1234"), numeric)
        XCTAssertFalse(numeric.contains("987654"), numeric)
    }

    /// A request print inside another error's string field comes out escaped, once or more often
    /// (#778), and a token in a JSON body may carry an escaped slash: the whole value stays hidden.
    func testEscapedHeaderValuesAreHidden() {
        let inputs = [
            #"(detail: "[\"Music-User-Token\": \"AmTokOne\", \"Accept\": \"application/json\"]")"#,
            #"(detail: "outer(detail: \"[\\\"Music-User-Token\\\": \\\"AmTokTwo\\\", \\\"Accept\\\": \\\"x\\\"]\")")"#,
            #"{"music-user-token":"AmTokThree\/restThree"}"#,
        ]
        for input in inputs {
            let text = SpotiglassLog.redactSecrets(input)
            for secret in ["AmTokOne", "AmTokTwo", "AmTokThree", "restThree"] {
                XCTAssertFalse(text.contains(secret), "\(secret) is in \(text)")
            }
            XCTAssertTrue(text.contains("<hidden>"), text)
        }
        let once = SpotiglassLog.redactSecrets(inputs[0])
        XCTAssertTrue(once.contains(#"\"Accept\": \"application/json\""#), once)
    }

    /// MusicKit's request errors print the request with its headers as a dictionary: the user
    /// token in there stays out of the call's line, also when it is the error beneath another.
    func testAMusicKitErrorThatPrintsItsHeadersKeepsTheTokenOut() async throws {
        struct PrintsHeaders: Error, CustomStringConvertible {
            var description: String {
                #"request failed: ["Music-User-Token": "AmUserTok42", "Authorization": "Bearer devTok42", "Accept": "application/json"]"#
            }
        }
        let marker = "read \(UUID().uuidString)"
        let failure = NSError(domain: "MusicKit", code: 1, userInfo: [NSUnderlyingErrorKey: PrintsHeaders()])
        do {
            _ = try await MusicKitContentSource.logged("catalog \(marker)") { () async throws -> Int in throw failure }
            XCTFail("The read must fail")
        } catch {}

        let lines = try SpotiglassLogReader.lines(containing: marker)
        let failed = try XCTUnwrap(lines.first { $0.contains("[ERROR] [calls] ← #") }, "\(lines)")
        XCTAssertTrue(failed.contains("Accept"), failed)
        XCTAssertFalse(failed.contains("AmUserTok42"), failed)
        XCTAssertFalse(failed.contains("devTok42"), failed)
    }

    /// Leaving a page cancels its reads, and MusicKit hands that back as Foundation's
    /// "cancelled": the line says cancelled, and no error line is written for it.
    func testACancelledMusicKitReadIsNotAFailure() async throws {
        let marker = "read \(UUID().uuidString)"
        do {
            _ = try await MusicKitContentSource.logged("recently played \(marker)") { () async throws -> Int in
                throw NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
            }
            XCTFail("The read must fail")
        } catch {}

        let lines = try SpotiglassLogReader.lines(containing: marker)
        XCTAssertTrue(
            lines.contains {
                $0.contains("[INFO] [calls] ← #") && $0.contains("done after") && $0.hasSuffix(": cancelled")
            }, "\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("[ERROR]") }, "\(lines)")
    }

    /// MusicKit's request error prints its whole response, request URL, search text and headers
    /// included. Its line has the status and code and none of the request (#636).
    func testAMusicKitRequestErrorLeavesItsCodeAndNoneOfTheRequest() async throws {
        struct RequestError: MusicRequestErrorFields, CustomStringConvertible {
            let status = 403
            let code = 40300
            let id = "QWERTY"
            let title = "Forbidden"
            let detailText = "Forbidden"
            var description: String {
                #"GET https://api.music.apple.com/v1/catalog/ch/search?term=secret%20search ["Music-User-Token": "AmUserTok42"]"#
            }
        }
        let marker = "read \(UUID().uuidString)"
        do {
            _ = try await MusicKitContentSource.logged("catalog search \(marker)") { () async throws -> Int in
                throw RequestError()
            }
            XCTFail("The read must fail")
        } catch {}

        let failed = try SpotiglassLogReader.lines(containing: marker).filter { $0.contains("[ERROR]") }
        XCTAssertEqual(failed.count, 1, "\(failed)")
        let line = try XCTUnwrap(failed.first)
        XCTAssertTrue(line.contains("HTTP 403 code 40300 id QWERTY: Forbidden"), line)
        for request in ["api.music.apple.com", "secret", "AmUserTok42"] {
            XCTAssertFalse(line.contains(request), "\(request) is in \(line)")
        }
    }

    /// A read made inside another one (an album read loading its tracks) fails both: each read
    /// gets one failure line with the code, not one per level for the same read (#636).
    func testANestedReadThatFailsLeavesOneLinePerRead() async throws {
        let marker = UUID().uuidString
        let failure = NSError(domain: "MusicKit", code: 7, userInfo: [NSLocalizedDescriptionKey: "unavailable"])
        do {
            _ = try await MusicKitContentSource.logged("album \(marker)") { () async throws -> Int in
                try await MusicKitContentSource.logged("album tracks \(marker)") { () async throws -> Int in
                    throw failure
                }
            }
            XCTFail("The read must fail")
        } catch {}

        let failed = try SpotiglassLogReader.lines(containing: marker).filter { $0.contains("[ERROR]") }
        XCTAssertEqual(failed.count, 2, "\(failed)")
        XCTAssertEqual(failed.filter { $0.contains("MusicKit album tracks \(marker) failed") }.count, 1, "\(failed)")
        XCTAssertEqual(failed.filter { $0.contains("MusicKit album \(marker) failed") }.count, 1, "\(failed)")
        XCTAssertTrue(failed.allSatisfy { $0.contains("MusicKit 7: unavailable") }, "\(failed)")
    }

    // MARK: - Interactions

    /// What is typed into a password field never reaches the log, held keys included; other keys
    /// are named.
    func testKeysInAPasswordFieldAreNotNamed() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered,
            defer: false)
        defer { window.close() }
        window.isReleasedWhenClosed = false
        let secure = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 180, height: 24))
        let plain = NSTextField(frame: NSRect(x: 10, y: 34, width: 180, height: 24))
        window.contentView?.addSubview(secure)
        window.contentView?.addSubview(plain)
        func key(_ character: String, repeat isARepeat: Bool = false) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: isARepeat,
                    keyCode: 0
                ))
        }

        XCTAssertTrue(window.makeFirstResponder(secure))
        XCTAssertEqual(InteractionLog.keyLabel(try key("q")), "key in a password field")
        XCTAssertEqual(InteractionLog.keyLabel(try key("q", repeat: true)), "key in a password field")

        XCTAssertTrue(window.makeFirstResponder(plain))
        XCTAssertEqual(InteractionLog.keyLabel(try key("q")), "key Q")
    }

    /// Every kind of input gets its line, naming what it hit (the window, the control, the list
    /// row) and how long until the next frame, written after that frame.
    func testEveryInputGetsALineWithWhatItHit() throws {
        let fixture = InteractionFixture()
        defer { fixture.close() }
        var lines: [String] = []
        // A budget no lookup reaches, so a slow machine can't switch the lookup off mid-test.
        let log = InteractionLog(lookupBudget: 60) { lines.append($0) }
        let window = fixture.window
        // The interactions here would otherwise stay the last one for calls in later tests.
        defer { CallLog.noteInteraction(CallLog.Interaction(id: 0, label: "none", at: 0)) }

        func mouse(_ type: NSEvent.EventType, at point: NSPoint, clicks: Int = 1, ago: TimeInterval = 0) throws
            -> NSEvent
        {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime - ago,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
                ))
        }
        func key(
            _ characters: String, code: UInt16 = 0, flags: NSEvent.ModifierFlags = [], repeat isARepeat: Bool = false
        ) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: isARepeat, keyCode: code
                ))
        }
        func written() -> [String] {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            defer { lines = [] }
            return lines
        }

        log.handle(try mouse(.leftMouseDown, at: fixture.buttonCenter))
        let click = try XCTUnwrap(written().first)
        XCTAssertTrue(click.contains("click in window “Fixture”"), click)
        // What accessibility names under the pointer (a window that isn't on screen has only
        // itself to offer; in the app it is the control, `button “Next track”`).
        XCTAssertTrue(click.contains(" on window “Fixture”"), click)
        XCTAssertTrue(click.contains("; first frame after "), click)
        XCTAssertFalse(click.contains("SLOW"), click)

        log.handle(try mouse(.rightMouseDown, at: fixture.buttonCenter))
        XCTAssertTrue(written().first?.contains("right-click") == true)
        log.handle(try mouse(.otherMouseDown, at: fixture.buttonCenter))
        XCTAssertTrue(written().first?.contains("click (button ") == true)
        log.handle(try mouse(.leftMouseDown, at: fixture.buttonCenter, clicks: 2))
        XCTAssertTrue(written().first?.contains("2x click") == true)

        // A press the app answered more than a second later is marked.
        log.handle(try mouse(.leftMouseDown, at: fixture.buttonCenter, ago: 2))
        XCTAssertTrue(written().first?.contains(" SLOW ") == true)

        // A list row is named by its place in the list.
        log.handle(try mouse(.leftMouseDown, at: fixture.rowPoint(1)))
        let row = try XCTUnwrap(written().first)
        XCTAssertTrue(row.contains("row 2 of 5"), row)

        // A drag: one line when it starts, one at the drop; a plain mouse-up has none.
        log.handle(try mouse(.leftMouseUp, at: fixture.buttonCenter))
        XCTAssertEqual(written(), [])
        log.handle(try mouse(.leftMouseDown, at: fixture.buttonCenter))
        _ = written()
        log.handle(try mouse(.leftMouseDragged, at: fixture.buttonCenter))
        log.handle(try mouse(.leftMouseDragged, at: fixture.rowPoint(3)))
        XCTAssertTrue(written().first?.contains("drag start") == true)
        log.handle(try mouse(.leftMouseUp, at: fixture.rowPoint(3)))
        XCTAssertTrue(written().first?.contains("drag end (drop)") == true)

        // Keys and shortcuts, with the named keys spelled out.
        log.handle(try key("a"))
        XCTAssertTrue(written().first?.contains("key A in window “Fixture”") == true)
        log.handle(try key("k", flags: [.command, .shift, .option, .control]))
        XCTAssertTrue(written().first?.contains("shortcut ⌃⌥⇧⌘K") == true)
        for (code, name) in [
            (36, "Return"), (48, "Tab"), (49, "Space"), (51, "Delete"), (53, "Escape"), (123, "←"), (124, "→"),
            (125, "↓"), (126, "↑"),
        ] {
            log.handle(try key(" ", code: UInt16(code)))
            XCTAssertTrue(written().first?.contains("key \(name) ") == true, name)
        }
        log.handle(try key(""))
        XCTAssertTrue(written().first?.contains("key key 0") == true)
        // A held key: every 10th repeat says it is still held.
        for _ in 0..<10 { log.handle(try key("j", repeat: true)) }
        XCTAssertEqual(written(), ["key J still held (10 repeats)"])

        // Trackpad scrolls start, lift and end; a mouse wheel counts a turn after a pause.
        log.handle(try Self.scroll(phase: 1))
        XCTAssertTrue(written().first?.contains("scroll start") == true)
        log.handle(try Self.scroll(phase: 4))
        XCTAssertEqual(written(), ["scroll fingers lifted"])
        log.handle(try Self.scroll(momentum: 3))
        XCTAssertEqual(written(), ["scroll end (momentum stopped)"])
        log.handle(try Self.scroll(momentum: 3))
        XCTAssertEqual(written(), [])
        log.handle(try Self.scroll())
        XCTAssertTrue(written().first?.contains("scroll (mouse wheel)") == true)
        log.handle(try Self.scroll())
        XCTAssertEqual(written(), [], "A wheel still turning is the same scroll")
    }

    /// A click on a player bar button names the button. Those buttons are SwiftUI's own
    /// accessibility elements (#1053), which answer the accessibility questions without declaring
    /// the protocol, so a lookup that only took declared ones named nothing for them.
    func testAClickOnAPlayerBarButtonNamesIt() async throws {
        AppKitTestSupport.activateAppIfNeeded()
        let window = KeyOffscreenTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 80), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Bar"
        let label = SpotiglassL10n.string("playback.controls.next")
        window.contentView = NSHostingView(
            rootView: PlaybackTransportButton(accessibilityLabel: label, accessibilityHint: label, action: {}) {
                Image(systemName: "forward.fill")
            }
            .frame(width: 120, height: 80))
        window.orderFrontRegardless()
        defer { window.close() }
        await AppKitTestSupport.settle()
        var lines: [String] = []
        let log = InteractionLog(lookupBudget: 60) { lines.append($0) }
        defer { CallLog.noteInteraction(CallLog.Interaction(id: 0, label: "none", at: 0)) }
        let content = try XCTUnwrap(window.contentView)
        let center = content.convert(NSPoint(x: content.bounds.midX, y: content.bounds.midY), to: nil)
        guard Self.readAccessibilityTree(of: window) else {
            throw XCTSkip("The test host has no accessibility API in this environment.")
        }

        let named = await AppKitTestSupport.settle(until: {
            lines = []
            _ = Self.readAccessibilityTree(of: window)
            guard
                let click = NSEvent.mouseEvent(
                    with: .leftMouseDown, location: center, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { return false }
            log.handle(click)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            return lines.first?.contains("on button “\(label)”") == true
        })
        XCTAssertTrue(named, "\(lines)")
    }

    /// Clicks in Settings, as the log of #1191 has them: `row 2 of 3 on  “”` for a sidebar row
    /// and `on scrollarea “”` for a button. The window is the real one, with the real panes: a
    /// click beside a sidebar row's text, one on its text, and one on a button the hit test
    /// stops short of (it answers with the scroll area around the form) each name what was hit.
    func testClicksInSettingsNameTheRowAndTheButton() async throws {
        AppKitTestSupport.activateAppIfNeeded()
        let store = try ViewTestHost.makeSettingsStore()
        try store.mutate { $0.appearance.language = .english }
        let manager = CommandPaletteManager()
        let auth = AuthViewModel(
            settings: SpotifyAuthSettings(defaults: makeEphemeralDefaults()),
            refreshTokenStore: MemoryOnlyRefreshTokenStore()
        )
        // Not started under the test host: it only gives the Account pane its Updates group.
        let sparkle = SparkleUpdaterController()
        let controller = SettingsWindowController(frameAutosaveName: nil, present: { $0.orderBack(nil) })
        controller.show {
            SpotiglassSettingsView(
                keymapStore: manager.keymapStore, settingsStore: store, equalizerEngine: AudioEqualizerEngine(),
                updater: sparkle.updater
            )
            .environmentObject(auth)
        }
        let window = try XCTUnwrap(controller.window)
        defer {
            AppKitTestSupport.closeWindowSafely(window)
            ViewTestHost.tearDownAll()
        }
        await AppKitTestSupport.settle()
        var lines: [String] = []
        let log = InteractionLog(lookupBudget: 60) { lines.append($0) }
        defer { CallLog.noteInteraction(CallLog.Interaction(id: 0, label: "none", at: 0)) }
        guard Self.readAccessibilityTree(of: window) else {
            throw XCTSkip("The test host has no accessibility API in this environment.")
        }

        /// The line for a click at `point`, a place on screen as accessibility gives it.
        func click(at point: @escaping () -> NSPoint?, until done: @escaping (String) -> Bool) async -> String {
            var last = ""
            _ = await AppKitTestSupport.settle(until: {
                lines = []
                guard let onScreen = point(),
                    let event = NSEvent.mouseEvent(
                        with: .leftMouseDown, location: window.convertPoint(fromScreen: onScreen),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                else { return false }
                log.handle(event)
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                last = lines.first ?? ""
                return done(last)
            })
            return last
        }
        let rowText = SpotiglassL10n.string("settings.section.appearance", locale: store.appLocale)

        let besideTheText = await click(
            at: {
                Self.frames(in: window, role: kAXRowRole).dropFirst().first.map { NSPoint(x: $0.maxX - 24, y: $0.midY) }
            },
            until: { $0.contains("“\(rowText)”") })
        XCTAssertTrue(
            besideTheText.contains("click in window “\(window.title)” row 2 of 3 on cell “\(rowText)”;"), besideTheText)

        let onTheText = await click(
            at: {
                Self.frames(in: window, role: kAXStaticTextRole, value: rowText).first.map {
                    NSPoint(x: $0.midX, y: $0.midY)
                }
            },
            until: { $0.contains("“\(rowText)”") })
        XCTAssertTrue(onTheText.contains(" row 2 of 3 on statictext “\(rowText)”;"), onTheText)

        // "-12 dB" beside the preamp slider: the hit test answers with the scroll area for it.
        let lowest = try XCTUnwrap(Self.descriptions(in: window, role: kAXButtonRole).first { $0.hasSuffix("12 dB") })
        let onTheButton = await click(
            at: {
                Self.frames(in: window, role: kAXButtonRole, description: lowest).first.map {
                    NSPoint(x: $0.midX, y: $0.midY)
                }
            },
            until: { $0.contains("button") })
        XCTAssertTrue(onTheButton.contains(" on button “\(lowest)”"), onTheButton)
        // Click #15 of that log: Check for Updates, in the Account pane behind the profile chip.
        let chip = try XCTUnwrap(
            Self.frames(in: window, role: kAXUnknownRole).first, "The profile chip isn't in the accessibility tree")
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let press = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: window.convertPoint(fromScreen: NSPoint(x: chip.midX, y: chip.midY)),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            window.sendEvent(press)
        }
        let check = SpotiglassL10n.string("app.menu.checkForUpdates")
        let onCheckForUpdates = await click(
            at: {
                _ = Self.readAccessibilityTree(of: window)
                return Self.frames(in: window, role: kAXButtonRole, description: check).first.map {
                    NSPoint(x: $0.midX, y: $0.midY)
                }
            },
            until: { $0.contains("button") })
        XCTAssertTrue(onCheckForUpdates.contains(" on button “\(check)”"), onCheckForUpdates)

        for line in [besideTheText, onTheText, onTheButton, onCheckForUpdates] {
            XCTAssertFalse(line.contains(" on  “”"), line)
            XCTAssertFalse(line.contains("scrollarea “”"), line)
        }
    }

    /// The frames, in AppKit's screen coordinates, of the window's accessibility elements with
    /// `role` (and `value` or `description`, when given), in the order VoiceOver reads them.
    private static func frames(
        in window: NSWindow, role: String, value: String? = nil, description: String? = nil
    ) -> [NSRect] {
        elements(in: window, role: role).compactMap { element in
            if let value, attribute(element, kAXValueAttribute) as? String != value { return nil }
            if let description, attribute(element, kAXDescriptionAttribute) as? String != description { return nil }
            var position = CGPoint.zero
            var size = CGSize.zero
            guard let positionValue = attribute(element, kAXPositionAttribute),
                let sizeValue = attribute(element, kAXSizeAttribute),
                CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID()
            else { return nil }
            // The type was checked above.
            AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
            AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
            // Accessibility counts down from the top of the first screen, AppKit up from its bottom.
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            return NSRect(x: position.x, y: top - position.y - size.height, width: size.width, height: size.height)
        }
    }

    private static func descriptions(in window: NSWindow, role: String) -> [String] {
        elements(in: window, role: role).compactMap { attribute($0, kAXDescriptionAttribute) as? String }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func elements(in window: NSWindow, role: String) -> [AXUIElement] {
        let application = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        let windows = attribute(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
        var queue = windows.filter { attribute($0, kAXTitleAttribute) as? String == window.title }
        var found: [AXUIElement] = []
        while !queue.isEmpty {
            let element = queue.removeFirst()
            if attribute(element, kAXRoleAttribute) as? String == role { found.append(element) }
            queue += attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        return found
    }

    /// The window lines of a launch in the log of #1191: eight for the menu bar's copies macOS
    /// keeps per screen, and two for helper windows one point wide. None is a window of Wax's.
    func testMacOSsOwnWindowsGetNoLine() {
        let fixture = InteractionFixture()
        defer { fixture.close() }
        var lines: [String] = []
        let log = InteractionLog(lookupBudget: 60) { lines.append($0) }
        log.start()
        defer { log.stop() }
        let menuBarCopy = NSMenuBarReplicantWindow(
            contentRect: NSRect(x: 0, y: 1410, width: 3440, height: 30), styleMask: [.borderless], backing: .buffered,
            defer: true)
        let untitled = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 32), styleMask: [.borderless], backing: .buffered,
            defer: true)
        untitled.title = "Untitled"
        let nameless = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 32), styleMask: [.borderless], backing: .buffered,
            defer: true)
        for window in [menuBarCopy, untitled, nameless] { window.isReleasedWhenClosed = false }
        let center = NotificationCenter.default

        for window in [menuBarCopy, untitled, nameless] {
            center.post(name: NSWindow.didChangeScreenNotification, object: window)
            center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        XCTAssertEqual(lines, [])

        center.post(name: NSWindow.didChangeScreenNotification, object: fixture.window)
        XCTAssertEqual(lines.count, 1, "\(lines)")
        XCTAssertTrue(
            lines.first?.hasPrefix("window window “Fixture” moved to another screen: 320x") == true, "\(lines)")
    }

    /// Apple Music's player wrote "Starting Spotify playback SDK connect generation=1
    /// timeout=15.0s", "SDK ready deviceID=apple-music-this-mac …" and "Spotify playback SDK
    /// connect command sent generation=1" (#1191). The lines both players share name the
    /// player's own service; Spotify's keep their words.
    func testTheSharedPlayerLinesNameTheirOwnService() {
        typealias Line = PlaybackSessionViewModel.PlayerLine
        let first = PlaybackHostGeneration(rawValue: 1)
        let appleMusic = [
            Line.connecting(.appleMusic, generation: first, timeout: 15),
            Line.ready(.appleMusic, deviceID: "apple-music-this-mac", previous: nil, autoResume: true),
            Line.connectSent(.appleMusic, generation: first),
        ]
        XCTAssertEqual(
            appleMusic,
            [
                "Starting Apple Music player connect generation=1 timeout=15.0s",
                "Apple Music player ready deviceID=apple-music-this-mac previousDeviceID=<nil> autoResumeOnNextReady=true",
                "Apple Music player connect command sent generation=1",
            ])
        XCTAssertFalse(appleMusic.contains { $0.contains("Spotify") || $0.contains("SDK") }, "\(appleMusic)")
        XCTAssertEqual(
            [
                Line.connecting(.spotify, generation: first, timeout: 15),
                Line.ready(.spotify, deviceID: "abc", previous: "old", autoResume: false),
                Line.connectSent(.spotify, generation: first),
            ],
            [
                "Starting Spotify playback SDK connect generation=1 timeout=15.0s",
                "Spotify playback SDK ready deviceID=abc previousDeviceID=old autoResumeOnNextReady=false",
                "Spotify playback SDK connect command sent generation=1",
            ])
    }

    /// Reads the window's whole accessibility tree through the API VoiceOver uses, so SwiftUI has
    /// built its elements, as it has in the app. `false` where the test host has no such API.
    private static func readAccessibilityTree(of window: NSWindow) -> Bool {
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        let application = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        guard let windows = attribute(application, kAXWindowsAttribute) as? [AXUIElement] else { return false }
        var queue = windows.filter { attribute($0, kAXTitleAttribute) as? String == window.title }
        while !queue.isEmpty {
            queue += attribute(queue.removeFirst(), kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        return true
    }

    /// Once looking up the control has gone over its budget three times, it stops for the
    /// session and the lines name only the view under the pointer.
    func testASlowControlLookupSwitchesItselfOff() throws {
        let fixture = InteractionFixture()
        defer { fixture.close() }
        var lines: [String] = []
        // Every lookup counts as over a budget below zero.
        let log = InteractionLog(lookupBudget: -1) { lines.append($0) }
        defer { CallLog.noteInteraction(CallLog.Interaction(id: 0, label: "none", at: 0)) }
        for _ in 0..<4 {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: fixture.buttonCenter, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
            log.handle(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        XCTAssertEqual(lines.filter { $0.hasPrefix("looking up controls took ") }.count, 1, "\(lines)")
        XCTAssertTrue(lines.last?.contains(" on NSButton;") == true, "\(lines)")
    }

    /// Window changes, menu picks and the app coming and going are lines too.
    func testWindowChangesMenuPicksAndTheAppGoingAwayAreLines() throws {
        let fixture = InteractionFixture()
        defer { fixture.close() }
        var lines: [String] = []
        let log = InteractionLog(lookupBudget: 60) { lines.append($0) }
        defer { CallLog.noteInteraction(CallLog.Interaction(id: 0, label: "none", at: 0)) }
        log.start()
        log.start()
        defer { log.stop() }
        let center = NotificationCenter.default

        center.post(name: NSWindow.didEndLiveResizeNotification, object: fixture.window)
        center.post(name: NSApplication.didResignActiveNotification, object: nil)
        let item = NSMenuItem(title: "Next Track", action: nil, keyEquivalent: "")
        center.post(
            name: NSMenu.didSendActionNotification, object: NSMenu(title: "Playback"), userInfo: ["MenuItem": item])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertTrue(lines.contains { $0.hasPrefix("window window “Fixture” resized: 320x") }, "\(lines)")
        XCTAssertTrue(lines.contains("app went to the background"), "\(lines)")
        XCTAssertTrue(lines.contains { $0.contains("menu pick “Next Track” in “Playback”") }, "\(lines)")

        // A window without a title is named by its identifier, else by its kind.
        fixture.window.title = ""
        fixture.window.identifier = NSUserInterfaceItemIdentifier("queue")
        lines = []
        center.post(name: NSWindow.didMiniaturizeNotification, object: fixture.window)
        XCTAssertTrue(lines.first?.hasPrefix("window window queue minimized") == true, "\(lines)")
        fixture.window.identifier = nil
        lines = []
        center.post(name: NSWindow.didDeminiaturizeNotification, object: fixture.window)
        XCTAssertTrue(lines.first?.hasPrefix("window NSWindow restored") == true, "\(lines)")
    }

    /// A trackpad or mouse-wheel scroll event, with the phases macOS gives it.
    private static func scroll(phase: Int64 = 0, momentum: Int64 = 0) throws -> NSEvent {
        let event = try XCTUnwrap(
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -4, wheel2: 0, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        event.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    // MARK: - Resources

    /// Memory and CPU are sampled when something starts to play, and the next sample says how
    /// busy the app was since the last.
    func testResourcesAreSampledWhilePlaying() {
        var lines: [String] = []
        let log = ResourceLog(isEnabled: true) { lines.append($0) }
        let session = NSObject()

        log.session(session, isPlaying: true)
        log.session(session, isPlaying: true)
        XCTAssertEqual(lines.count, 1, "\(lines)")
        XCTAssertTrue(lines[0].hasPrefix("resources while playing: "), lines[0])
        XCTAssertTrue(lines[0].contains(" MB in use (peak "), lines[0])
        XCTAssertTrue(lines[0].hasSuffix("CPU first sample"), lines[0])

        log.sample()
        XCTAssertTrue(lines[1].contains("% of one core over the last "), lines[1])

        log.session(session, isPlaying: false)
        log.session(session, isPlaying: false)
        XCTAssertEqual(lines.count, 2)

        // Under the unit-test host the shared one stays off.
        var offLines: [String] = []
        let off = ResourceLog { offLines.append($0) }
        off.session(session, isPlaying: true)
        XCTAssertEqual(offLines, [])
    }

    /// A call that starts right after a press and takes over a second says the press waited for it.
    func testACallAfterAnInteractionSaysHowLongTheInteractionWaited() async throws {
        var lines: [(Bool, String)] = []
        var clock: TimeInterval = 1_000
        let write = CallLog.write
        let now = CallLog.now
        CallLog.write = { lines.append(($0, $1)) }
        CallLog.now = { clock }
        defer {
            CallLog.write = write
            CallLog.now = now
        }
        CallLog.noteInteraction(CallLog.Interaction(id: 41, label: "click", at: 999.8))

        _ = try await CallLog.run(.musicKit, "player.skipToNextEntry") { () async throws -> Void in clock += 2.5 }

        // Only this call's lines: anything else the test host logs meanwhile doesn't count.
        let mine = lines.filter { $0.1.contains("player.skipToNextEntry") }
        XCTAssertEqual(mine.count, 2, "\(lines)")
        XCTAssertTrue(mine[0].1.contains("(after interaction #41 click)"), mine[0].1)
        XCTAssertTrue(mine[1].1.contains("SLOW: interaction #41 click waited 2.70 s for this"), mine[1].1)
    }

    // MARK: - Hangs
    //
    // These tests block the main thread only for the microseconds their looks take (#853): the
    // watch reads a clock the test moves forward, the test takes the timer's looks itself while
    // the main thread waits on a semaphore, and a hang of any length costs no real time. A real
    // sleep long enough to catch made Xcode take a busy test run's runner for hung.

    /// The "You're up to date" alert, as the log of #1190 has it: Sparkle runs it with
    /// `NSAlert.runModal` from a block on the main queue, so for as long as it is open the main
    /// queue runs nothing else while the alert's own run loop goes on answering clicks. Here a
    /// main-queue block turns the modal run loop by hand for 700 ms of the watch's clock: no line.
    /// Then the loop stops turning for 700 ms with the "alert" still open: that is a real block,
    /// and it gets its line with the stack.
    func testAModalLoopRunFromAMainQueueBlockIsOnlyAHangOnceItStopsTurning() throws {
        let clock = HangClock()
        let lines = HangLines()
        let watch = HangWatch(threshold: 0.25, stillBlockedAfter: 0.4, clock: clock.read, write: lines.append)
        let modal = CFRunLoopMode(RunLoop.Mode.modalPanel.rawValue as CFString)
        let port = Port()
        RunLoop.main.add(port, forMode: .modalPanel)
        defer { port.invalidate() }
        watch.start()
        defer { watch.stop() }

        let closed = expectation(description: "The alert's block returned")
        let ranBehindTheAlert = HangLines()
        let whileItAnswered = HangLines()
        let afterItStalled = HangLines()
        DispatchQueue.main.async {
            DispatchQueue.main.async { ranBehindTheAlert.append("a main-queue block") }
            for _ in 0..<7 {
                Self.blockMainThread {
                    watch.look()
                    clock.advance(0.1)
                }
                CFRunLoopRunInMode(modal, 0, false)
            }
            Self.blockMainThread { watch.look() }
            lines.all.forEach(whileItAnswered.append)

            // Nothing turns the modal loop for 700 ms.
            Self.blockMainThread {
                clock.advance(0.7)
                watch.look()
            }
            CFRunLoopRunInMode(modal, 0, false)
            Self.blockMainThread { watch.look() }
            lines.all.forEach(afterItStalled.append)
            // Read before this block returns and frees the main queue.
            if ranBehindTheAlert.all.isEmpty { ranBehindTheAlert.append("held") }
            closed.fulfill()
        }
        wait(for: [closed], timeout: 10)

        // Otherwise this test replays nothing: the queue has to be held as under Sparkle's alert.
        XCTAssertEqual(ranBehindTheAlert.all.first, "held", "The main queue ran while the modal block was open")
        XCTAssertEqual(whileItAnswered.all, [], "An alert that answers was reported as a blocked main thread")
        let line = try XCTUnwrap(afterItStalled.all.first, "No line for a 700 ms block with the alert open")
        XCTAssertTrue(line.hasPrefix("MAIN THREAD BLOCKED for 700.0 ms"), line)
        XCTAssertTrue(line.contains("main thread stack at 700.0 ms:"), line)
    }

    /// The main thread is blocked for 700 ms: the watch writes one line that says so and shows
    /// where the main thread was stuck.
    func testABlockedMainThreadGetsALineWithItsStack() throws {
        let clock = HangClock()
        let lines = HangLines()
        let watch = HangWatch(threshold: 0.25, clock: clock.read, write: lines.append)
        watch.start()
        defer { watch.stop() }

        Self.blockMainThread {
            watch.look()
            clock.advance(0.7)
            watch.look()
        }

        let line = try XCTUnwrap(Self.firstLine(in: lines), "No line for a 700 ms block")
        XCTAssertTrue(line.hasPrefix("MAIN THREAD BLOCKED for 700.0 ms"), line)
        XCTAssertTrue(line.contains("main thread stack at "), line)
        XCTAssertTrue(line.contains("semaphore_wait"), "The stack must show where it waited: \(line)")
    }

    /// The timer takes the looks by itself: nothing but the clock moves while the main thread is
    /// held, and the line written while it is still blocked comes from the timer's own looks.
    func testTheTimerLooksByItself() throws {
        let clock = HangClock()
        let lines = HangLines()
        let watch = HangWatch(threshold: 0.1, stillBlockedAfter: 0.2, clock: clock.read, write: lines.append)
        watch.start()
        defer { watch.stop() }

        // Held for a few of the timer's 100 ms beats, on a semaphore, not a sleep.
        Self.blockMainThread {
            let deadline = Date().addingTimeInterval(3)
            while lines.all.isEmpty, Date() < deadline {
                clock.advance(0.05)
                usleep(10_000)
            }
        }

        let line = try XCTUnwrap(lines.all.first, "The timer never caught the blocked main thread")
        XCTAssertTrue(line.hasPrefix("MAIN THREAD STILL BLOCKED after "), line)
        XCTAssertTrue(line.contains("semaphore_wait"), "The stack must show where it waited: \(line)")
    }

    /// A hang someone may end by quitting the app: a line comes while it still lasts, and the
    /// usual one when it ends.
    func testALongHangGetsALineWhileItStillLasts() throws {
        let clock = HangClock()
        let lines = HangLines()
        let watch = HangWatch(threshold: 0.1, stillBlockedAfter: 0.4, clock: clock.read, write: lines.append)
        watch.start()
        defer { watch.stop() }

        // The line written while blocked is there before the main thread runs again.
        Self.blockMainThread {
            watch.look()
            clock.advance(0.2)
            watch.look()
            clock.advance(0.3)
            watch.look()
        }
        // The main queue hasn't run since, so the waiting block hasn't either.
        let whileBlocked = lines.all
        XCTAssertEqual(whileBlocked.count, 1, "\(whileBlocked)")
        let line = try XCTUnwrap(whileBlocked.first, "No line while the main thread was blocked")
        XCTAssertTrue(line.hasPrefix("MAIN THREAD STILL BLOCKED after 500.0 ms"), line)
        XCTAssertTrue(line.contains("semaphore_wait"), "The stack must show where it waited: \(line)")

        let deadline = Date().addingTimeInterval(5)
        while lines.all.count < 2, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        let all = lines.all
        XCTAssertEqual(all.count, 2, "\(all)")
        XCTAssertTrue(all.last?.hasPrefix("MAIN THREAD BLOCKED for 500.0 ms") == true, "\(all)")
    }

    /// While Wax isn't the active app the watch looks once a second, and still catches a hang
    /// (at launch, or while a song changes behind other windows); back in front it looks as often
    /// as before.
    func testTheWatchStillCatchesAHangWhileTheAppIsInTheBackground() throws {
        let clock = HangClock()
        let lines = HangLines()
        let watch = HangWatch(threshold: 0.1, backgroundInterval: 0.2, clock: clock.read, write: lines.append)
        watch.start(followingAppActivity: true)
        defer { watch.stop() }
        let center = NotificationCenter.default

        center.post(name: NSApplication.didResignActiveNotification, object: nil)
        XCTAssertEqual(watch.lookInterval, 0.2, "In the background the watch looks at the slower pace")
        Self.blockMainThread {
            watch.look()
            clock.advance(0.3)
            watch.look()
        }
        let background = try XCTUnwrap(Self.firstLine(in: lines), "No line for a hang in the background")
        XCTAssertTrue(background.hasPrefix("MAIN THREAD BLOCKED for 300.0 ms"), background)
        XCTAssertTrue(background.contains("main thread stack at "), background)
        lines.clear()

        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(watch.lookInterval, HangWatch.interval, "Back in front it looks as often as before")
        Self.blockMainThread {
            watch.look()
            clock.advance(0.3)
            watch.look()
        }
        let foreground = try XCTUnwrap(Self.firstLine(in: lines), "No line for a hang in the foreground")
        XCTAssertTrue(foreground.hasPrefix("MAIN THREAD BLOCKED for 300.0 ms"), foreground)
        XCTAssertTrue(foreground.contains("main thread stack at "), foreground)
    }

    /// Holds the main thread on a semaphore while `body` runs on another thread: the watch's block
    /// for the main queue waits until it ends, as it would behind any other work.
    /// `body` starts only once the kernel says the main thread waits, so a stack sample never
    /// lands on its way there.
    private static func blockMainThread(_ body: @escaping @Sendable () -> Void) {
        let done = DispatchSemaphore(value: 0)
        let main = mach_thread_self()
        DispatchQueue.global(qos: .userInitiated).async {
            let deadline = Date().addingTimeInterval(5)
            while !isWaiting(main), Date() < deadline { sched_yield() }
            body()
            done.signal()
        }
        done.wait()
        mach_port_deallocate(mach_task_self_, main)
    }

    private nonisolated static func isWaiting(_ thread: thread_act_t) -> Bool {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS && info.run_state == TH_STATE_WAITING
    }

    /// Lets the main queue run the watch's waiting block, which writes the line for the hang.
    private static func firstLine(in lines: HangLines) -> String? {
        let deadline = Date().addingTimeInterval(5)
        while lines.all.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return lines.all.first
    }

    // MARK: - Song changes

    /// In the background the session doesn't read the player, so the last position can be from
    /// minutes before the song ended by itself: it is counted on from that read, and the change
    /// isn't called MusicKit's own. A song paused at that read stays where it was.
    func testASongThatEndedLongAfterTheLastReadIsNotCalledMusicKitsOwn() {
        typealias Change = AppleMusicSongChange
        let readWhilePlaying = Change.Seen(
            positionMilliseconds: 20_000, durationMilliseconds: 200_000, readAt: 1_000, rate: 1)
        XCTAssertEqual(
            Change.reason(before: readWhilePlaying, command: nil, now: 1_181),
            "the song before ended (3:20.0 of 3:20.0, counted on from a read 181.00 s before)"
        )
        // A read a moment ago is not called out.
        XCTAssertEqual(
            Change.reason(
                before: Change.Seen(
                    positionMilliseconds: 198_000, durationMilliseconds: 200_000, readAt: 1_000, rate: 1), command: nil,
                now: 1_001),
            "the song before ended (3:19.0 of 3:20.0)"
        )
        let readWhilePaused = Change.Seen(
            positionMilliseconds: 20_000, durationMilliseconds: 200_000, readAt: 1_000, rate: 0)
        XCTAssertEqual(
            Change.reason(before: readWhilePaused, command: nil, now: 1_181),
            "MusicKit moved on by itself, no song command sent: the song before stopped at 0:20.0 of 3:20.0"
        )
        // A song moving part way, read 40 s ago at 1:01: still short of its end.
        let partWay = Change.Seen(positionMilliseconds: 61_000, durationMilliseconds: 200_000, readAt: 1_000, rate: 1)
        XCTAssertEqual(
            Change.reason(before: partWay, command: nil, now: 1_040),
            "MusicKit moved on by itself, no song command sent: the song before stopped at 1:41.0 of 3:20.0, counted on from a read 40.00 s before"
        )
    }
}

/// Answers every request with the outcome a test sets.
private final class FailingURLProtocol: URLProtocol {
    enum Outcome {
        case error(Error)
        case status(Int)
    }

    nonisolated(unsafe) static var outcome: Outcome = .error(URLError(.notConnectedToInternet))

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FailingURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        switch Self.outcome {
        case .error(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case .status(let status):
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("unavailable".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

/// Stands in for the copy of the menu bar macOS keeps in every app for each screen: the log
/// tells that window by the name of its class.
private final class NSMenuBarReplicantWindow: NSWindow {}

/// A window with a button and a five-row list, for interaction lines.
@MainActor
private final class InteractionFixture: NSObject, NSTableViewDataSource {
    let window: NSWindow
    private let button: NSButton
    private let table: NSTableView

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Fixture"
        button = NSButton(title: "Next", target: nil, action: nil)
        button.frame = NSRect(x: 10, y: 160, width: 100, height: 30)
        table = NSTableView(frame: NSRect(x: 10, y: 10, width: 300, height: 140))
        super.init()
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("song")))
        table.headerView = nil
        table.rowHeight = 20
        table.dataSource = self
        window.contentView?.addSubview(button)
        window.contentView?.addSubview(table)
        table.reloadData()
        window.contentView?.layoutSubtreeIfNeeded()
    }

    var buttonCenter: NSPoint {
        button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
    }

    func rowPoint(_ row: Int) -> NSPoint {
        let rect = table.rect(ofRow: row)
        return table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    }

    func close() {
        window.close()
    }

    nonisolated func numberOfRows(in tableView: NSTableView) -> Int { 5 }

    nonisolated func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        "Song \(row + 1)"
    }
}

/// The time a test's hang watch reads; only the test moves it.
private final class HangClock: @unchecked Sendable {
    private let lock = NSLock()
    private var now: TimeInterval = 1_000

    var read: @Sendable () -> TimeInterval { { [self] in lock.withLock { now } } }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { now += seconds }
    }
}

/// The lines a test's hang watch wrote.
private final class HangLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    var all: [String] { lock.withLock { lines } }

    func append(_ line: String) {
        lock.withLock { lines.append(line) }
    }

    func clear() {
        lock.withLock { lines = [] }
    }
}
