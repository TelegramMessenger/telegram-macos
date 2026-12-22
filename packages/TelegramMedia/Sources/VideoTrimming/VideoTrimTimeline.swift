import Foundation
import AVFoundation
import LoomCore
import SwiftSignalKit
import PlatformServices

public final class VideoTrimTimeline {
    public static let handleWidth = VideoTrimModel.handleWidth
    static let maximumThumbnails: CGFloat = 64

    private struct Run {
        let start: Double
        let end: Double
        let id: Int
        let startedAt: CFTimeInterval
        let hold: Double
    }

    private struct Observer {
        let generation: Int
        let index: Int
        let update: (CGImage?) -> Void
    }

    public let id: String
    private var model = VideoTrimModel()
    private let statePromise = ValuePromise<Value>(.null, ignoreRepeated: true)
    private var run: Run?
    private var runCounter = 0
    private var thumbnails: [CGImage] = []
    private var waveform: [Double] = []
    private var thumbnailWidth: CGFloat?
    private var thumbnailGeneration = 0
    private var observers: [Int: Observer] = [:]
    private var observerCounter = 0
    private let thumbnailsDisposable = MetaDisposable()
    private var requestedThumbnails: (count: Int, size: CGSize)?
    private var thumbnailRequest = 0
    private var appliedThumbnailRequest = 0
    private var voiceOverTimer: Foundation.Timer?
    private var crossingTimers: [Foundation.Timer] = []
    private var crossingRun = 0
    private var crossingFrame: CGRect?
    var clock: () -> CFTimeInterval = { ProcessInfo.processInfo.systemUptime }

    public var onBeginTrimming: (() -> Void)?
    public var onTrim: ((Double, Double, Bool) -> Void)?
    public var onEndTrimming: (() -> Void)?
    public var onBeginSeeking: (() -> Void)?
    public var onSeek: ((Double) -> Void)?
    public var onEndSeeking: (() -> Void)?
    public var onSelectTrack: (() -> Void)?
    public var onMoveCollapsedTrack: ((CGFloat) -> Void)? {
        didSet {
            model.canMoveCollapsedTrack = onMoveCollapsedTrack != nil
        }
    }

    public var onWidthChange: (() -> Void)?

    public var adjoiningTrackFrame: CGRect? {
        didSet {
            if oldValue != adjoiningTrackFrame {
                publish()
            }
        }
    }

    public init(id: String) {
        self.id = id
        publish()
    }

    deinit {
        thumbnailsDisposable.dispose()
        voiceOverTimer?.invalidate()
        crossingTimers.forEach { $0.invalidate() }
    }

    public var state: Signal<Value, NoError> {
        return statePromise.get()
    }

    public var duration: Double {
        return model.duration
    }

    public var position: Double {
        return estimatedPosition()
    }

    public var isRunning: Bool {
        return run != nil
    }

    public var stripWidth: CGFloat {
        return model.stripWidth
    }

    public var isInteracting: Bool {
        return model.drag != nil
    }

    public var isCollapsedTrack: Bool {
        get { return model.isCollapsedTrack }
        set {
            guard model.isCollapsedTrack != newValue else { return }
            model.isCollapsedTrack = newValue
            publish()
        }
    }

    public var usesStoryTrimming: Bool {
        get { return model.usesStoryTrimming }
        set {
            guard model.usesStoryTrimming != newValue else { return }
            model.usesStoryTrimming = newValue
            publish()
        }
    }

    public var minimumDuration: Double {
        get { return model.minimumDuration }
        set { model.minimumDuration = newValue }
    }

    public var maximumDuration: Double? {
        get { return model.maximumDuration }
        set { model.maximumDuration = newValue }
    }

    public var isEnabled: Bool {
        get { return model.isEnabled }
        set {
            guard model.isEnabled != newValue else { return }
            model.isEnabled = newValue
            publish()
        }
    }

