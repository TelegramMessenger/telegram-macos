import Foundation; import InputDataUI
import LoomApp; import LoomCore
import LoomUI
import PlatformServices

func chatListFolderDropContentFrames(_ frames: [NSRect], scale: CGFloat, offset: CGFloat, horizontal: Bool) -> [NSRect] {
    guard let primary = frames.first else { return [] }
    let content = frames.reduce(NSRect.null) { $0.union($1) }
    let growth = (horizontal ? content.width : primary.height) * (scale - 1)
    return frames.enumerated().map { index, rect in
        if horizontal {
            return NSRect(x: content.midX + (rect.minX - content.midX) * scale + offset, y: content.maxY + (rect.minY - content.maxY) * scale, width: rect.width * scale, height: rect.height * scale)
        } else if index < 2 {
            return NSRect(x: primary.maxX + (rect.minX - primary.maxX) * scale, y: primary.minY + (rect.minY - primary.minY) * scale + offset - growth / 2, width: rect.width * scale, height: rect.height * scale)
        } else {
            return rect.offsetBy(dx: 0, dy: offset + growth / 2)
        }
    }
}

private func chatListFolderDropBackdropFrame(content: NSRect, bounds: NSRect) -> NSRect {
    guard !content.isEmpty, !bounds.isEmpty else { return .zero }
    let result = content.insetBy(dx: -6, dy: -4).intersection(bounds)
    return result.isNull ? .zero : result
}

public typealias ChatListFolderDropAppearance = (identity: AnyObject, selected: Bool, images: () -> [(LoomPixelImage?, LoomPixelImage?, LoomPixelImage?)])

let chatListFolderDropAccentDuration: TimeInterval = 0.7

private final class ChatListFolderDropImages: LoomImageSource {
    var images: [String: LoomPixelImage] = [:]

    func handles(_ name: String) -> Bool { images[name] != nil }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

final class ChatListFolderDropOverlay {
    private static let document: Document = {
        let source = LoomScreenSource.bundled(id: "chatlist.folder-drop", bundle: .module)
        guard let document = try? source.bundledDocument() else {
            preconditionFailure("Missing folder drop overlay")
        }
        return document
    }()

    let page: LoomApplicationPage
    var view: any LoomPageView { page.platformView }
    private let images = ChatListFolderDropImages()
    private var generation = 0
    private var order: [Int] = []
    private var plates: [Int: LoomRecord] = [:]
    private var replicas: [Int: [LoomRecord]] = [:]
    private var nextOwner = 0

    init(frame: NSRect, theme: LoomTheme) {
        page = LoomApplicationPage(id: "chatlist.folder-drop", document: Self.document, context: LoomUIContext(theme: theme, localize: { $0 }), initialState: [:], frame: frame, trust: .app)
        page.startSources()
        view.images = images
        view.backgroundToken = "clear"
        view.allowsHitTest = { _ in false }
        view.setAccessibilityElement(false)
        resize(view.bounds)
    }


    func makeOwner() -> Int {
        nextOwner += 1
        order.append(nextOwner)
        return nextOwner
    }

    func image(_ image: LoomPixelImage?) -> String {
        guard let image else { return "" }
        if let existing = images.images.first(where: { $0.value === image })?.key { return existing }
        generation += 1
        let name = "chatFolderDrop.\(generation)"
        images.images[name] = image
        return name
    }

    func resize(_ bounds: NSRect) {
        view.frame.size = bounds.size
        page.set(["size": [.double(bounds.width), .double(bounds.height)]])
    }

    func setPlate(_ plate: LoomRecord?, owner: Int) {
        plates[owner] = plate
    }

    func setReplicas(_ records: [LoomRecord], owner: Int) {
        replicas[owner] = records
    }

    func remove(owner: Int) {
        plates[owner] = nil
        replicas[owner] = nil
        order.removeAll { $0 == owner }
        let used = Set(replicas.values.flatMap { $0 }.flatMap { [$0["idle"], $0["accent"], $0["hover"]].compactMap { $0?.asString } })
        images.images = images.images.filter { used.contains($0.key) }
    }

