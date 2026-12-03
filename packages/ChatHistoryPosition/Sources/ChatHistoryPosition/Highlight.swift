import Foundation

public enum HighlightPhase: Hashable {
    case pending(navigation: IntentId)
    case running(startedAt: PositionTime)
    case fading(from: PositionTime)
}

public struct HighlightRecord: Hashable {
    public let id: IntentId
    public var key: RowKey
    public let request: HighlightRequest
    public var phase: HighlightPhase

    public init(id: IntentId, key: RowKey, request: HighlightRequest, phase: HighlightPhase) {
        self.id = id
        self.key = key
        self.request = request
        self.phase = phase
    }
}

struct HighlightOutput {
    var commands: [HighlightCommand] = []
    var timers: [TimerRequest] = []
    var cancelledTimers: [TimerKind] = []
}

struct HighlightMachine {
    private(set) var live: HighlightRecord?
    private(set) var fading: [HighlightRecord] = []
    private(set) var waitingForVisibility = false
    var duration: Double = 1.0
    var supersedeFade: Double = 0.15

    mutating func request(_ request: HighlightRequest, id: IntentId, key: RowKey, now: PositionTime, into out: inout HighlightOutput) {
        supersedeLive(now: now, into: &out)
        live = HighlightRecord(id: id, key: key, request: request, phase: .pending(navigation: id))
        waitingForVisibility = false
    }

    mutating func retarget(id: IntentId, key: RowKey, kind: HighlightKind?) {
        guard var record = live, record.id == id, case .pending = record.phase else { return }
        record.key = key
        if let kind = kind, kind != record.request.kind {
            record = HighlightRecord(id: id, key: key, request: HighlightRequest(kind: kind, payload: record.request.payload), phase: record.phase)
        }
        live = record
    }

    mutating func drop(id: IntentId) {
        guard let record = live, record.id == id, case .pending = record.phase else { return }
        live = nil
        waitingForVisibility = false
    }

    mutating func startNow(id: IntentId, now: PositionTime, visible: Bool, into out: inout HighlightOutput) {
        guard var record = live, record.id == id, case .pending = record.phase else { return }
        guard visible else {
            waitingForVisibility = true
            return
        }
        waitingForVisibility = false
        for (index, old) in fading.enumerated().reversed() where old.key == record.key {
            out.commands.append(.clear(key: old.key, id: old.id))
            out.cancelledTimers.append(.highlightFadeEnd(old.id))
            fading.remove(at: index)
        }
        record.phase = .running(startedAt: now)
        live = record
        out.commands.append(.start(HighlightStart(key: record.key, id: record.id, startedAt: now, request: record.request, duration: duration)))
        out.timers.append(TimerRequest(kind: .highlightEnd(record.id), at: now.adding(duration)))
    }

    mutating func becameVisible(now: PositionTime, into out: inout HighlightOutput) {
        guard waitingForVisibility, let record = live else { return }
        startNow(id: record.id, now: now, visible: true, into: &out)
    }

    mutating func navigationEnded(_ end: NavigationEnd, targetVisiblePx: Px, thresholdPx: Px, now: PositionTime, visible: Bool, into out: inout HighlightOutput) {
        guard let record = live, record.id == end.id, case .pending = record.phase else { return }
        switch end.reason {
        case .landed, .noMotion:
            startNow(id: end.id, now: now, visible: visible, into: &out)
        case .userInput where end.landed == false && targetVisiblePx >= thresholdPx:
            startNow(id: end.id, now: now, visible: visible, into: &out)
        default:
            live = nil
            waitingForVisibility = false
        }
    }

    mutating func renamed(_ key: RowKey, to newKey: RowKey, into out: inout HighlightOutput) {
        if var record = live, record.key == key {
            record.key = newKey
            live = record
            if case .running = record.phase {
                out.commands.append(.moved(from: key, to: newKey, id: record.id))
            }
        }
        for index in fading.indices where fading[index].key == key {
            fading[index].key = newKey
            out.commands.append(.moved(from: key, to: newKey, id: fading[index].id))
        }
    }

    mutating func deleted(_ key: RowKey, into out: inout HighlightOutput) {
        if let record = live, record.key == key {
            if case .running = record.phase {
                out.commands.append(.clear(key: key, id: record.id))
                out.cancelledTimers.append(.highlightEnd(record.id))
            }
            live = nil
            waitingForVisibility = false
        }
        for (index, old) in fading.enumerated().reversed() where old.key == key {
            out.commands.append(.clear(key: key, id: old.id))
            out.cancelledTimers.append(.highlightFadeEnd(old.id))
            fading.remove(at: index)
        }
    }

    mutating func timerFired(_ kind: TimerKind, into out: inout HighlightOutput) {
        switch kind {
        case .highlightEnd(let id):
            guard let record = live, record.id == id, case .running = record.phase else { return }
            out.commands.append(.clear(key: record.key, id: id))
            live = nil
        case .highlightFadeEnd(let id):
            guard let index = fading.firstIndex(where: { $0.id == id }) else { return }
            out.commands.append(.clear(key: fading[index].key, id: id))
            fading.remove(at: index)
        default:
            break
        }
    }

    mutating func reset(into out: inout HighlightOutput) {
        if let record = live, case .running = record.phase {
            out.commands.append(.clear(key: record.key, id: record.id))
            out.cancelledTimers.append(.highlightEnd(record.id))
        }
        live = nil
        waitingForVisibility = false
        for old in fading {
            out.commands.append(.clear(key: old.key, id: old.id))
            out.cancelledTimers.append(.highlightFadeEnd(old.id))
        }
        fading.removeAll()
    }

    private mutating func supersedeLive(now: PositionTime, into out: inout HighlightOutput) {
        guard var record = live else { return }
        live = nil
        waitingForVisibility = false
        guard case .running = record.phase else { return }
        record.phase = .fading(from: now)
        fading.append(record)
        out.cancelledTimers.append(.highlightEnd(record.id))
        out.commands.append(.fadeOut(key: record.key, id: record.id, from: now, duration: supersedeFade))
        out.timers.append(TimerRequest(kind: .highlightFadeEnd(record.id), at: now.adding(supersedeFade)))
        while fading.count > 2 {
            let oldest = fading.removeFirst()
            out.commands.append(.clear(key: oldest.key, id: oldest.id))
            out.cancelledTimers.append(.highlightFadeEnd(oldest.id))
        }
    }
}
