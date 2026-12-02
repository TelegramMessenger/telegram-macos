import Cocoa
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
final class WalletTransactionIntroLoom: WalletIntroParticipant {
    private let intro: WalletOpenIntro
    private var update: ((Value) -> Void)?
    private var phase = ""
    private var at: Double = 0
    private var pace: Double = 1
    private var scheduled: [DispatchWorkItem] = []

    init(intro: WalletOpenIntro) {
        self.intro = intro
    }

    deinit {
        scheduled.forEach { $0.cancel() }
    }

    static func implementPure(_ libraries: LoomLibraries) {
        libraries.implement("walletDetails.scramble") { args in
            WalletTransactionIntroLoom.scramble(args)
        }
        libraries.implement("walletDetails.scrambleIntro") { args in
            WalletTransactionIntroLoom.scrambleIntro(args)
        }
    }

    func implement(_ libraries: LoomLibraries) {
        WalletTransactionIntroLoom.implementPure(libraries)
        libraries.implementSource("walletIntro.state") { _, _, update in
            self.source(update)
        }
        libraries.implementAction("walletIntro.begin") { [weak self] _, call in
            guard let self, let view = call.origin as? NSView else { return }
            self.intro.begin(with: view, isReady: { true })
        }
    }

    var record: Value {
        return .record(["phase": .string(phase), "at": .double(at), "pace": .double(pace)])
    }

    func source(_ update: @escaping (Value) -> Void) -> () -> Void {
        self.update = update
        catchUp()
        update(record)
        intro.attach(self)
        schedule()
        return { [weak self] in
            self?.update = nil
            self?.cancelScheduled()
        }
    }

    private func push() {
        update?(record)
    }

    private func cancelScheduled() {
        scheduled.forEach { $0.cancel() }
        scheduled = []
    }

    private var end: CFTimeInterval {
        let duration = (WalletTransactionIntro.addressScrambleDuration + walletRecipientScrambleSettleDuration / WalletTransactionIntro.addressRevealSpeed) * pace
        return at + duration
    }

    private func catchUp() {
        let now = CACurrentMediaTime()
        if phase == "roll" && now >= at {
            phase = "reveal"
        }
        if phase == "reveal" && now >= end {
            phase = ""
        }
    }

    private func enqueue(at time: CFTimeInterval, phase next: String, from current: String) {
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.phase == current else { return }
            self.phase = next
            self.push()
        }
        scheduled.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, time - CACurrentMediaTime()), execute: item)
    }

    private func schedule() {
        cancelScheduled()
        if phase == "roll" {
            enqueue(at: at, phase: "reveal", from: "roll")
        }
        if phase == "roll" || phase == "reveal" {
            enqueue(at: end, phase: "", from: "reveal")
        }
    }

    func prepareIntro() {
        phase = "pending"
        push()
    }

    func cancelIntro() {
        cancelScheduled()
        phase = ""
        at = 0
        push()
    }

    func playIntro(at time: CFTimeInterval, pace: Double) {
        guard phase == "pending" else { return }
        phase = "roll"
        at = time
        self.pace = pace
        push()
        schedule()
    }

    static func scrambleIntro(_ args: [Value]) -> Value {
        let milliseconds = max(0, args.first?.asDouble ?? 0)
        let pace = max(0.001, args.count > 1 ? (args[1].asDouble ?? 1) : 1)
        let elapsed = milliseconds / 1000
        let speed = WalletTransactionIntro.addressRevealSpeed / pace
        let tick = Int(elapsed * speed / walletRecipientScrambleFlipDuration)
        let loading = WalletTransactionIntro.addressScrambleDuration * pace
        guard elapsed >= loading else {
            return .record(["phase": .string("reveal"), "tick": .int(tick), "reveal": .double(-1)])
        }
        let revealElapsed = (elapsed - loading) * speed
        guard revealElapsed < walletRecipientScrambleSettleDuration else {
            return .record(["phase": .string(""), "tick": .int(tick), "reveal": .double(2)])
        }
        return .record(["phase": .string("reveal"), "tick": .int(tick), "reveal": .double(revealElapsed / walletRecipientScrambleSweepDuration)])
    }

    static func scramble(_ args: [Value]) -> Value {
        guard args.count >= 3, let spans = args[0].asList else { return args.first ?? .null }
        let tick = Int(args[1].asDouble ?? 0)
        let reveal = args[2].asDouble ?? -1
        let total = spans.reduce(0) { $0 + LoomSpans.plainText(.list([$1])).filter { $0 != "\n" }.count }
        let last = Double(max(total - 1, 1))
        var place = 0
        var out: [Value] = []
        for span in spans {
            guard case let .record(r) = span else { continue }
            let text = r["text"]?.text ?? ""
            let color = r["color"]?.text ?? "text"
            var run = ""
            var runSettled = true
            func flush() {
                guard !run.isEmpty else { return }
                var piece = r
                piece["text"] = .string(run)
                if !runSettled { piece["color"] = .string(color + "@0.35") }
                out.append(.record(piece))
                run = ""
            }
            for character in text {
                let settled: Bool
                var shown = character
                if character == "\n" {
                    settled = true
                } else {
                    if character == " " || reveal >= Double(place) / last {
                        settled = true
                    } else {
                        settled = false
                        let hash = (place &* 2_654_435_761) ^ (tick &* 40_503)
                        shown = walletRecipientScrambleAlphabet[(hash & 0x7fff_ffff) % walletRecipientScrambleAlphabet.count]
                    }
                    place += 1
                }
                if settled != runSettled {
                    flush()
                    runSettled = settled
                }
                run.append(shown)
            }
            flush()
        }
        return .list(out)
    }
}
