public struct VideoMessageMachine {
    public enum Phase: Equatable { case idle, starting, recording, pausing, paused, stopping, finished, stopped, failed }

    public struct Take: Equatable {
        public let path: String
        public let seconds: Double

        public init(path: String, seconds: Double) { (self.path, self.seconds) = (path, seconds) }
    }

    public enum Event: Equatable {
        case start, restore([Take]), ready, prepared
        case elapsed(Double)
        case ended(seconds: Double), joined(Int, Take?)
        case pause, resume(path: String), trim(Range<Double>, path: String), stop, cancel
        case deviceLost, failure
    }

    public enum Effect: Equatable {
        case openCapture, closeCapture
        case begin(String), end
        case join(Int, [String], range: Range<Double>?, path: String), abandonJoin
        case publish(Phase)
        case notStored(seconds: Double?, isSent: Bool)
        case remove([String])
    }

    public static let limit = 60.0, shortest = 0.5

    private enum Writer { case none, preparing, endingOncePrepared, running, ending }
    private enum Join { case none, segments(Int), trim(Int) }

    public private(set) var phase = Phase.idle
    public private(set) var result: Take?
    public private(set) var files: [String]
    private let original: String
    public private(set) var segments: [Take] = []
    private var current: Double = 0
    private var currentPath: String
    private var writer = Writer.none, join = Join.none, joins = 0
    private var hasDevice = true, isOpen = false, isReady = false, reached = false, isCut = false

    public init(path: String) { (original, currentPath, files) = (path, path, [path]) }

    public var completed: Double { segments.reduce(0) { $0 + $1.seconds } }
    public var total: Double { completed + current }
    public var isOriginalTake: Bool { currentPath == original && (result?.path ?? original) == original }
    public var isEnding: Bool { if case .none = writer { return false } else { return phase == .pausing || phase == .stopping } }
    public var isTrimming: Bool { if case .trim = join { return true } else { return false } }

    public mutating func handle(_ event: Event) -> [Effect] {
        switch (event, phase) {
        case (.start, .idle):
            return open()
        case let (.restore(takes), .idle) where !takes.isEmpty && takes.allSatisfy { $0.seconds.isFinite && $0.seconds > 0 }:
            (phase, segments, files) = (.pausing, takes, takes.map(\.path))
            reached = completed >= Self.limit
            return compose()
        case (.ready, .starting):
            isReady = true
            return begin(currentPath)
        case (.ready, .pausing), (.ready, .paused):
            isReady = true
        case (.pause, .starting) where !segments.isEmpty:
            phase = .pausing
            return compose()
        case (.deviceLost, .starting) where !segments.isEmpty, (.failure, .starting) where !segments.isEmpty:
            (hasDevice, phase) = (false, .pausing)
            return compose()
        case (.prepared, _):
            defer { if case .preparing = writer { writer = .running } }
            guard case .endingOncePrepared = writer else { return [] }
            return end()
        case let (.elapsed(seconds), .recording):
            current = seconds.isFinite ? max(0, seconds) : 0
            guard total >= Self.limit else { return [] }
            reached = true
            return pause()
        case (.pause, .recording):
            return pause()
        case (.deviceLost, .recording):
            hasDevice = false
            let effects = pause()
            return effects.isEmpty ? discard(as: .failed) : effects
        case (.deviceLost, .idle), (.deviceLost, .starting), (.failure, .idle), (.failure, .starting):
            return discard(as: .failed)
        case (.deviceLost, .pausing):
            hasDevice = false
        case (.deviceLost, .paused) where hasDevice, (.failure, .paused) where hasDevice:
            hasDevice = false
            return [.closeCapture]
        case let (.resume(path), .paused) where hasDevice && !reached:
            let joined = result.map { [$0.path] } ?? []
            (result, join) = (nil, .none)
            let dropped = [.abandonJoin] + drop(joined.filter { !segments.map(\.path).contains($0) })
            guard !isReady else { return dropped + begin(path) }
            currentPath = path
            return dropped + open()
        case let (.trim(range, path), .paused):
            guard let result, range.lowerBound >= 0, range.lowerBound < range.upperBound, range.upperBound <= result.seconds else { return [] }
            return startJoin([result.path], range: range, path: path)
        case let (.ended(seconds), _):
            return ended(seconds)
        case let (.joined(id, take), _):
            return joined(id, take)
        case (.stop, .idle), (.stop, .starting), (.stop, .recording), (.stop, .pausing), (.stop, .paused):
            return stop()
        case (.cancel, .finished):
            result = nil
        case (.cancel, _) where phase != .stopped && phase != .failed:
            return discard(as: .stopped)
        case (.failure, .recording), (.failure, .pausing), (.failure, .stopping):
            return loseSegment()
        default:
            break
        }
        return []
    }

