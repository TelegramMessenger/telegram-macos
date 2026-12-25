import Foundation
import InputDataUI
import LoomCore
import TelegramTheme
import LoomUI
import SwiftSignalKit
import PlatformServices

struct ChatListFolderDragCompletion {
    private(set) var accepted = false
    private(set) var ended = false
    private(set) var added: Bool?
    private(set) var finished = false

    mutating func accept() {
        accepted = true
    }

    mutating func end() {
        ended = true
    }

    mutating func complete(added: Bool) {
        if self.added == nil {
            self.added = added
        }
    }

    mutating func finish() -> Bool? {
        guard !finished, ended, !accepted || added != nil else {
            return nil
        }
        finished = true
        return added == true
    }
}

struct ChatListFolderDragMotion {
    enum Phase: String {
        case returning
        case landing
        case reappearing
    }

    private static let runtime: Atomic<LoomRuntime> = {
        let source = LoomScreenSource.bundled(id: "chatlist.folder-drag-motion", bundle: .module)
        guard let document = try? source.bundledDocument() else {
            preconditionFailure("Missing folder drag motion")
        }
        return Atomic(value: LoomRuntime(document: document, trust: .app))
    }()

    let frame: NSRect
    let alpha: CGFloat
    let transform: GlassTransform

    init(frame: NSRect, alpha: CGFloat, transform: GlassTransform = .identity) {
        self.frame = frame
        self.alpha = alpha
        self.transform = transform
    }

    static func pickupFrame(anchor: NSRect, reduced: Bool) -> NSRect {
        ChatListSlots(result("pickup", rectValue(anchor), .bool(reduced))).rect("frame")
    }

    static func targetFrame(anchor: NSRect, size: NSSize, added: Bool) -> NSRect {
        let value = result("target", rectValue(anchor), [.double(size.width), .double(size.height)], .bool(added))
        return ChatListSlots(value).rect("frame")
    }

    func value(to target: NSRect, progress: CGFloat, phase: Phase, reducedMotion: Bool, settling: Bool) -> ChatListFolderDragMotion {
        decode(Self.result("motion", record, Self.rectValue(target), .double(progress), .string(phase.rawValue), .bool(reducedMotion), .bool(settling)))
    }

    func duration(to target: NSRect, phase: Phase, reduced: Bool, remaining: TimeInterval?) -> TimeInterval {
        Self.result("duration", Self.rectValue(frame), Self.rectValue(target), .string(phase.rawValue), .bool(reduced), remaining.map(Value.double) ?? .null).asDouble ?? 0
    }

    func animation(to target: NSRect, phase: Phase, reducedMotion: Bool, settling: Bool, duration: TimeInterval) -> (ChatListFolderDragMotion, NSRect, Value)? {
        let sampled = Self.result("playback", record, Self.rectValue(target), .string(phase.rawValue), .bool(reducedMotion), .bool(settling), .double(duration))
        guard case let .record(plan) = sampled, let final = plan["final"], let motion = plan["motion"] else { return nil }
        return (decode(final), ChatListSlots(sampled).rect("panel"), motion)
    }

    private static func result(_ event: String, _ values: Value...) -> Value {
        runtime.with { runtime in
            runtime.handle(event, values)
            return runtime.value(of: "result") ?? .null
        }
    }

    private static func rectValue(_ rect: CGRect) -> Value {
        [.double(rect.minX), .double(rect.minY), .double(rect.width), .double(rect.height)]
    }

    private var record: Value {
        .record([
            "frame": Self.rectValue(frame), "alpha": .double(alpha),
            "transform": [.double(transform.m11), .double(transform.m12), .double(transform.m21), .double(transform.m22)],
        ])
    }

    private func decode(_ value: Value) -> ChatListFolderDragMotion {
        guard case let .record(sample) = value, let alpha = sample["alpha"]?.asDouble,
              let matrix = sample["transform"]?.asList, matrix.count == 4 else { return self }
        var layerTransform = GlassTransform.identity
        if sample["keepsNativeTransform"]?.isTruthy == true {
            layerTransform = transform
        } else {
            layerTransform.m11 = matrix[0].asDouble ?? 1
            layerTransform.m12 = matrix[1].asDouble ?? 0
            layerTransform.m21 = matrix[2].asDouble ?? 0
            layerTransform.m22 = matrix[3].asDouble ?? 1
        }
        return ChatListFolderDragMotion(frame: ChatListSlots(value).rect("frame"), alpha: alpha, transform: layerTransform)
    }
}