    public var isTrimmingEnabled: Bool {
        get { return model.isTrimmingEnabled }
        set {
            guard model.isTrimmingEnabled != newValue else { return }
            model.isTrimmingEnabled = newValue
            publish()
        }
    }

    public func setWidth(_ width: CGFloat) {
        guard width.isFinite, width != model.width else { return }
        applyLayout(width: width, height: nil)
        publish()
        onWidthChange?()
    }

    public func setLayout(width: CGFloat, height: CGFloat?, adjoining: CGRect?) {
        let widthChanged = width.isFinite && width != model.width
        let heightChanged = height.map { $0.isFinite && $0 != model.height } ?? false
        if widthChanged || heightChanged {
            applyLayout(width: width.isFinite ? width : model.width, height: height)
        }
        adjoiningTrackFrame = adjoining
        publish()
        if widthChanged {
            onWidthChange?()
        }
    }

    private func applyLayout(width: CGFloat, height: CGFloat?) {
        let resumed = run.map { (position: currentRunPosition($0), end: $0.end, hold: remainingHold($0)) }
        model.width = width
        if let height, height.isFinite {
            model.height = height
        }
        if let resumed {
            model.setPosition(resumed.position)
            startRun(from: resumed.position, until: resumed.end, after: resumed.hold)
        }
    }

    public func update(duration: Double, trimStart: Double, trimEnd: Double, position: Double) {
        run = nil
        model.update(duration: duration, trimStart: trimStart, trimEnd: trimEnd, position: position)
        publish()
    }

    public func setPosition(_ position: Double) {
        run = nil
        model.setPosition(position)
        publish()
    }

    public func play(from position: Double, until end: Double? = nil, after delay: Double = 0) {
        model.setPosition(position)
        startRun(from: position, until: end, after: delay)
        publish()
    }

    public func setThumbnails(_ images: [CGImage], width: CGFloat? = nil) {
        applyThumbnails(images, width: width, replacing: true)
    }

    public func setWaveform(_ levels: [Double]) {
        guard levels != waveform else { return }
        waveform = levels
        publish()
    }

    public func requestThumbnails(asset: AVAsset, composition: AVVideoComposition? = nil, displaySize: CGSize, generateThumbnails: @escaping (AVAsset, AVVideoComposition?, CGSize, Int) -> Signal<([CGImage], Bool), NoError>) {
        let width = model.stripWidth
        guard width.isFinite, width > 1, displaySize.width.isFinite, displaySize.height.isFinite, displaySize.width > 0, displaySize.height > 0 else { return }
        let aspect = max(0.5, displaySize.width / displaySize.height)
        var thumbWidth = ceil(VideoTrimModel.stripHeight * aspect)
        if ceil(width / thumbWidth) > VideoTrimTimeline.maximumThumbnails {
            thumbWidth = ceil(width / VideoTrimTimeline.maximumThumbnails)
        }
        let thumbnailSize = NSMakeSize(thumbWidth, VideoTrimModel.stripHeight)
        let pixelSize = thumbnailSize.multipliedByScreenScale()
        guard pixelSize.width.isFinite, pixelSize.height.isFinite, pixelSize.width > 0, pixelSize.height > 0, pixelSize.width <= 4096, pixelSize.height <= 4096, let count = Int(exactly: ceil(width / thumbWidth)), count > 0, count <= Int(VideoTrimTimeline.maximumThumbnails) else { return }
        if let requested = requestedThumbnails, requested.count == count, requested.size == pixelSize {
            return
        }
        requestedThumbnails = (count, pixelSize)
        thumbnailRequest += 1
        let request = thumbnailRequest
        let signal = generateThumbnails(asset, composition, thumbnailSize, count) |> deliverOnMainQueue
        thumbnailsDisposable.set(signal.start(next: { [weak self] images, _ in
            guard let self, self.thumbnailRequest == request, !images.isEmpty else { return }
            let isFirst = self.appliedThumbnailRequest != request
            self.appliedThumbnailRequest = request
            self.applyThumbnails(images, width: thumbWidth, replacing: isFirst)
        }))
    }

