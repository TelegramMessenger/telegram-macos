import Foundation

package struct StudioHunk: Equatable {
    package let oldStart: Int
    package let oldCount: Int
    package let newLines: [String]
}

package enum StudioDiff {
    package static func lines(_ text: String) -> [String] {
        var text = text
        text.makeContiguousUTF8()
        let bytes = text.utf8
        var out: [String] = [], start = bytes.startIndex
        while let end = bytes[start...].firstIndex(of: UInt8(ascii: "\n")) {
            let next = bytes.index(after: end)
            out.append(String(text[start..<next]))
            start = next
        }
        if start < bytes.endIndex { out.append(String(text[start...])) }
        return out
    }

    package static func hunks(_ old: String, _ new: String) -> [StudioHunk] {
        let a = lines(old), b = lines(new)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let middleA = Array(a[prefix..<(a.count - suffix)])
        let middleB = Array(b[prefix..<(b.count - suffix)])
        if middleA.isEmpty && middleB.isEmpty { return [] }
        if middleA.isEmpty || middleB.isEmpty || middleA.count * middleB.count > 4_000_000 {
            return [StudioHunk(oldStart: prefix, oldCount: middleA.count, newLines: middleB)]
        }
        let n = middleA.count, m = middleB.count
        let steps = steps(middleA, middleB)
        var hunks: [StudioHunk] = []
        var i = 0, j = 0
        var start: Int?
        var removed = 0
        var added: [String] = []
        func flush() {
            if let begin = start, removed > 0 || !added.isEmpty {
                hunks.append(StudioHunk(oldStart: prefix + begin, oldCount: removed, newLines: added))
            }
            start = nil
            removed = 0
            added = []
        }
        while i < n || j < m {
            let step = i == n ? .add : j == m ? .remove : steps[i * m + j]
            switch step {
            case .keep:
                flush()
                i += 1
                j += 1
            case .add:
                if start == nil { start = i }
                added.append(middleB[j])
                j += 1
            case .remove:
                if start == nil { start = i }
                removed += 1
                i += 1
            }
        }
        flush()
        return hunks
    }

    private enum Step: UInt8 {
        case add, remove, keep
    }

    private static func steps(_ old: [String], _ new: [String]) -> [Step] {
        var numbers: [String: Int32] = [:]
        func number(_ line: String) -> Int32 {
            let next = Int32(numbers.count), known = numbers[line, default: next]
            if known == next { numbers[line] = next }
            return known
        }
        let width = new.count, added = new.map(number)
        var steps = [Step](repeating: .add, count: old.count * width), lengths = [Int32](repeating: 0, count: width)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            let line = number(old[i]), row = i * width
            var right: Int32 = 0, diagonal: Int32 = 0
            for j in stride(from: width - 1, through: 0, by: -1) {
                let below = lengths[j]
                if added[j] == line {
                    right = diagonal + 1
                    steps[row + j] = .keep
                } else if below > right {
                    right = below
                    steps[row + j] = .remove
                }
                lengths[j] = right
                diagonal = below
            }
        }
        return steps
    }
}

public protocol StudioEditorSurface: AnyObject {
    var path: String? { get }
    var text: String { get }
    var problems: [String] { get }
    var onUserEdit: ((String) -> Void)? { get set }
    func show(path: String, text: String)
    func replace(_ range: NSRange, with text: String)
    func mark(inserted: NSRange?, removed: NSRange?, caret: Int?)
    func clearMarks()
    func setEditable(_ editable: Bool)
    func compileIfReady()
}

public extension StudioEditorSurface {
    var problems: [String] { [] }
    func compileIfReady() {}
}

public final class StudioEditStreamer {
    struct Job {
        let path: String
        let old: String?
        let new: String
        let completion: () -> Void
    }

    public weak var surface: StudioEditorSurface?
    public var charactersPerTick = 14
    public var tick: TimeInterval = 1.0 / 60.0
    public var removalPause: TimeInterval = 0.12
    public var liveCompileInterval: TimeInterval = 0.25
    public var onStateChange: (() -> Void)?
    public private(set) var writtenCharacters = 0
    public private(set) var currentPath: String?
    private var jobs: [Job] = []
    private var active: Job?
    private var generation = 0
    private var clearWork: DispatchWorkItem?
    private var lastLiveCompile: TimeInterval = 0

    public init() {}

    public var isStreaming: Bool { active != nil || !jobs.isEmpty }

