import Foundation

public struct SetupProgress: Equatable {
    public enum Step: String, CaseIterable {
        case download
        case unpack
        case boot
        case agent
        case tools
        case toolbox
        case memory
        case warmup
        case start

        public var title: String {
            switch self {
            case .download: return CoreL10n.tr("setupProgress.download.linux") //TODOLANG
            case .unpack: return CoreL10n.tr("setupProgress.unpack.the.disk") //TODOLANG
            case .boot: return CoreL10n.tr("setupProgress.start.linux.and.system.packages") //TODOLANG
            case .agent: return CoreL10n.tr("setupProgress.install.the.agent") //TODOLANG
            case .tools: return CoreL10n.tr("setupProgress.install.coding.tools") //TODOLANG
            case .toolbox: return CoreL10n.tr("setupProgress.toolbox") //TODOLANG
            case .memory: return CoreL10n.tr("setupProgress.deep.memory") //TODOLANG
            case .warmup: return CoreL10n.tr("setupProgress.warm.up.the.agent") //TODOLANG
            case .start: return CoreL10n.tr("setupProgress.start.the.agent") //TODOLANG
            }
        }

        public var symbol: String {
            switch self {
            case .download: return "arrow.down.circle"
            case .unpack: return "shippingbox"
            case .boot: return "power"
            case .agent: return "sparkles"
            case .tools: return "chevron.left.forwardslash.chevron.right"
            case .toolbox: return "wrench.and.screwdriver"
            case .memory: return "brain"
            case .warmup: return "flame"
            case .start: return "play.circle"
            }
        }

        var expected: TimeInterval {
            switch self {
            case .download: return 60
            case .unpack: return 10
            case .boot: return 50
            case .agent: return 280
            case .tools: return 75
            case .toolbox: return 180
            case .memory: return 240
            case .warmup: return 8
            case .start: return 30
            }
        }

        static let parallel: [Step] = [.agent, .tools, .toolbox, .memory]
    }

    public enum State: Equatable {
        case pending
        case active
        case done
        case failed
        case skipped
    }

    public struct Item: Equatable, Identifiable {
        public let step: Step
        public var state: State = .pending
        public var detail = ""
        public var fraction: Double?
        public var startedAt: Date?
        public var finishedAt: Date?

        public var id: Step { step }

        public func duration(at now: Date) -> TimeInterval? {
            guard let startedAt else { return nil }
            return (finishedAt ?? now).timeIntervalSince(startedAt)
        }
    }

    public private(set) var items: [Item]
    public let startedAt: Date
    public private(set) var finishedAt: Date?
    public private(set) var failure: String?
    public private(set) var downloadedBytes: Int64 = 0
    public private(set) var downloadTotal: Int64 = 0
    public private(set) var bytesPerSecond: Double = 0
    private var sampleBytes: Int64 = 0
    private var sampleAt: Date?

    static let agentMilestones: [(prefix: String, fraction: Double)] = [
        ("uv ready", 0.04),
        ("prerequisites ok", 0.06),
        ("Hermes Agent cloned", 0.2),
        ("bootstrap Python ready", 0.3),
        ("Installing dependencies", 0.32),
        ("dependencies installed", 0.8),
        ("config prepared", 0.84),
        ("Building the hermes command", 0.86),
        ("app products and hermes command ready", 0.97),
    ]

    public static var typicalMinutes: Int {
        return Int((SetupProgress().remaining() / 60).rounded())
    }

    public init(at now: Date = Date(), plugins: [String] = [HarnessPlugins.toolboxId, HarnessPlugins.memoryId]) {
        startedAt = now
        items = Step.allCases.map { Item(step: $0) }
        for step in [Step.toolbox, .memory] where !plugins.contains(step.pluginId ?? "") {
            self[step].state = .skipped
            self[step].detail = CoreL10n.tr("setupProgress.already.installed") //TODOLANG
        }
    }

    public subscript(step: Step) -> Item {
        get { items[Step.allCases.firstIndex(of: step)!] }
        set { items[Step.allCases.firstIndex(of: step)!] = newValue }
    }

    public var isFinished: Bool { finishedAt != nil }
    public var isFailed: Bool { failure != nil }

    public var active: [Item] { items.filter { $0.state == .active } }

    public mutating func begin(_ step: Step, _ detail: String? = nil, at now: Date = Date()) {
        guard self[step].state == .pending || self[step].state == .active else {
            if let detail { self[step].detail = CoreL10n.diagnostic(detail) }
            return
        }
        if self[step].state == .pending {
            self[step].startedAt = now
        }
        self[step].state = .active
        if let detail {
            self[step].detail = CoreL10n.diagnostic(detail)
        }
    }