    func flush() {
        page.set(["reduced": .bool(Platform.current.accessibility.reduceMotion), "plates": .list(order.compactMap { plates[$0].map(Value.record) }),
                  "replicas": .list(order.flatMap { replicas[$0] ?? [] }.map(Value.record))])
        view.updateNow()
    }

    func detach() {
        view.removeFromSuperview()
    }
}

final class ChatListFolderDropHighlight {
    let overlay: ChatListFolderDropOverlay
    private var targetId: Int32?
    private var deadline: TimeInterval = 0
    private var neutralTarget = false
    private var startFrame = NSRect.zero
    private var endFrame = NSRect.zero
    private var startTime: TimeInterval = 0
    private var duration: TimeInterval = 0
    private(set) var isDeferred = false

    init(overlay: ChatListFolderDropOverlay) {
        self.overlay = overlay
    }

    var visibleFrame: NSRect {
        guard duration > 0 else { return endFrame }
        let interpolation = decision("interpolate", record(startFrame), record(endFrame), .double(PlatformClock.now - startTime), .double(duration))
        return ChatListSlots(.record(interpolation)).rect("frame")
    }

    var remaining: TimeInterval {
        return max(0, deadline - PlatformClock.now)
    }

    func seed(_ frame: NSRect, filterId: Int32) {
        guard targetId == nil, !frame.isEmpty else { return }
        let frames = decision("seed", record(frame), .double(overlay.view.bounds.width))
        let frame = ChatListSlots(.record(frames)).rect("frame")
        targetId = filterId
        startFrame = frame
        endFrame = frame
        overlay.view.updateNow()
    }

    func move(to frame: NSRect, filterId: Int32, neutral: Bool, settling: Bool = false) {
        guard let previousId = targetId, !frame.isEmpty else { return }
        let now = PlatformClock.now
        let change = decision("retarget", .record([
            "filter": .int(Int(previousId)), "frame": record(endFrame),
            "deadline": .double(deadline), "neutral": .bool(neutralTarget),
        ]), .record([
            "filter": .int(Int(filterId)), "frame": record(frame), "width": .double(overlay.view.bounds.width),
            "neutral": .bool(neutral), "settling": .bool(settling), "now": .double(now),
        ]))
        if change["tone"]?.asList?.count == 2 {
            neutralTarget = neutral
        }
        let disposition = change["disposition"]?.asString
        isDeferred = disposition == "defer"
        guard disposition == "travel" else {
            overlay.view.updateNow()
            return
        }
        let frame = ChatListSlots(.record(change)).rect("frame")
        let current = visibleFrame
        let travel = decision("travel", record(current), record(frame), change["retargeted"] ?? .bool(false))
        guard let duration = travel["duration"]?.asDouble else { return }
        self.duration = duration
        targetId = filterId
        startFrame = current
        endFrame = frame
        startTime = now
        deadline = now + duration
        overlay.view.updateNow()
    }

    private func decision(_ event: String, _ values: Value...) -> LoomRecord {
        overlay.page.handle(event, values)
        if case let .record(record) = overlay.page.value(of: "result") { return record }
        return [:]
    }

    private func record(_ frame: CGRect) -> Value {
        [.double(frame.minX), .double(frame.minY), .double(frame.width), .double(frame.height)]
    }

    func remove() {
        overlay.page.set(["band": .null])
        overlay.view.updateNow()
    }
}

final class ChatListFolderDropFeedback {
    private struct Images {
        let idle: String
        let accent: String
        let hover: String
    }

    let filterId: Int32
    weak var row: ChatListFolderLoomSurface?
    let contents: [ChatListFolderLoomSurface]
    private let overlay: ChatListFolderDropOverlay
    private let owner: Int
    private let ownsOverlay: Bool
    private let showsPlate: Bool
    private let showsReplicas: Bool
    private var rowOrigin: CGPoint
    private let horizontal: Bool
    private var images: [Images] = []
    private let appearance: ChatListFolderDropAppearance?
    private let banded: Bool
    private var accented: Bool
    private var neutralHover = false
    private var selected = false
    private var plateFrame = NSRect.zero
    private var frames: [NSRect] = []
    private var originalFrames: [NSRect] = []
    private var removed = false

