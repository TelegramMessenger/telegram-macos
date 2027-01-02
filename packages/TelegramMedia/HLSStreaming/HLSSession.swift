import Foundation
import RangeSet
import SwiftSignalKit
import TelegramCore
import TelegramRust

public struct HLSPartKey: Hashable {
    public let quality: Int
    public let index: Int

    public init(quality: Int, index: Int) { (self.quality, self.index) = (quality, index) }
}

public struct HLSBuffer {
    public let parts: [(key: HLSPartKey, start: Double, end: Double)]
    public let duration: Double?
    public let startNotBefore: Double?
    public let status: (RangeSet<Int64>, Int64)?
}

public final class HLSSession {
    public typealias Track = (start: Double, duration: Double)

    public struct Event {
        fileprivate let step: UInt64
        fileprivate var numbers: [UInt64] = []
        fileprivate var rest = Data()

        public static let firstFrame = Event(step: 13)
        public static let willSeek = Event(step: 14)
        public static let play = Event(step: 15)
        public static let pause = Event(step: 16)
        fileprivate static let close = Event(step: 17)

        public static func made(_ part: HLSPartKey, audio: Track?, video: Track?) -> Event {
            let times = [audio?.start, audio?.duration, video?.start, video?.duration].map { ($0 ?? .nan).bitPattern }
            return Event(step: 6, numbers: [part.quality.word, part.index.word] + times)
        }

        public static func playhead(_ position: Double, isPlaying: Bool, rate: Double) -> Event {
            Event(step: 10, numbers: [position.bitPattern, isPlaying ? 1 : 0, rate.bitPattern])
        }

        public static func seek(_ position: Double) -> Event { Event(step: 11, numbers: [position.bitPattern]) }

        public static func status(isBuffering: Bool, isPlayRequested: Bool) -> Event {
            Event(step: 12, numbers: [isBuffering ? 1 : 0, isPlayRequested ? 1 : 0])
        }

        fileprivate static func pick(_ quality: Int?) -> Event { Event(step: 9, numbers: [quality == nil ? 0 : 1, (quality ?? 0).word]) }
    }

    private let id: UInt64
    private let engine: TelegramEngine
    private let userLocation: MediaResourceUserLocation
    private let fileId: Int64
    private let playlists: [Int: FileMediaReference]
    private let start: Int
    private let subscriptions = DisposableSet()
    private let disks = DisposableDict<Int>()
    private let fetches = DisposableDict<UInt64>()
    private var priorities: [Disposable] = []
    private var events: [Event] = []
    private var isStepping = false

    public let files: [Int: FileMediaReference]
    public private(set) var preferred = UniversalVideoContentVideoQuality.auto
    public var onMake: ((_ part: HLSPartKey, _ header: Range<Int64>, _ segment: Range<Int64>) -> Void)?
    public var onRemove: (([HLSPartKey]) -> Void)?
    public var onShow: ((HLSBuffer) -> Void)?

    public init?(engine: TelegramEngine, userLocation: MediaResourceUserLocation, file: FileMediaReference, quality: UniversalVideoContentVideoQuality) {
        guard let set = HLSQualitySet(baseFile: file) else { return nil }
        let files = set.qualityFiles.filter { ($0.value.media.size ?? 0) > 0 }
        guard let start = HLSVideoContent.qualityKey(keys: Array(files.keys), initialQuality: quality) else { return nil }
        let (fileId, duration) = (file.media.fileId.id, file.media.duration)
        let qualities = files.flatMap { key, file in
            [key.word, (file.media.dimensions?.height ?? 720).word, file.media.fileId.id.word, (file.media.size ?? 0).word, (file.media.duration ?? duration ?? .nan).bitPattern]
        }
        guard let id = hlsAnswer(0, [0, fileId.word, start.word, ProcessInfo.processInfo.systemUptime.bitPattern] + qualities).object else { return nil }
        (self.id, self.engine, self.userLocation, self.fileId, self.files, self.start) = (id, engine, userLocation, fileId, files, start)
        playlists = set.playlistFiles
        if case .quality = quality { preferred = .quality(start) }
    }