    public mutating func finish(_ step: Step, _ detail: String? = nil, at now: Date = Date()) {
        if self[step].state == .pending {
            self[step].startedAt = now
        }
        guard self[step].state != .done else { return }
        self[step].state = .done
        self[step].fraction = 1
        self[step].finishedAt = now
        if let detail {
            self[step].detail = CoreL10n.diagnostic(detail)
        } else if step == .download, downloadTotal > 0 {
            self[step].detail = ByteCountFormatter.string(fromByteCount: downloadTotal, countStyle: .file)
        }
    }

    public mutating func skip(_ step: Step, _ detail: String) {
        guard self[step].state == .pending || self[step].state == .active else { return }
        self[step].state = .skipped
        self[step].detail = CoreL10n.diagnostic(detail)
    }

    public mutating func fail(_ step: Step, _ detail: String, at now: Date = Date()) {
        self[step].state = .failed
        self[step].detail = CoreL10n.diagnostic(detail)
        self[step].finishedAt = now
    }

    public mutating func setFraction(_ step: Step, _ fraction: Double) {
        let clamped = min(max(fraction, 0), 1)
        self[step].fraction = max(self[step].fraction ?? 0, clamped)
    }

    public mutating func downloaded(_ bytes: Int64, of total: Int64, at now: Date = Date()) {
        begin(.download, at: now)
        downloadedBytes = bytes
        downloadTotal = total
        if total > 0 {
            setFraction(.download, Double(bytes) / Double(total))
        }
        if let sampleAt {
            let seconds = now.timeIntervalSince(sampleAt)
            if seconds >= 0.5 {
                let current = Double(bytes - sampleBytes) / seconds
                bytesPerSecond = bytesPerSecond > 0 ? bytesPerSecond * 0.7 + current * 0.3 : current
                sampleBytes = bytes
                self.sampleAt = now
            }
        } else {
            sampleBytes = bytes
            sampleAt = now
        }
        self[.download].detail = SetupProgress.downloadDetail(bytes: bytes, total: total, perSecond: bytesPerSecond)
    }

    static func downloadDetail(bytes: Int64, total: Int64, perSecond: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.zeroPadsFractionDigits = true
        formatter.allowsNonnumericFormatting = false
        var text = total > 0 ? CoreL10n.tr("setupProgress.of", CoreL10n.argument(formatter.string(fromByteCount: bytes)), CoreL10n.argument(formatter.string(fromByteCount: total))) : formatter.string(fromByteCount: bytes) //TODOLANG
        if perSecond > 0 {
            text += CoreL10n.tr("setupProgress.s", CoreL10n.argument(formatter.string(fromByteCount: Int64(perSecond)))) //TODOLANG
        }
        return text
    }

    public mutating func failSetup(_ message: String, at now: Date = Date()) {
        failure = CoreL10n.diagnostic(message)
        if let current = items.last(where: { $0.state == .active }) {
            fail(current.step, message, at: now)
        }
        for item in items where item.state == .active {
            self[item.step].state = .failed
            self[item.step].finishedAt = now
        }
    }

    public mutating func recover() {
        failure = nil
        if self[.start].state == .failed {
            self[.start].state = .active
            self[.start].finishedAt = nil
        }
    }

    public mutating func complete(at now: Date = Date()) {
        for item in items where item.state == .pending || item.state == .active {
            if item.step == .start {
                finish(.start, CoreL10n.tr("setupProgress.ready"), at: now) //TODOLANG
            } else {
                skip(item.step, "")
            }
        }
        finishedAt = now
    }

    @discardableResult
    public mutating func apply(guestLine line: String, at now: Date = Date()) -> Bool {
        if line.hasPrefix("provision: ") {
            return apply(step: String(line.dropFirst("provision: ".count)), at: now)
        }
        for step in [Step.toolbox, .memory] {
            guard let id = step.pluginId, line.hasPrefix("plugin \(id): ") else { continue }
            let text = String(line.dropFirst("plugin \(id): ".count))
            if text == "installed" {
                finish(step, CoreL10n.tr("setupProgress.installed"), at: now) //TODOLANG
            } else if text.hasPrefix("failed: ") {
                fail(step, CoreL10n.tr("setupProgress.installs.later", CoreL10n.argument(text.dropFirst("failed: ".count))), at: now) //TODOLANG
            } else if !text.contains(PluginInstallProgress.marker) {
                begin(step, SetupProgress.sentence(text), at: now)
            }
            return true
        }
        if line.hasPrefix(GuestScripts.provisionSucceeded) {
            for step in [Step.agent, .tools, .warmup] where self[step].state == .pending || self[step].state == .active {
                finish(step, at: now)
            }
            for step in [Step.toolbox, .memory] {
                skip(step, CoreL10n.tr("setupProgress.installs.before.the.agent.starts")) //TODOLANG
            }
            begin(.start, CoreL10n.tr("setupProgress.saving.the.clean.snapshot"), at: now) //TODOLANG
            return true
        }
        return false
    }

