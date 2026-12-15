import CoreFoundation

enum MainRunLoop {
    /// Runs `work` once, right after Core Animation commits the frame the main run loop is building
    /// now, in the same pass, before the run loop goes to sleep. For work that doesn't change what
    /// this frame shows but costs a render of its own, so it doesn't hold that frame back (#656).
    ///
    /// When exactly: Core Animation commits in a run loop observer at `beforeWaiting`, order
    /// 2,000,000; this one runs at order 2,000,001 of the same `beforeWaiting`, in any common mode
    /// (a menu's or a sheet's tracking loop too). A run of the run loop that returns instead of
    /// sleeping (AppKit's event loop after each event it takes, a nested run ending) runs it on its
    /// way out, also right after Core Animation's commit, which runs on the way out too.
    ///
    /// Not `DispatchQueue.main.async`: the run loop drains the main queue before it commits, so the
    /// work still lands in the frame. Not a zero-interval timer either: after handling an event the
    /// run loop polls once more before it commits, and a timer that is due fires in that poll,
    /// inside the frame. That put a new shortcut's save back into the frame that shows it about one
    /// try in three (#815, #759).
    ///
    /// Work set up from inside such an observer (or from work this helper runs) waits for the next
    /// pass's commit. The run loop is woken for that pass, so it comes at once; with
    /// `wakingTheRunLoop: false` it comes only when something else wakes the run loop, like the
    /// next frame of an animation that is playing (the lyrics' fade paces its follow-ups by that,
    /// #752).
    static func afterThisFrame(wakingTheRunLoop: Bool = true, _ work: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue,
            false,
            2_000_001
        ) { observer, _ in
            CFRunLoopObserverInvalidate(observer)
            MainActor.assumeIsolated { work() }
        }
        let main = CFRunLoopGetMain()
        CFRunLoopAddObserver(main, observer, .commonModes)
        // Set up from inside this `beforeWaiting`, it only runs at the next one, and nothing might
        // wake the run loop for that. One more pass is cheap; the run loop sleeps right after it.
        if wakingTheRunLoop { CFRunLoopWakeUp(main) }
    }

    /// Runs `work` on the main thread from the run loop itself, not from a block on the main
    /// queue. For anything that runs a modal loop (`NSAlert.runModal`): the main queue doesn't
    /// start a second block while one is still running, so a modal run from a main-queue block or
    /// a main-actor job (`MainActor.run`, a `Task`) holds everything Wax sends to the main queue
    /// and the main actor until the alert closes, and the player bar stands still behind it
    /// (#1190). Run from here, the alert's own loop goes on serving the queue.
    static func outsideTheMainQueue(_ work: @escaping @MainActor @Sendable () -> Void) {
        let main = CFRunLoopGetMain()
        CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated { work() }
        }
        CFRunLoopWakeUp(main)
    }
}