    deinit {
        step(.close)
        subscriptions.dispose()
        disks.dispose()
        fetches.dispose()
        priorities.forEach { $0.dispose() }
        _ = loom_bridge_free(id)
    }

    public func open() {
        let resources = engine.resources
        for (quality, file) in files {
            look(quality, isKnown: false)
            let isLoading = resources.status(resource: EngineMediaResource(file.media.resource))
            |> map { status in if case .Fetching(true, _) = status { true } else { false } }
            |> distinctUntilChanged
            listen(isLoading) { Event(step: 1, numbers: [quality.word, $0 ? 1 : 0]) }
        }
        listen(engine.account.networkType) { type in
            let speed = type == .none ? nil : resources.downloadThroughputEstimate(isWifi: type == .wifi)
            return Event(step: 7, numbers: [(speed ?? .nan).bitPattern], rest: Data((type == .none ? "none" : "wifi").utf8))
        }
        listen(engine.account.network.connectionStatus) { status in
            switch status {
            case .online, .updating: Event(step: 8, numbers: [1])
            case .waitingForNetwork, .connecting: Event(step: 8, numbers: [0])
            }
        }
        if case let .quality(quality) = preferred { send(.pick(quality)) }
        for (quality, file) in playlists.sorted(by: { $0.key == start && $1.key != start }) where files[quality] != nil {
            listen(resources.data(resource: EngineMediaResource(file.media.resource))) { data in
                Event(step: 2, numbers: [quality.word, data.isComplete ? 1 : 0], rest: data.isComplete ? data.read() ?? Data() : Data())
            }
        }
    }

    public func send(_ event: Event) {
        events.append(event)
        guard !isStepping else { return }
        isStepping = true
        while !events.isEmpty { step(events.removeFirst()) }
        isStepping = false
    }

    public func prefer(_ quality: UniversalVideoContentVideoQuality) {
        switch quality {
        case .auto: send(.pick(nil))
        case let .quality(key):
            guard files[key] != nil else { return }
            send(.pick(key))
        }
        preferred = quality
    }

    public var qualities: (shown: Int, offered: [Int]) {
        let keys = hlsAnswer(id, [18, 0]).numbers?.map(Int.init) ?? [start]
        return (keys[0], Array(keys.dropFirst()))
    }

    private func listen<T>(_ signal: Signal<T, NoError>, _ event: @escaping (T) -> Event) {
        subscriptions.add((signal |> deliverOnMainQueue).startStrict(next: { [weak self] in self?.send(event($0)) }))
    }

    private func look(_ quality: Int, isKnown: Bool) {
        guard let file = files[quality] else { return }
        var isKnown = isKnown
        let send = { [weak self] (ranges: RangeSet<Int64>) in
            isKnown = true
            self?.send(Event(step: 0, numbers: [quality.word] + ranges.ranges.flatMap { [$0.lowerBound.word, $0.upperBound.word] }))
        }
        let ranges = engine.resources.resourceRangesStatus(resource: EngineMediaResource(file.media.resource)) |> deliverOnMainQueue
        disks.set(ranges.startStrict(next: send, completed: { if !isKnown { send(RangeSet()) } }), forKey: quality)
    }

    private func fetch(_ id: UInt64, _ signal: Signal<EngineFetchResourceSourceType, EngineFetchResourceError>) {
        fetches.set((signal |> deliverOnMainQueue).startStrict(error: { [weak self] _ in
            self?.send(Event(step: 4, numbers: [id]))
        }, completed: { [weak self] in
            self?.send(Event(step: 3, numbers: [id]))
        }), forKey: id)
    }