    private mutating func apply(step text: String, at now: Date) -> Bool {
        if text.hasPrefix("packages ready") {
            finish(.boot, at: now)
            return true
        }
        if text.hasPrefix("installing the agent") {
            finish(.boot, at: now)
            begin(.agent, CoreL10n.tr("setupProgress.downloading.the.installer"), at: now) //TODOLANG
            return true
        }
        if text.hasPrefix("agent: ") {
            let detail = String(text.dropFirst("agent: ".count))
            begin(.agent, detail.contains(" ") ? SetupProgress.sentence(detail) : CoreL10n.tr("setup.installNamed", CoreL10n.argument(detail)), at: now) //TODOLANG
            if let milestone = SetupProgress.agentMilestones.last(where: { detail.hasPrefix($0.prefix) }) {
                setFraction(.agent, milestone.fraction)
            }
            return true
        }
        if text.hasPrefix("agent ready") || text.hasPrefix("Hermes Agent v") {
            finish(.agent, text.hasPrefix("Hermes Agent v") ? String(text.prefix { $0 != "·" }).trimmingCharacters(in: .whitespaces) : nil, at: now)
            return true
        }
        if text.hasPrefix("installing opencode") {
            begin(.tools, CoreL10n.tr("setupProgress.installing.opencode"), at: now) //TODOLANG
            return true
        }
        if text.hasPrefix("opencode reaches the host proxy") || text.hasPrefix("opencode did not reach the host proxy") {
            let version = self[.tools].detail.hasPrefix(SetupProgress.checking) ? String(self[.tools].detail.dropFirst(SetupProgress.checking.count)) : nil
            finish(.tools, version, at: now)
            return true
        }
        if text.hasPrefix("opencode ") {
            begin(.tools, SetupProgress.checking + text, at: now)
            setFraction(.tools, 0.6)
            return true
        }
        if text.hasPrefix("warming up the API server") {
            finish(.agent, at: now)
            begin(.warmup, CoreL10n.tr("setupProgress.starting.the.api.server.once"), at: now) //TODOLANG
            return true
        }
        if text.hasPrefix("API server ready") {
            finish(.warmup, at: now)
            return true
        }
        if text.hasPrefix("waiting for ") {
            return true
        }
        return false
    }

    static let checking = CoreL10n.tr("setupProgress.checking") //TODOLANG

    static func sentence(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        let localized = CoreL10n.diagnostic(text)
        return localized.prefix(1).uppercased() + localized.dropFirst()
    }

    func left(_ step: Step, at now: Date) -> TimeInterval {
        let item = self[step]
        switch item.state {
        case .done, .failed, .skipped:
            return 0
        case .pending:
            if step == .download, downloadTotal > 0 {
                return 0
            }
            return step.expected
        case .active:
            let elapsed = now.timeIntervalSince(item.startedAt ?? now)
            if step == .download, bytesPerSecond > 0, downloadTotal > 0 {
                return Double(max(downloadTotal - downloadedBytes, 0)) / bytesPerSecond
            }
            if let fraction = item.fraction, fraction >= 0.05, fraction < 1, elapsed > 5 {
                let projected = elapsed / fraction - elapsed
                let planned = max(step.expected - elapsed, 0)
                return max((projected + planned) / 2, 1)
            }
            return max(step.expected - elapsed, step.expected * 0.15)
        }
    }

    public func remaining(at now: Date = Date()) -> TimeInterval {
        guard !isFinished, !isFailed else { return 0 }
        let parallel = max(left(.agent, at: now) + left(.warmup, at: now), left(.tools, at: now), left(.toolbox, at: now), left(.memory, at: now))
        return left(.download, at: now) + left(.unpack, at: now) + left(.boot, at: now) + parallel + left(.start, at: now)
    }

    public func fraction(at now: Date = Date()) -> Double {
        if isFinished {
            return 1
        }
        let elapsed = max(now.timeIntervalSince(startedAt), 0)
        let left = remaining(at: now)
        guard elapsed + left > 0 else { return 0 }
        return min(0.99, elapsed / (elapsed + left))
    }
}

extension SetupProgress.Step {
    var pluginId: String? {
        switch self {
        case .toolbox: return HarnessPlugins.toolboxId
        case .memory: return HarnessPlugins.memoryId
        default: return nil
        }
    }
}