    public func cancelThumbnails() {
        thumbnailRequest += 1
        thumbnailsDisposable.set(nil)
        requestedThumbnails = nil
    }

    public func press(x: CGFloat) {
        perform(model.press(x: x))
    }

    public func move(dx: CGFloat) {
        perform(model.move(dx: dx))
    }

    public func release(x: CGFloat) {
        perform(model.release(x: x))
    }

    public func step(forward: Bool) {
        perform(model.step(forward: forward))
    }

    public func activate() {
        perform(model.activation())
    }

    func observeThumbnail(generation: Int, index: Int, update: @escaping (CGImage?) -> Void) -> () -> Void {
        if generation == thumbnailGeneration, thumbnails.indices.contains(index) {
            update(thumbnails[index])
        }
        observerCounter += 1
        let token = observerCounter
        observers[token] = Observer(generation: generation, index: index, update: update)
        return { [weak self] in
            self?.observers[token] = nil
        }
    }

    private func applyThumbnails(_ images: [CGImage], width: CGFloat?, replacing: Bool) {
        if replacing || images.count != thumbnails.count {
            thumbnailGeneration += 1
            thumbnails = images
            thumbnailWidth = width
            publish()
            return
        }
        for (index, image) in images.enumerated() where thumbnails[index] !== image {
            thumbnails[index] = image
            for observer in observers.values where observer.generation == thumbnailGeneration && observer.index == index {
                observer.update(image)
            }
        }
    }

    private func startRun(from position: Double, until end: Double?, after delay: Double = 0) {
        let finish = min(model.duration, end ?? model.trimEnd)
        guard finish - position > 0.01 else {
            run = nil
            return
        }
        runCounter += 1
        run = Run(start: position, end: finish, id: runCounter, startedAt: clock(), hold: max(0, delay))
    }

    private func currentRunPosition(_ run: Run) -> Double {
        return min(run.end, max(run.start, run.start + clock() - run.startedAt - run.hold))
    }

    private func remainingHold(_ run: Run) -> Double {
        return max(0, run.hold - (clock() - run.startedAt))
    }

    private func perform(_ effects: [VideoTrimModel.Effect]) {
        for effect in effects {
            switch effect {
            case .beginTrimming:
                run = nil
                onBeginTrimming?()
            case let .trim(start, end, isRight):
                onTrim?(start, end, isRight)
            case .endTrimming:
                onEndTrimming?()
            case .beginSeeking:
                run = nil
                onBeginSeeking?()
            case let .seek(time):
                onSeek?(time)
            case .endSeeking:
                onEndSeeking?()
            case .selectTrack:
                onSelectTrack?()
            case let .moveCollapsedTrack(delta):
                onMoveCollapsedTrack?(delta)
            }
        }
        publish()
    }

    private func estimatedPosition() -> Double {
        guard let run else {
            return model.position
        }
        return currentRunPosition(run)
    }

    private func updateVoiceOverTimer() {
        let needsTimer = run != nil && Platform.current.accessibility.voiceOverEnabled
        if needsTimer {
            if voiceOverTimer == nil {
                let timer = Foundation.Timer(timeInterval: 0.5, repeats: true, block: { [weak self] _ in
                    self?.publish()
                })
                RunLoop.main.add(timer, forMode: .common)
                voiceOverTimer = timer
            }
        } else if let timer = voiceOverTimer {
            timer.invalidate()
            voiceOverTimer = nil
        }
    }

    var adjoiningCrossingDelays: [Double] {
        guard let run, let frame = adjoiningTrackFrame else {
            return []
        }
        let elapsed = clock() - run.startedAt
        var delays: [Double] = []
        for edge in [frame.minX, frame.maxX] {
            let position = model.value(for: edge)
            guard position > run.start, position < run.end else {
                continue
            }
            let delay = position - run.start + run.hold - elapsed
            if delay > 0 {
                delays.append(delay)
            }
        }
        return delays.sorted()
    }