    private mutating func enter(_ phase: Phase) -> [Effect] {
        self.phase = phase
        return [.publish(phase)]
    }

    private mutating func open() -> [Effect] {
        defer { isOpen = true }
        return enter(.starting) + (isOpen ? [] : [.openCapture])
    }

    private mutating func begin(_ path: String) -> [Effect] {
        (writer, currentPath, current) = (.preparing, path, 0)
        if !files.contains(path) { files.append(path) }
        return enter(.recording) + [.begin(path)]
    }

    private mutating func end() -> [Effect] {
        if case .preparing = writer {
            writer = .endingOncePrepared
            return []
        }
        writer = .ending
        return [.end]
    }

    private mutating func pause() -> [Effect] {
        if case .preparing = writer, segments.isEmpty { return [] }
        phase = .pausing
        return end()
    }

    private mutating func ended(_ seconds: Double) -> [Effect] {
        guard case .ending = writer else { return [] }
        (writer, current) = (.none, 0)
        if seconds.isFinite, seconds > 0 { segments.append(Take(path: currentPath, seconds: seconds)) }
        switch phase {
        case .pausing: return compose()
        case .stopping: return completed >= Self.shortest ? compose() : discard(as: .stopped)
        default: return []
        }
    }

    private mutating func compose() -> [Effect] {
        guard segments.count != 1 else { return settle(segments[0]) }
        guard !segments.isEmpty else { return discard(as: .failed) }
        return startJoin(segments.map(\.path), range: nil, path: original + ".joined\(joins).mp4")
    }

    private mutating func startJoin(_ paths: [String], range: Range<Double>?, path: String) -> [Effect] {
        joins += 1
        join = range == nil ? .segments(joins) : .trim(joins)
        files.append(path)
        return [.join(joins, paths, range: range, path: path)]
    }

    private mutating func joined(_ id: Int, _ take: Take?) -> [Effect] {
        let valid = take.flatMap { $0.seconds.isFinite && $0.seconds > 0 ? $0 : nil }
        switch join {
        case .segments(id):
            join = .none
            if !isOpen && valid == nil { return discard(as: .failed) }
            return valid.map { settle($0) } ?? keepSegment()
        case .trim(id):
            join = .none
            guard let valid else { return [] }
            let old = files.filter { $0 != valid.path && $0 != original }
            (segments, reached) = ([valid], valid.seconds >= Self.limit)
            return drop(old) + settle(valid)
        default:
            return []
        }
    }

    private mutating func settle(_ take: Take) -> [Effect] {
        let isSent = phase == .stopping, notice = isCut ? [Effect.notStored(seconds: take.seconds, isSent: isSent)] : []
        (result, isCut) = (take, false)
        return enter(isSent ? .finished : .paused) + (isSent || !hasDevice ? [.closeCapture] : []) + notice
    }

    private mutating func loseSegment() -> [Effect] {
        hasDevice = false
        if case .segments = join { return [] }
        (writer, current, isCut) = (.none, 0, true)
        guard completed >= Self.shortest else { return loseAll() }
        if phase == .recording { phase = .pausing }
        return compose()
    }

    private mutating func keepSegment() -> [Effect] {
        guard let kept = segments.max(by: { $0.seconds < $1.seconds }), kept.seconds >= Self.shortest else { return loseAll() }
        (segments, reached, isCut) = ([kept], kept.seconds >= Self.limit, true)
        return settle(kept)
    }

    private mutating func loseAll() -> [Effect] { discard(as: .failed) + [.notStored(seconds: nil, isSent: false)] }

    private mutating func stop() -> [Effect] {
        let old = phase, stopping = enter(.stopping)
        if case .trim = join { join = .none }
        switch old {
        case .recording where total >= Self.shortest:
            return stopping + end()
        case .pausing:
            return stopping
        case .starting where completed >= Self.shortest:
            return stopping + compose()
        case .paused where completed >= Self.shortest:
            return stopping + [.abandonJoin] + (result.map { settle($0) } ?? discard(as: .failed))
        default:
            return stopping + discard(as: .stopped)
        }
    }

    private mutating func discard(as phase: Phase) -> [Effect] {
        (writer, join, result) = (.none, .none, nil)
        return enter(phase) + [.abandonJoin, .closeCapture]
    }

    private mutating func drop(_ paths: [String]) -> [Effect] {
        files.removeAll(where: paths.contains)
        return paths.isEmpty ? [] : [.remove(paths)]
    }
}