    public func enqueue(path: String, from old: String? = nil, text: String, completion: @escaping () -> Void = {}) {
        jobs.append(Job(path: path, old: old, new: text, completion: completion))
        if active == nil { next() }
    }

    public func finishNow() {
        generation += 1
        let pending = (active.map { [$0] } ?? []) + jobs
        active = nil
        jobs = []
        for job in pending {
            if let surface {
                if surface.path != job.path { surface.show(path: job.path, text: job.new) }
                else if surface.text != job.new { surface.replace(NSRange(location: 0, length: (surface.text as NSString).length), with: job.new) }
            }
        }
        surface?.clearMarks()
        surface?.setEditable(true)
        currentPath = nil
        onStateChange?()
        for job in pending { job.completion() }
    }

    private func next() {
        guard active == nil else { return }
        guard !jobs.isEmpty else {
            currentPath = nil
            surface?.setEditable(true)
            scheduleClear()
            onStateChange?()
            return
        }
        let job = jobs.removeFirst()
        active = job
        currentPath = job.path
        clearWork?.cancel()
        guard let surface else {
            finish(job)
            return
        }
        surface.setEditable(false)
        if surface.path != job.path { surface.show(path: job.path, text: job.old ?? "") }
        onStateChange?()
        let hunks = StudioDiff.hunks(surface.text, job.new)
        run(job, hunks: hunks[...], shift: 0, generation: generation)
    }

    private func finish(_ job: Job) {
        if let surface, surface.path == job.path, surface.text != job.new {
            surface.replace(NSRange(location: 0, length: (surface.text as NSString).length), with: job.new)
        }
        surface?.compileIfReady()
        active = nil
        job.completion()
        next()
    }

    private func later(_ delay: TimeInterval, generation: Int, _ body: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.generation == generation else { return }
            body()
        }
    }

    private func run(_ job: Job, hunks: ArraySlice<StudioHunk>, shift: Int, generation: Int) {
        guard let surface, let hunk = hunks.first else {
            finish(job)
            return
        }
        let current = StudioDiff.lines(surface.text)
        let startLine = min(current.count, hunk.oldStart + shift)
        let location = current.prefix(startLine).reduce(0) { $0 + ($1 as NSString).length }
        let removedLength = current.dropFirst(startLine).prefix(hunk.oldCount).reduce(0) { $0 + ($1 as NSString).length }
        let insertion = Array(hunk.newLines.joined())
        let nextShift = shift + hunk.newLines.count - hunk.oldCount
        let rest = hunks.dropFirst()
        let type = { [weak self] in
            guard let self else { return }
            if removedLength > 0 { surface.replace(NSRange(location: location, length: removedLength), with: "") }
            self.type(job, insertion[...], at: location, typed: 0, generation: generation) { [weak self] in
                self?.run(job, hunks: rest, shift: nextShift, generation: generation)
            }
        }
        if removedLength > 0 && charactersPerTick > 0 {
            surface.mark(inserted: nil, removed: NSRange(location: location, length: removedLength), caret: location)
            later(removalPause, generation: generation, type)
        } else {
            type()
        }
    }

    private func type(_ job: Job, _ characters: ArraySlice<Character>, at location: Int, typed: Int, generation: Int, done: @escaping () -> Void) {
        guard let surface else { done(); return }
        guard !characters.isEmpty else {
            done()
            return
        }
        let size = charactersPerTick > 0 ? charactersPerTick : characters.count
        let chunk = String(characters.prefix(size))
        let length = (chunk as NSString).length
        surface.replace(NSRange(location: location + typed, length: 0), with: chunk)
        writtenCharacters += chunk.count
        surface.mark(inserted: NSRange(location: location, length: typed + length), removed: nil, caret: location + typed + length)
        if chunk.contains("\n") {
            let now = Date.timeIntervalSinceReferenceDate
            if now - lastLiveCompile >= liveCompileInterval {
                lastLiveCompile = now
                surface.compileIfReady()
            }
        }
        let rest = characters.dropFirst(size)
        if charactersPerTick <= 0 {
            self.type(job, rest, at: location, typed: typed + length, generation: generation, done: done)
        } else {
            later(tick, generation: generation) { [weak self] in
                self?.type(job, rest, at: location, typed: typed + length, generation: generation, done: done)
            }
        }
    }

    private func scheduleClear() {
        clearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.surface?.clearMarks() }
        clearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }
}