final class ChatListFolderDragPresentation {
    private struct Playback {
        let phase: ChatListFolderDragMotion.Phase
        let from: ChatListFolderDragMotion
        let target: NSRect
        let started: TimeInterval
        let duration: TimeInterval
        let reducedMotion: Bool
        let settling: Bool

        func value(at progress: CGFloat) -> ChatListFolderDragMotion {
            from.value(to: target, progress: progress, phase: phase, reducedMotion: reducedMotion, settling: settling)
        }

        init(phase: ChatListFolderDragMotion.Phase, from: ChatListFolderDragMotion, target: NSRect, reducedMotion: Bool, remaining: TimeInterval? = nil) {
            self.phase = phase
            self.from = from
            self.target = target
            self.reducedMotion = reducedMotion
            settling = remaining != nil
            duration = from.duration(to: target, phase: phase, reduced: reducedMotion, remaining: remaining)
            started = PlatformClock.now
        }
    }

    private let origin: ChatListFolderLoomSurface
    private var destination: (() -> CGRect?)?
    private var hiddenSurfaces: [ChatListFolderLoomSurface]
    let image: LoomPixelImage
    let imageSize: NSSize
    private let size: NSSize
    var dragFrame: NSRect = .zero
    private var screenPoint: NSPoint = .zero
    private var state = ChatListFolderDragCompletion()
    private var preview: FloatingPicture?
    private var timeout: Foundation.Timer?
    private var animationTimer: Foundation.Timer?
    private var playback: Playback?
    private var animationId = 0
    private var destinationUnavailable = false
    private var invalidated = false
    var isPresenting: Bool { !invalidated }
    private var completed: ((Bool) -> Void)?

    init?(origin: ChatListFolderLoomSurface, decorations: [ChatListFolderLoomSurface], ink: LoomColor) {
        guard let frame = origin.frame, frame.width > 0, let image = origin.snapshot() else { return nil }
        let images = LoomSnapshotImages()
        images.set(image, for: "preview")
        let scale = CGFloat(image.width) / frame.width
        guard let preview = LoomArtwork.image("chatlist.folder-drag-motion", bundle: .module,
            state: ["previewSize": [.double(frame.width), .double(frame.height)]], colors: ["dragInk": ink],
            images: images, scale: scale, space: .device) else { return nil }
        self.image = preview
        imageSize = NSSize(width: CGFloat(preview.width) / scale, height: CGFloat(preview.height) / scale)
        self.origin = origin
        self.size = frame.size
        self.hiddenSurfaces = [origin] + decorations
    }

    func lift() {
        for surface in hiddenSurfaces {
            surface.hide()
        }
    }

    func move(to point: NSPoint) {
        screenPoint = point
    }

    func accept(destination: (() -> CGRect?)?) {
        self.destination = destination
        state.accept()
    }

    func complete(added: Bool, completed: @escaping (Bool) -> Void) {
        guard !invalidated, !state.finished else { return }
        if self.completed == nil {
            self.completed = completed
        }
        state.complete(added: added)
        finishIfReady()
    }

