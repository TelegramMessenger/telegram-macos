#if DEBUG || LOOM_BENCH
import Foundation
import QuartzCore
import Postbox

public enum ChatHistoryUpdateProbe {
    public enum Counter: Int, CaseIterable {
        case historySteps
        case fullProjections
        case entriesBuilt
        case wrappersReused
        case entriesCompared
        case rowsPrepared
        case rowsPreparedOnMain
        case rowsMeasured
        case listSets
        case publicationRows
        case runtimeOps
        case runtimeResets
        case heightFlushes
        case applies
        case interactionUpdates
        case interactionPublishes
        case saveStates
        case headerUpdates
        case patchMismatches
        case refreshVisits
        case viewPatches
        case compactMainWaits

        public var name: String {
            switch self {
            case .historySteps: return "steps"
            case .fullProjections: return "projections"
            case .entriesBuilt: return "entries"
            case .wrappersReused: return "wrappersReused"
            case .entriesCompared: return "entryEqualityCalls"
            case .rowsPrepared: return "prepared"
            case .rowsPreparedOnMain: return "preparedMain"
            case .rowsMeasured: return "measured"
            case .listSets: return "listSets"
            case .publicationRows: return "publicationRows"
            case .runtimeOps: return "runtimeOps"
            case .runtimeResets: return "runtimeResets"
            case .heightFlushes: return "heightFlushes"
            case .applies: return "applies"
            case .interactionUpdates: return "updates"
            case .interactionPublishes: return "publishes"
            case .saveStates: return "saveState"
            case .headerUpdates: return "header"
            case .patchMismatches: return "patchMismatches"
            case .refreshVisits: return "refreshVisits"
            case .viewPatches: return "viewPatches"
            case .compactMainWaits: return "compactMainWaits"
            }
        }
    }

    public struct Snapshot {
        public let counts: [Int]
        public let applyMs: [Double]
        public let stepMs: Double
        public let heightFlushMs: Double

        public subscript(_ counter: Counter) -> Int { counts[counter.rawValue] }
        public var applyMainMs: Double { applyMs.reduce(0, +) }
        public var maxApplyMs: Double { applyMs.max() ?? 0 }

        public var summary: String {
            Counter.allCases.map { "\($0.name)=\(self[$0])" }.joined(separator: " ")
                + String(format: " applyMs=%.2f maxApplyMs=%.2f heightFlushMs=%.2f stepMs=%.2f", applyMainMs, maxApplyMs, heightFlushMs, stepMs)
        }
    }

    struct Interval {
        let generation: Int
        let start: CFTimeInterval
    }

    private static let lock = NSLock()
    private static let isBenchmark = CommandLine.arguments.contains("--chat-update-bench")
    private static let collectsDetails = isBenchmark && !CommandLine.arguments.contains("--timing-only")
    private static let verificationRequested = ProcessInfo.processInfo.environment["CHATUPDATE_VERIFY"] != nil
    private static var generation = 0
    private static var enabled = false
    private static var timingOnly = false
    private static var counts = [Int](repeating: 0, count: Counter.allCases.count)
    private static var applyMs: [Double] = []
    private static var stepMs: Double = 0
    private static var heightFlushMs: Double = 0

    @inline(__always)
    static func add(_ counter: Counter, _ value: Int = 1) {
        guard collectsDetails else { return }
        lock.lock()
        if enabled && !timingOnly {
            counts[counter.rawValue] += value
        }
        lock.unlock()
    }

    static let allowsSparsePublication = !(isBenchmark && ProcessInfo.processInfo.environment["CHATUPDATE_NO_SPARSE_PUBLICATION"] != nil)
    static let splitsThemePreparation = !(isBenchmark && ProcessInfo.processInfo.environment["CHATUPDATE_THEME_UNSPLIT"] != nil)
    static let disablesViewPatches = isBenchmark && ProcessInfo.processInfo.environment["CHATUPDATE_NO_VIEW_PATCH"] != nil