    init(filterId: Int32, row: ChatListFolderLoomSurface, contents: [ChatListFolderLoomSurface], overlay shared: ChatListFolderDropOverlay? = nil, horizontal: Bool = false, appearance: ChatListFolderDropAppearance? = nil, highlight: ChatListFolderDropHighlight? = nil) {
        self.filterId = filterId
        self.row = row
        self.rowOrigin = row.targetFrame.origin
        self.contents = contents
        self.horizontal = horizontal
        self.appearance = appearance
        self.banded = highlight != nil
        self.accented = appearance?.selected ?? false
        self.showsPlate = appearance == nil
        self.showsReplicas = shared != nil || appearance != nil
        let view = row.view
        if let shared {
            overlay = shared
            ownsOverlay = false
        } else {
            overlay = ChatListFolderDropOverlay(frame: view?.bounds ?? .zero, theme: view?.theme ?? .light)
            ownsOverlay = true
            view?.addSubview(overlay.view, positioned: .above, relativeTo: nil)
        }
        owner = overlay.makeOwner()
        guard let view else { return }
        if showsReplicas {
            let host = shared?.view ?? view
            let snapshots = appearance?.images() ?? []
            originalFrames = contents.map { host.convert($0.targetFrame, from: view) }
            for (index, content) in contents.enumerated() {
                if index < snapshots.count, snapshots[index].0 !== snapshots[index].1 {
                    let hover = banded || snapshots[index].2 !== snapshots[index].0 ? overlay.image(snapshots[index].2) : ""
                    images.append(Images(idle: overlay.image(snapshots[index].0), accent: overlay.image(snapshots[index].1), hover: hover))
                } else if index < snapshots.count {
                    images.append(Images(idle: overlay.image(snapshots[index].0), accent: "", hover: ""))
                } else {
                    images.append(Images(idle: overlay.image(content.snapshot()), accent: "", hover: ""))
                }
                content.hide()
            }
            publishReplicas(originalFrames, still: true)
        }
        overlay.flush()
    }

    func matches(filterId: Int32, contents: [ChatListFolderLoomSurface]) -> Bool {
        return self.filterId == filterId && self.contents.count == contents.count && zip(self.contents, contents).allSatisfy { $0 === $1 }
    }

    var transfersAccent: Bool {
        return appearance != nil
    }

    func matchesAppearance(_ appearance: ChatListFolderDropAppearance?) -> Bool {
        return self.appearance?.identity === appearance?.identity
    }

    private var currentFrames: [NSRect] {
        frames.isEmpty ? originalFrames : frames
    }

    private func publishReplicas(_ frames: [NSRect], still: Bool) {
        let records: [LoomRecord] = zip(images, frames).enumerated().map { index, entry in
            let (images, frame) = entry
            let hasAccent = !images.accent.isEmpty
            let hasHover = !images.hover.isEmpty
            let idleOpacity: Double = banded ? 1 : (hasAccent && (accented || (neutralHover && hasHover)) ? 0 : 1)
            return [
                "key": .string("\(owner).\(index)"), "frame": rect(frame), "still": .bool(still), "banded": .bool(banded),
                "idle": .string(images.idle), "accent": .string(images.accent), "hover": .string(images.hover),
                "idleOpacity": .double(idleOpacity), "accentOpacity": .double(accented ? 1 : 0),
                "hoverOpacity": .double(neutralHover && !accented ? 1 : 0),
            ]
        }
        overlay.setReplicas(records, owner: owner)
    }

    private func publishPlate(still: Bool, impact: Bool = false) {
        overlay.setPlate(["key": .string(String(owner)), "frame": rect(plateFrame), "selected": .bool(selected && !impact),
                          "impact": .bool(impact), "still": .bool(still)], owner: owner)
    }

    private func rect(_ frame: NSRect) -> Value {
        [.double(frame.minX), .double(frame.minY), .double(frame.width), .double(frame.height)]
    }

    var destination: CGRect? {
        if horizontal { return row?.screenFrame }
        guard showsReplicas, let frame = currentFrames.first else { return contents.first?.screenFrame }
        let view = overlay.view
        guard let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor, view.visibleRect.intersects(frame) else { return nil }
        return window.convertToScreen(view.convert(frame, to: nil))
    }

