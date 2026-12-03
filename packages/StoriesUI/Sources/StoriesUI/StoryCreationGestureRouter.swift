import AppKit

struct StoryDragVelocity {
    private var samples: [(time: TimeInterval, point: CGPoint)] = []

    mutating func reset() {
        samples.removeAll()
    }

    mutating func add(_ point: CGPoint, at time: TimeInterval) {
        samples.append((time, point))
        samples.removeAll { time - $0.time > 0.1 }
    }

    var velocity: CGPoint {
        guard let first = samples.first, let last = samples.last, last.time - first.time > 0.001 else { return .zero }
        let interval = CGFloat(last.time - first.time)
        return CGPoint(x: (last.point.x - first.point.x) / interval, y: (last.point.y - first.point.y) / interval)
    }
}

struct StoryFramingGestureSet {
    enum Kind: Hashable {
        case drag
        case magnify
        case rotate
    }

    private var active = Set<Kind>()
    private(set) var cancelled = false

    var isEmpty: Bool { active.isEmpty }

    func contains(_ kind: Kind) -> Bool {
        active.contains(kind)
    }

    mutating func begin(_ kind: Kind) {
        if active.isEmpty {
            cancelled = false
        }
        active.insert(kind)
    }

    mutating func end(_ kind: Kind, cancelled isCancelled: Bool) -> Bool {
        guard active.remove(kind) != nil else { return false }
        if isCancelled {
            cancelled = true
        }
        return active.isEmpty
    }

    mutating func reset() {
        active.removeAll()
        cancelled = false
    }
}

struct StoryCollageTileDrag {
    var trimStarted = false
    var lastTranslation = CGPoint.zero
    var dragging = false

    mutating func reset() {
        self = StoryCollageTileDrag()
    }
}

protocol StoryScrollSwipeHost: AnyObject {
    var swipeBounds: CGSize { get }
    var swipeIsEditor: Bool { get }
    var swipeEditorMode: StoryEditorDismissal? { get }
    var swipeCanDismissCamera: Bool { get }
    func swipeUpdateEditor(_ mode: StoryEditorDismissal, translation: CGFloat) -> Bool
    func swipeSettleEditor(complete: Bool, mode: StoryEditorDismissal)
    func swipeUpdateCamera(progress: CGFloat)
    func swipeSettleCamera(complete: Bool)
    func swipeEnhance(delta: CGFloat, width: CGFloat) -> Bool
    func swipeEndEnhance()
}

final class StoryScrollSwipeRouter {
    struct Sample {
        let phase: String
        let dx: CGFloat
        let dy: CGFloat
        let time: TimeInterval
        let inStage: Bool
    }

    weak var host: StoryScrollSwipeHost?
    private(set) var delta = CGPoint.zero
    private(set) var cameraProgress: CGFloat = 0
    private var handled = false
    private var cameraDismissal = false
    private var enhancing = false
    private var editorMode: StoryEditorDismissal?
    private var sampleTime: TimeInterval?
    private var velocity: CGFloat = 0

    var isEditorDismissing: Bool { editorMode != nil }
    var isCameraDismissing: Bool { cameraDismissal }
    var isEnhancing: Bool { enhancing }

    func reset() {
        delta = .zero
        cameraProgress = 0
        handled = false
        cameraDismissal = false
        enhancing = false
        editorMode = nil
        sampleTime = nil
        velocity = 0
    }

    func handle(_ sample: Sample) {
        guard let host else { return }
        let size = host.swipeBounds
        if sample.phase == "ended" || sample.phase == "cancelled" {
            if let mode = editorMode {
                let recent = sampleTime.map { sample.time - $0 < 0.08 ? velocity : 0 } ?? 0
                let complete = mode.completes(translation: delta.y, velocity: recent, height: size.height,
                                              cancelled: sample.phase == "cancelled" || host.swipeEditorMode == nil)
                editorMode = nil
                host.swipeSettleEditor(complete: complete, mode: mode)
            }
            if cameraDismissal {
                let complete = StoryCameraDismissal.completes(progress: cameraProgress, cancelled: sample.phase == "cancelled")
                cameraDismissal = false
                host.swipeSettleCamera(complete: complete && host.swipeCanDismissCamera)
            }
            if enhancing {
                host.swipeEndEnhance()
            }
            enhancing = false
            return
        }
        if sample.phase == "began" {
            if cameraDismissal {
                cameraDismissal = false
                host.swipeSettleCamera(complete: false)
            }
            if let mode = editorMode {
                editorMode = nil
                host.swipeSettleEditor(complete: false, mode: mode)
                return
            }
            delta = .zero
            sampleTime = nil
            velocity = 0
            handled = false
            enhancing = false
        }
        if sample.phase.isEmpty {
            return
        }
        delta.x += sample.dx
        delta.y += sample.dy
        if let previous = sampleTime, sample.time > previous {
            velocity = sample.dy / max(0.008, CGFloat(sample.time - previous))
        }
        sampleTime = sample.time
        let editing = host.swipeIsEditor
        if let mode = editorMode {
            if host.swipeUpdateEditor(mode, translation: delta.y) {
                editorMode = nil
            }
        } else if !handled, editing, sample.inStage, StoryEditorDismissal.begins(with: delta), let mode = host.swipeEditorMode {
            handled = true
            editorMode = mode
            if host.swipeUpdateEditor(mode, translation: delta.y) {
                editorMode = nil
            }
        } else if cameraDismissal {
            cameraProgress = StoryCameraDismissal.progress(translation: delta.x, width: size.width)
            host.swipeUpdateCamera(progress: cameraProgress)
        } else if !handled, !editing, StoryCameraDismissal.begins(with: delta), host.swipeCanDismissCamera {
            handled = true
            cameraDismissal = true
            cameraProgress = StoryCameraDismissal.progress(translation: delta.x, width: size.width)
            host.swipeUpdateCamera(progress: cameraProgress)
        } else if enhancing {
            _ = host.swipeEnhance(delta: sample.dx, width: size.width)
        } else if !handled, editing, max(abs(delta.x), abs(delta.y)) > 10 {
            handled = true
            if sample.inStage, abs(delta.x) > abs(delta.y), host.swipeEnhance(delta: delta.x, width: size.width) {
                enhancing = true
            }
        }
    }
}

enum StoryDragRoute: Equatable {
    case ignored
    case dualPreview
    case collage
    case framing
}