    func ended(at point: NSPoint) {
        guard !state.ended else { return }
        screenPoint = point
        state.end()
        if !invalidated {
            showPreview()
        }
        finishIfReady()
        if !state.finished, !invalidated {
            let timer = Foundation.Timer(fire: Date(timeIntervalSinceNow: 0.8), interval: 0.8, repeats: false, block: { [self] _ in
                state.complete(added: false)
                finishIfReady()
            })
            timeout = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func restore() {
        for surface in hiddenSurfaces {
            surface.restore()
        }
        hiddenSurfaces.removeAll()
    }

    func invalidate() {
        invalidated = true
        completed = nil
        timeout?.invalidate()
        timeout = nil
        animationTimer?.invalidate()
        animationTimer = nil
        animationId += 1
        playback = nil
        preview = nil
        restore()
    }

    private func showPreview() {
        if dragFrame.isEmpty { dragFrame = NSRect(x: screenPoint.x - imageSize.width / 2, y: screenPoint.y - imageSize.height / 2, width: imageSize.width, height: imageSize.height) }
        preview = Hosts.current.floatingPicture(image, frame: dragFrame)
    }

    private func targetFrame(added: Bool) -> NSRect? {
        guard let rect = added ? destination?() : origin.screenFrame else { return nil }
        return ChatListFolderDragMotion.targetFrame(anchor: rect, size: size, added: added)
    }

    private func visibleMotion() -> ChatListFolderDragMotion? {
        guard let preview else { return nil }
        if let pose = preview.pose { return ChatListFolderDragMotion(frame: pose.frame, alpha: pose.alpha, transform: pose.transform) }
        return playback.map { $0.value(at: CGFloat((PlatformClock.now - $0.started) / $0.duration)) } ?? ChatListFolderDragMotion(frame: dragFrame, alpha: 1)
    }

    private func animate(_ playback: Playback) {
        guard let preview else { return }
        guard let (final, frame, motion) = playback.from.animation(to: playback.target, phase: playback.phase, reducedMotion: playback.reducedMotion, settling: playback.settling, duration: playback.duration) else {
            invalidate()
            return
        }
        animationId += 1
        let id = animationId
        self.playback = playback
        animationTimer?.invalidate()
        let played = preview.play(motion, key: "chatFolderDragMotion", in: frame, to: (final.frame, final.alpha, final.transform)) { [weak self] in
            self?.animationFinished(id)
        }
        guard played else {
            animationFinished(id)
            return
        }
        let timer = Foundation.Timer(timeInterval: 1.0 / 30.0, repeats: true, block: { [weak self] _ in
            self?.validateAnimation()
        })
        animationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func validateAnimation() {
        guard !invalidated, let playback else { return }
        let target = targetFrame(added: playback.phase == .landing)
        let reducedMotion = playback.reducedMotion || Platform.current.accessibility.reduceMotion
        if target == nil && playback.phase == .reappearing {
            invalidate()
            return
        }
        if target == nil && playback.phase == .landing {
            destinationUnavailable = true
        }
        let fade = reducedMotion || target == nil
        if fade == playback.reducedMotion && ((fade && playback.phase != .reappearing) || target == playback.target) {
            return
        }
        guard let current = visibleMotion() else {
            invalidate()
            return
        }
        if fade && playback.phase == .returning {
            restore()
        }
        let remaining = playback.duration - (PlatformClock.now - playback.started)
        animate(Playback(phase: playback.phase, from: current, target: target ?? current.frame, reducedMotion: fade, remaining: remaining))
    }

    private func animationFinished(_ id: Int) {
        guard !invalidated, id == animationId, let playback else { return }
        validateAnimation()
        guard id == animationId, !invalidated else { return }
        self.playback = nil
        animationTimer?.invalidate()
        animationTimer = nil
        if playback.phase == .landing {
            let completed = self.completed
            self.completed = nil
            completed?(!destinationUnavailable)
            guard !invalidated else { return }
            guard let target = targetFrame(added: false) else {
                invalidate()
                return
            }
            let reducedMotion = playback.reducedMotion || Platform.current.accessibility.reduceMotion
            let initial = ChatListFolderDragMotion(frame: target, alpha: 0)
            animate(Playback(phase: .reappearing, from: initial, target: target, reducedMotion: reducedMotion))
        } else {
            restore()
            let timer = Foundation.Timer(fire: Date(timeIntervalSinceNow: 1.0 / 60.0), interval: 1.0 / 60.0, repeats: false, block: { [self] _ in
                guard !invalidated, animationId == id else { return }
                let completed = self.completed
                self.completed = nil
                invalidate()
                completed?(false)
            })
            animationTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func finishIfReady() {
        guard !invalidated, let added = state.finish() else { return }
        timeout?.invalidate()
        timeout = nil
        guard let current = visibleMotion() else {
            restore()
            return
        }
        let target = targetFrame(added: added)
        destinationUnavailable = added && target == nil
        let reducedMotion = Platform.current.accessibility.reduceMotion || target == nil
        if !added && reducedMotion {
            restore()
        }
        animate(Playback(phase: added ? .landing : .returning, from: current, target: target ?? current.frame, reducedMotion: reducedMotion))
    }

    deinit {
        timeout?.invalidate()
        animationTimer?.invalidate()
        restore()
    }
}
