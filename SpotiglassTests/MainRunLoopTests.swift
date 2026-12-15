import AppKit
import XCTest

@testable import Spotiglass

/// `MainRunLoop.afterThisFrame` is the one way the app holds work for right after the frame it is
/// building (#759). The palette's and the menu bar's old timer-based helpers could run it inside
/// that frame instead: after the run loop handled an event it polls once more before Core
/// Animation commits, and a timer that is due fires in that poll (#815). These replay that.
@MainActor
final class MainRunLoopTests: XCTestCase {
    private var commitStandIn: CFRunLoopObserver?
    /// What the test's input source does when the run loop serves it (its perform can't capture).
    private static var onEvent: (() -> Void)?

    override func tearDown() {
        if let commitStandIn { CFRunLoopObserverInvalidate(commitStandIn) }
        commitStandIn = nil
        super.tearDown()
    }

    /// Counts the frames the main run loop commits, at Core Animation's own place in the pass
    /// (`beforeWaiting`, order 2,000,000).
    private func countCommits(_ onCommit: @escaping () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_000
        ) { _, _ in onCommit() }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        commitStandIn = observer
    }

    /// Runs the main run loop until `condition` holds, without ever leaving it on a timeout: a
    /// run that exits runs the held work too (on its way out), which would hide a missed frame.
    private func run(until condition: @escaping () -> Bool) -> Bool {
        let main = CFRunLoopGetMain()
        let stopper = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, 3_000_000
        ) { _, _ in if condition() { CFRunLoopStop(main) } }
        CFRunLoopAddObserver(main, stopper, .commonModes)
        defer { CFRunLoopObserverInvalidate(stopper) }
        _ = CFRunLoopRunInMode(.defaultMode, mustHappenTimeout, false)
        return condition()
    }

    /// Work held from an event (a run loop source, like a key press) runs after the commit of the
    /// frame that event builds, in that same pass: not in the poll before the commit, and not a
    /// frame later. The old timer helper landed before the commit in some runs of the test
    /// host and not in others, and then on nearly every press; ten presses keep a run that catches
    /// it from passing by luck.
    func testWorkHeldFromAnEventRunsRightAfterThatFramesCommit() {
        var log: [String] = []
        var commits = 0
        countCommits {
            commits += 1
            log.append("commit")
        }
        // An input source, like the one that delivers a key press: after the run loop handled one
        // it polls once more before it commits, which is where a due timer used to fire.
        Self.onEvent = {
            log.append("event")
            let commitsAtTheEvent = commits
            MainRunLoop.afterThisFrame {
                switch commits - commitsAtTheEvent {
                case 0: log.append("work before the commit")
                case 1: log.append("work")
                default: log.append("work a frame late")
                }
            }
            // The rest of the event's own work (a real key press goes on to build the frame).
            // By the time it's done, a timer due at once has come in.
            Thread.sleep(forTimeInterval: 0.005)
        }
        defer { Self.onEvent = nil }
        var context = CFRunLoopSourceContext()
        context.perform = { _ in MainActor.assumeIsolated { MainRunLoopTests.onEvent?() } }
        let event = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context)
        CFRunLoopAddSource(CFRunLoopGetMain(), event, .commonModes)
        defer { CFRunLoopSourceInvalidate(event) }

        for press in 1...10 {
            log.removeAll()
            CFRunLoopSourceSignal(event)
            CFRunLoopWakeUp(CFRunLoopGetMain())
            XCTAssertTrue(run(until: { log.contains { $0.hasPrefix("work") } }), "press \(press): the work never ran")
            let fromTheEvent = Array(log.drop { $0 != "event" }.prefix(3))
            XCTAssertEqual(fromTheEvent, ["event", "commit", "work"], "press \(press): \(log)")
        }
    }

    /// Work that holds more work (the menu bar's titles are updated a frame after the scene's
    /// change is forwarded) gets the next frame's commit, even when nothing else wakes the run
    /// loop for one. A run loop left asleep would only run it when it next exits.
    func testWorkHeldFromHeldWorkRunsAtTheNextCommit() {
        var commits = 0
        countCommits { commits += 1 }
        var outerAt: Int?
        var innerAt: Int?
        MainRunLoop.afterThisFrame {
            outerAt = commits
            MainRunLoop.afterThisFrame { innerAt = commits }
        }

        XCTAssertTrue(run(until: { innerAt != nil }), "the second held work never ran")
        XCTAssertEqual(innerAt.map { $0 - (outerAt ?? 0) }, 1, "it should run right after the next commit")
    }

    /// The alert of Settings' log copy, as it ran before #1190 and as it runs now. Run from a
    /// main-actor job, an alert holds the main queue for as long as its modal loop turns: neither
    /// a main-queue block nor a main-actor task gets in, which is how the player bar stood still
    /// behind it. Run through `outsideTheMainQueue`, the same loop serves both.
    func testAModalLoopOutsideTheMainQueueLetsMainActorWorkThrough() {
        let port = Port()
        RunLoop.main.add(port, forMode: .modalPanel)
        defer { port.invalidate() }

        let held = Arrivals()
        let fromAMainActorJob = expectation(description: "The alert run from a main-actor job closed")
        Task { @MainActor in
            held.all = Self.modalLoop() + ["closed"]
            fromAMainActorJob.fulfill()
        }
        wait(for: [fromAMainActorJob], timeout: 10)
        XCTAssertEqual(held.all, ["closed"], "Something got through a modal loop run from a main-actor job")

        let served = Arrivals()
        let fromTheRunLoop = expectation(description: "The alert run from the run loop closed")
        Task { @MainActor in
            MainRunLoop.outsideTheMainQueue {
                served.all = Self.modalLoop() + ["closed"]
                fromTheRunLoop.fulfill()
            }
        }
        wait(for: [fromTheRunLoop], timeout: 10)
        XCTAssertEqual(served.all.sorted(), ["closed", "main actor", "main queue"])
    }

    /// Stands in for `NSAlert.runModal`: sends work to the main queue and the main actor, turns
    /// the modal run loop and says what got through while it was "open".
    private static func modalLoop() -> [String] {
        let arrivals = Arrivals()
        DispatchQueue.main.async { arrivals.all.append("main queue") }
        Task { @MainActor in arrivals.all.append("main actor") }
        let modal = CFRunLoopMode(RunLoop.Mode.modalPanel.rawValue as CFString)
        for _ in 0..<20 where arrivals.all.count < 2 { CFRunLoopRunInMode(modal, 0, false) }
        return arrivals.all
    }
}

/// What got through while a test's modal loop was open.
@MainActor
private final class Arrivals {
    var all: [String] = []
}