    private func step(_ event: Event) {
        guard let answer = hlsAnswer(id, [event.step, ProcessInfo.processInfo.systemUptime.bitPattern] + event.numbers, event.rest).bytes else { return }
        var reader = TelegramRustReader(answer)
        while let order = reader.u8(), let count = reader.items(of: 8) {
            let numbers = (0 ..< count).compactMap { _ in reader.word(Int64.self) }
            follow(order, numbers, reader.string() ?? "")
        }
    }

    private func follow(_ order: UInt8, _ numbers: [Int64], _ text: String) {
        func part(_ index: Int) -> HLSPartKey { HLSPartKey(quality: Int(numbers[index]), index: Int(numbers[index + 1])) }
        switch order {
        case 0:
            guard let file = files[Int(numbers[1])] else { return }
            fetch(numbers[0].word, engine.resources.fetch(
                reference: file.resourceReference(file.media.resource), userLocation: userLocation, userContentType: .video,
                range: (numbers[2] ..< numbers[3], .elevated), statsCategory: .video, preferBackgroundReferenceRevalidation: true, continueInBackground: true
            ))
        case 1:
            guard let file = playlists[Int(numbers[1])] else { return }
            fetch(numbers[0].word, engine.resources.fetch(
                reference: file.resourceReference(file.media.resource), userLocation: userLocation, userContentType: MediaResourceUserContentType(file: file.media),
                preferBackgroundReferenceRevalidation: true, continueInBackground: true
            ))
        case 2: fetches.set(nil, forKey: numbers[0].word)
        case 3:
            let timer = numbers[0].word
            Queue.mainQueue().after(numbers[1].real) { [weak self] in self?.send(Event(step: 5, numbers: [timer])) }
        case 4: onMake?(part(0), numbers[2] ..< numbers[3], numbers[4] ..< numbers[5])
        case 5: onRemove?(stride(from: 0, to: numbers.count, by: 2).map(part))
        case 6:
            let first = 4 + 2 * Int(numbers[3])
            let ranges = stride(from: 4, to: first, by: 2).map { numbers[$0] ..< numbers[$0 + 1] }
            let parts = stride(from: first, to: numbers.count, by: 4).map { (key: part($0), start: numbers[$0 + 2].real, end: numbers[$0 + 3].real) }
            let times = numbers[0 ..< 2].map { $0.real.isNaN ? nil : $0.real }
            onShow?(HLSBuffer(parts: parts, duration: times[0], startNotBefore: times[1], status: numbers[2] < 0 ? nil : (RangeSet(ranges), numbers[2])))
        case 7: look(Int(numbers[0]), isKnown: true)
        case 8:
            priorities.forEach { $0.dispose() }
            priorities = numbers[0] == 0 ? [] : files.values.map {
                engine.resources.pushPriorityDownload(resourceId: EngineMediaResource($0.media.resource).id.stringRepresentation, priority: 2)
            }
        default:
            if numbers[0] == 0 { return Logger.shared.log("HLSNative", "\(fileId): \(text)") }
            Logger.shared.log(numbers[0] == 1 ? "HLSStart" : "HLSSession", text)
            #if DEBUG
            NSLog("%@", text)
            #endif
        }
    }
}

func hlsAnswer(_ id: UInt64, _ numbers: [UInt64], _ rest: Data = Data()) -> TelegramRustAnswer {
    var input: [UInt8] = []
    input.reserveCapacity(numbers.count * 8 + rest.count)
    for number in numbers { input.append(littleEndian: number) }
    input += rest
    return telegram_hls(id, input, input.count)
}

extension TelegramRustAnswer {
    var numbers: [Int64]? {
        bytes.map { bytes in
            var reader = TelegramRustReader(bytes)
            return (0 ..< bytes.count / 8).compactMap { _ in reader.word() }
        }
    }
}

extension BinaryInteger {
    var word: UInt64 { UInt64(truncatingIfNeeded: self) }
}

extension Int64 {
    var real: Double { Double(bitPattern: word) }
}