    private func updateCrossingTimers() {
        let id = run?.id ?? 0
        if id == crossingRun, crossingFrame == adjoiningTrackFrame {
            return
        }
        crossingRun = id
        crossingFrame = adjoiningTrackFrame
        crossingTimers.forEach { $0.invalidate() }
        crossingTimers = adjoiningCrossingDelays.map { delay in
            let timer = Foundation.Timer(timeInterval: delay + 0.02, repeats: false, block: { [weak self] _ in
                self?.publish()
            })
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    private func publish() {
        updateVoiceOverTimer()
        updateCrossingTimers()
        statePromise.set(record())
    }

    private func record() -> Value {
        let layout = model.layout
        let strip = layout.strip
        let stillHead = model.playhead(at: estimatedPosition(), adjoining: adjoiningTrackFrame)
        var playheadX = stillHead.frame.minX
        var from = playheadX
        var moving = false
        var runDuration = 0.0
        var runHold = 0.0
        var runId = 0
        if let run {
            let start = model.playhead(at: run.start, adjoining: adjoiningTrackFrame).frame.minX
            let end = model.playhead(at: run.end, adjoining: adjoiningTrackFrame).frame.minX
            if start != end {
                moving = true
                from = start
                playheadX = end
                runDuration = run.end - run.start + run.hold
                runHold = runDuration > 0 ? run.hold / runDuration : 0
                runId = run.id
            }
        }
        let count = thumbnails.count
        let thumbWidth = thumbnailWidth ?? model.stripWidth / CGFloat(max(1, count))
        let playhead: [String: Value] = [
            "x": .double(Double(playheadX)),
            "y": .double(Double(stillHead.frame.minY)),
            "h": .double(Double(stillHead.frame.height)),
            "hidden": .bool(stillHead.isHidden),
            "moving": .bool(moving),
            "from": .double(Double(from)),
            "duration": .double(runDuration),
            "run": .int(runId),
            "hold": .double(runHold),
        ]
        let thumbs: [String: Value] = [
            "count": .int(count),
            "width": .double(Double(thumbWidth)),
            "generation": .int(thumbnailGeneration),
        ]
        let canTrim = model.isEnabled && model.isTrimmingEnabled && !model.isCollapsedTrack
        let fields: [String: Value] = [
            "w": .double(Double(model.stripWidth)),
            "h": .double(Double(model.height)),
            "stripY": .double(Double(strip.minY)),
            "stripH": .double(Double(strip.height)),
            "thumbs": .record(thumbs),
            "wave": .list(waveform.map(Value.double)),
            "frame": .bool(layout.showsFrame),
            "frameX": .double(Double(layout.frame.minX)),
            "frameW": .double(Double(layout.frame.width)),
            "framePath": .string(layout.framePath),
            "color": .string(layout.color),
            "curtainLeftW": .double(Double(layout.curtainLeftWidth)),
            "curtainRightX": .double(Double(layout.curtainRightX)),
            "curtainRightW": .double(Double(layout.curtainRightWidth)),
            "gripLeftX": .double(Double(layout.leftGripX)),
            "gripRightX": .double(Double(layout.rightGripX)),
            "gripY": .double(Double(layout.gripY)),
            "handleLeftX": .double(Double(layout.leftHandle.minX)),
            "handleRightX": .double(Double(layout.rightHandle.minX)),
            "handleW": .double(Double(layout.leftHandle.width)),
            "playhead": .record(playhead),
            "collapsed": .bool(model.isCollapsedTrack),
            "enabled": .bool(model.isEnabled),
            "canTrim": .bool(canTrim),
            "value": .double((estimatedPosition() * 10).rounded() / 10),
        ]
        return .record(fields)
    }
}