    static var verifiesPatches: Bool {
        guard verificationRequested else { return false }
        lock.lock()
        defer { lock.unlock() }
        return enabled && !timingOnly
    }

    static func begin(detailed: Bool = false) -> Interval? {
        guard isBenchmark, !detailed || collectsDetails else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return enabled ? Interval(generation: generation, start: CACurrentMediaTime()) : nil
    }

    static func endApply(_ interval: Interval?) {
        guard let interval else { return }
        let ms = (CACurrentMediaTime() - interval.start) * 1000
        lock.lock()
        if enabled && interval.generation == generation {
            applyMs.append(ms)
        }
        lock.unlock()
    }

    static func endStep(_ interval: Interval?) {
        guard let interval else { return }
        let ms = (CACurrentMediaTime() - interval.start) * 1000
        lock.lock()
        if enabled && !timingOnly && interval.generation == generation {
            stepMs += ms
        }
        lock.unlock()
    }

    static func endHeightFlush(_ interval: Interval?) {
        guard let interval else { return }
        let ms = (CACurrentMediaTime() - interval.start) * 1000
        lock.lock()
        if enabled && interval.generation == generation {
            heightFlushMs += ms
        }
        lock.unlock()
    }

    public static func start(timingOnly: Bool) {
        lock.lock()
        generation &+= 1
        enabled = true
        self.timingOnly = timingOnly
        counts = [Int](repeating: 0, count: Counter.allCases.count)
        applyMs = []
        stepMs = 0
        heightFlushMs = 0
        lock.unlock()
    }

    public static func stop() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        enabled = false
        return Snapshot(counts: counts, applyMs: applyMs, stepMs: stepMs, heightFlushMs: heightFlushMs)
    }
}

#if LOOM_BENCH
public struct ChatHistoryBenchmarkInteraction: Equatable {
    public var drawnRows = 0
    public var linkRows = 0
    public var linkHits = 0
    public var selectableTexts = 0
    public var selectedTexts = 0
    public var linkClicks = 0
    public var linkOpens = 0
    public var failedLinks: [String] = []
}

public struct ChatHistoryBenchmarkStatus: Equatable {
    public let appliedRevision: Int
    public let runtimeRevision: Int
    public let loadedCount: Int
    public let targetRowCount: Int
    public let modelRowCount: Int
    public let runtimeRowCount: Int
    public let firstAppliedRowCount: Int?
    public let isLoading: Bool
    public let presentationPending: Bool

    public var isComplete: Bool {
        appliedRevision > 0 && runtimeRevision > 0 && !isLoading && !presentationPending
            && targetRowCount == modelRowCount && modelRowCount == runtimeRowCount
    }
}

public struct ChatHistoryBenchmarkMediaRow {
    public struct Image {
        public let name: String
        public let layer: CALayer?
        public let filled: Bool
        public let animated: Bool
    }

    public let row: AnyObject
    public let rowLayer: CALayer?
    public let images: [Image]
}

public struct ChatHistoryBenchmarkContents {
    public let originalIds: [MessageId]
    public let modelIds: [MessageId]
    public let syntheticRows: Int
    public let albumRows: Int
    public let realizedRows: Int
    public let earlierId: MessageId?
    public let laterId: MessageId?
    public let runtimeMatchesModel: Bool
}

public struct ChatFloatingAvatarBenchProbe {
    public struct Row {
        public let stableId: AnyHashable
        public let messageId: MessageId?
        public let authorId: PeerId?
        public let floats: Bool
        public let continuesNewer: Bool
        public let frame: CGRect
        public let realized: Bool
    }

    public struct Avatar {
        public let frame: CGRect
        public let opacity: Float
    }

    public let rows: [Row]
    public let avatars: [Avatar]
    public let viewport: CGRect
    public let bottomGap: CGFloat
    public let leftInset: CGFloat?
    public let hitMisses: Int
}
#endif
#endif

#if !(DEBUG || LOOM_BENCH)
enum ChatHistoryUpdateProbe {
    static let allowsSparsePublication = true
    static let splitsThemePreparation = true
}
#endif