    var isSelection: Bool {
        return appearance?.selected ?? false
    }

    var highlightFrame: NSRect {
        return currentFrames.filter { !$0.isEmpty }.reduce(NSRect.null) { $0.union($1) }.insetBy(dx: -4, dy: -3)
    }

    var originalHighlightFrame: NSRect {
        return originalFrames.filter { !$0.isEmpty }.reduce(NSRect.null) { $0.union($1) }.insetBy(dx: -4, dy: -3)
    }

    func followRow() {
        guard ownsOverlay, let origin = row?.targetFrame.origin, origin != rowOrigin else { return }
        let dx = origin.x - rowOrigin.x, dy = origin.y - rowOrigin.y
        rowOrigin = origin
        plateFrame = plateFrame.isEmpty ? plateFrame : plateFrame.offsetBy(dx: dx, dy: dy)
        if showsPlate, !plateFrame.isEmpty { publishPlate(still: true) }
        if showsReplicas {
            originalFrames = originalFrames.map { $0.offsetBy(dx: dx, dy: dy) }
            frames = frames.map { $0.offsetBy(dx: dx, dy: dy) }
            publishReplicas(currentFrames, still: true)
        }
        overlay.flush()
    }

    var geometryMatches: Bool {
        guard !ownsOverlay else { return true }
        guard let view = row?.view else { return false }
        return originalFrames == contents.map { overlay.view.convert($0.targetFrame, from: view) }
    }

    func update(scale: CGFloat, selected: Bool, offset: CGFloat = 0, sourceFrames: [NSRect]? = nil, backdrop: NSRect? = nil, accented: Bool? = nil, neutralHover: Bool = false, impact: Bool = false) {
        guard let row, let view = row.view else { return }
        rowOrigin = row.targetFrame.origin
        if let sourceFrames { originalFrames = sourceFrames }
        let host = ownsOverlay ? nil : overlay.view
        let contentFrames = sourceFrames ?? contents.map { host?.convert($0.targetFrame, from: view) ?? $0.targetFrame }
        let next = chatListFolderDropContentFrames(contentFrames, scale: scale, offset: offset, horizontal: horizontal)
        var accentChanged = false
        if let appearance, !banded {
            let accented = accented ?? appearance.selected
            accentChanged = self.accented != accented || self.neutralHover != neutralHover
            self.accented = accented
            self.neutralHover = neutralHover
        }
        if showsPlate {
            updateBackdrop(contentFrames: contentFrames, next: next, bounds: (host?.bounds ?? row.targetFrame).insetBy(dx: 2, dy: 2), selected: selected, backdrop: backdrop, impact: impact)
        }
        if showsReplicas, images.count == contents.count, next != frames || accentChanged {
            if next != frames { frames = next }
            publishReplicas(frames, still: false)
        }
        overlay.flush()
    }

    private func updateBackdrop(contentFrames: [NSRect], next: [NSRect], bounds: NSRect, selected: Bool, backdrop: NSRect?, impact: Bool) {
        let content = next.filter { !$0.isEmpty }.reduce(NSRect.null) { $0.union($1) }
        let target = backdrop ?? chatListFolderDropBackdropFrame(content: content, bounds: bounds)
        if plateFrame.isEmpty {
            plateFrame = ownsOverlay ? target : chatListFolderDropBackdropFrame(content: contentFrames.filter { !$0.isEmpty }.reduce(NSRect.null) { $0.union($1) }, bounds: bounds)
            publishPlate(still: true)
            overlay.flush()
        }
        plateFrame = target
        self.selected = selected
        publishPlate(still: false, impact: impact)
    }

    func impact() {
        update(scale: 1, selected: true, impact: true)
    }

    func remove() {
        guard !removed else { return }
        removed = true
        if showsReplicas {
            for surface in contents { surface.restore() }
        }
        overlay.remove(owner: owner)
        if ownsOverlay {
            overlay.detach()
        } else {
            overlay.flush()
        }
    }

    deinit {
        remove()
    }
}
