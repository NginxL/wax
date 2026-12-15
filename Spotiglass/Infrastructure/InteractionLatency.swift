import Foundation

/// Every interaction in Wax shows its first visible result within 50 ms (#656). These types hold
/// what the latency probe measures and decide whether a run passes; the probe itself
/// (``InteractionLatencyProbe``) drives the real app.
enum InteractionLatency {
    /// The most any interaction may take, from the input to the first frame that shows it.
    static let budgetMilliseconds = 50.0

    /// Set by `scripts/latency-test.sh` to the file the report is written to. Only read in
    /// screenshot mode, so a normal launch never runs the probe.
    static let environmentKey = "WAX_LATENCY_PROBE"

    /// Where the probe writes its report, or `nil` when the probe isn't on. Screenshot mode must be
    /// on too: the probe presses keys and clicks in the window, which only the sample library may
    /// see.
    static func reportURL(in environment: [String: String], screenshotModeActive: Bool) -> URL? {
        guard screenshotModeActive,
            let path = environment[environmentKey],
            path.hasPrefix("/")
        else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// The main thread's work during an animation, added up per display refresh (#937). Core
    /// Animation commits once per run loop pass, and a pass isn't a refresh: two short passes can
    /// share one refresh and together miss it. Each pass counts towards the refresh it started in,
    /// so those two add up, while a pass that overran into the next refresh stays its own frame
    /// and the pass that runs right after it, with no sleep between them, starts the next one.
    struct RefreshFrames {
        /// One refresh's deadline from the display link, and the time between refreshes. Fixed for
        /// the whole animation, so a refresh keeps its number from the first pass to the last.
        let deadline: Double
        let period: Double

        /// The work of each refresh that had any, in milliseconds, in order, but the last.
        private var finished: [Double] = []
        private var current: (refresh: Int, milliseconds: Double)?

        init(deadline: Double, period: Double) {
            self.deadline = deadline
            self.period = period
        }

        /// The refresh whose interval (the deadline before it, its own deadline] holds `time`.
        func refresh(at time: Double) -> Int {
            Int(((time - deadline) / period).rounded(.up))
        }

        /// A pass that started at `startedAt` (on waking, or right after the last commit when the
        /// main thread didn't sleep) and worked for `seconds` before its commit.
        mutating func add(passStartedAt startedAt: Double, seconds: Double) {
            let refresh = refresh(at: startedAt)
            if let current, current.refresh == refresh {
                self.current = (refresh, current.milliseconds + seconds * 1000)
            } else {
                if let current { finished.append(current.milliseconds) }
                current = (refresh, seconds * 1000)
            }
        }

        /// Every refresh's work, the one still open included.
        var all: [Double] { finished + (current.map { [$0.milliseconds] } ?? []) }
    }

    /// One interaction as the probe ran it: every try's time, or why it never showed.
    struct Measurement: Codable, Equatable {
        /// Stable id, e.g. `palette.open`; the docs table and CI output use it.
        let id: String
        /// What the user does, in plain words.
        let title: String
        /// Milliseconds from the input to the first frame that showed it, one per try. A try whose
        /// result never showed within the probe's timeout isn't in here: see ``timedOut``.
        let milliseconds: [Double]
        /// Tries whose result never showed.
        let timedOut: Int
        /// For each try that never showed, what went wrong and what the app showed then, so a
        /// failure can be told apart from a probe that lost its way.
        var problems: [String] = []
        /// What this one is held to, when not ``InteractionLatency/budgetMilliseconds``: the work
        /// of a follow-up frame gets one display refresh (#752).
        var budgetMilliseconds: Double?
        /// Set when the probe couldn't get its tries done because the app had no key window
        /// (another app on the same desktop took the keyboard and kept it): a setup failure, not a
        /// slow interaction (#1195).
        var setupProblem: String?
        /// Tries done again because the app had lost its key window, for the report.
        var triesRedone = 0

        var median: Double? {
            let sorted = milliseconds.sorted()
            guard !sorted.isEmpty else { return nil }
            let middle = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        }

        /// The time the budget is checked against. Shared CI machines now and then stall a whole
        /// process for a frame or two, so the one worst try is dropped (a try that never showed
        /// counts as the worst); a second slow one fails the run. Every try still shows in the
        /// report.
        var gated: Double? {
            let tries = milliseconds.sorted() + Array(repeating: Double.infinity, count: timedOut)
            guard tries.count >= 3 else { return tries.last }
            return tries[tries.count - 2]
        }

        var isWithinBudget: Bool {
            guard setupProblem == nil, let gated else { return false }
            return gated <= budgetMilliseconds ?? InteractionLatency.budgetMilliseconds
        }
    }

    struct Report: Codable, Equatable {
        /// `CFBundleShortVersionString` of the build that was measured.
        let appVersion: String
        /// `Release` or `Debug`: only Release times count.
        let configuration: String
        /// One display refresh in milliseconds, already added to every time: the frame the probe
        /// sees committed reaches the screen at the next refresh.
        let frameMilliseconds: Double
        let measurements: [Measurement]
        /// Set when the probe couldn't start measuring at all (no window, the library never
        /// loaded), so a broken setup fails instead of passing with nothing measured.
        let setupFailure: String?

        var passes: Bool {
            setupFailure == nil && !measurements.isEmpty && measurements.allSatisfy(\.isWithinBudget)
        }

        /// Nothing was slow: only checks the app had no key window for failed (#1195).
        private var onlySetupProblems: Bool {
            setupFailure == nil && measurements.contains { $0.setupProblem != nil }
                && measurements.allSatisfy { $0.setupProblem != nil || $0.isWithinBudget }
        }

        /// One line per interaction, for the CI log and `scripts/latency-test.sh`.
        func summaryLines() -> [String] {
            var lines = [
                "Wax \(appVersion) (\(configuration)), one frame = \(Self.format(frameMilliseconds)) ms included: "
                    + (passes
                        ? "every interaction within budget"
                        : onlySetupProblems ? "a check couldn't run: the app had no key window" : "over budget")
            ]
            if let setupFailure { lines.append("setup failed: \(setupFailure)") }
            for m in measurements {
                let verdict = m.setupProblem != nil ? "SETUP" : m.isWithinBudget ? "ok  " : "SLOW"
                let tries = m.milliseconds.map { Self.format($0) }.joined(separator: " ")
                let timeouts =
                    m.timedOut > 0
                    ? "  (\(m.timedOut) never showed: \(Set(m.problems).sorted().joined(separator: "; ")))" : ""
                let setup = m.setupProblem.map { "  (setup failed: \($0))" } ?? ""
                let redone =
                    m.triesRedone > 0
                    ? "  (\(m.triesRedone) \(m.triesRedone == 1 ? "try" : "tries") redone: the app had lost its key window)"
                    : ""
                lines.append(
                    "\(verdict) \(m.id.padding(toLength: 24, withPad: " ", startingAt: 0)) "
                        + "median \(m.median.map(Self.format) ?? "-") ms, checked \(m.gated.map { $0.isFinite ? Self.format($0) : "never" } ?? "-") ms"
                        + "  [\(tries)]\(timeouts)\(setup)\(redone)  \(m.title)"
                )
            }
            return lines
        }

        static func format(_ value: Double) -> String {
            String(format: "%.1f", value)
        }
    }
}
