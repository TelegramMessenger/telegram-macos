import Cocoa
import TGUIKit
import Localization

private final class EditVideoTrimFrameView: View {
    var color: NSColor = .white {
        didSet {
            if color != oldValue {
                needsDisplay = true
            }
        }
    }
    private let lineWidth: CGFloat = 1.5

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed {
            needsDisplay = true
        }
    }

    override func draw(_ layer: CALayer, in ctx: CGContext) {
        super.draw(layer, in: ctx)
        let radius = VideoScrubberView.radius
        guard bounds.width >= radius * 2, bounds.height >= radius * 2 else {
            return
        }
        ctx.setFillColor(color.cgColor)
        ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
        let inner = bounds.insetBy(dx: VideoScrubberView.handleWidth - 1, dy: lineWidth)
        if inner.width >= 4, inner.height >= 4 {
            ctx.setBlendMode(.clear)
            ctx.addPath(CGPath(roundedRect: inner, cornerWidth: 2, cornerHeight: 2, transform: nil))
            ctx.fillPath()
        }
    }
}

public final class VideoScrubberView: View {
    public static let height: CGFloat = 48
    public static let stripHeight: CGFloat = 40
    static let radius: CGFloat = 9
    public static let handleWidth: CGFloat = 12
    private static let trimmingColor = NSColor(srgbRed: 248 / 255, green: 215 / 255, blue: 74 / 255, alpha: 1)
    private static let storyTrimmingColor = NSColor(srgbRed: 1, green: 211 / 255, blue: 0, alpha: 1)
    private static let hitSlop: CGFloat = 12
    private static let rangeDragThreshold: CGFloat = 3
    private static let playheadHitWidth: CGFloat = 8
    private static let snapDistance: CGFloat = 3

    private enum Drag {
        case left(originX: CGFloat, value: Double)
        case right(originX: CGFloat, value: Double)
        case seek
        case pendingRange(originX: CGFloat, start: Double, end: Double)
        case range(originX: CGFloat, start: Double, end: Double)
        case pendingTrack(originX: CGFloat)
        case track(lastX: CGFloat)

        var isTrimming: Bool {
            switch self {
            case .left, .right, .range: return true
            case .seek, .pendingRange, .pendingTrack, .track: return false
            }
        }
    }

    private let strip = View()
    private let thumbnails = View()
    private let curtainLeft = View()
    private let curtainRight = View()
    private let trimFrame = EditVideoTrimFrameView()
    private let leftGrip = View()
    private let rightGrip = View()
    private let playhead = View()
    private let coverFrame = ImageView()

    public private(set) var duration: Double = 0
    private(set) var trimStart: Double = 0
    private(set) var trimEnd: Double = 0
    public private(set) var position: Double = 0
    private var drag: Drag?
    private var thumbnailWidth: CGFloat?

    public var isCollapsedTrack = false {
        didSet {
            guard oldValue != isCollapsedTrack else { return }
            setAccessibilityRole(isCollapsedTrack ? .button : .slider)
            needsLayout = true
        }
    }
    public var adjoiningTrackFrame: CGRect? {
        didSet {
            guard oldValue != adjoiningTrackFrame else { return }
            if #available(macOS 14.0, *), adjoiningTrackFrame != nil {
                clipsToBounds = false
            }
            layoutPlayhead()
        }
    }
    public var onSelectTrack: (() -> Void)?
    public var onMoveCollapsedTrack: ((CGFloat) -> Void)?
    public var usesStoryTrimming = false
    public var minimumDuration: Double = 1.0
    public var maximumDuration: Double?
    public var isEnabled = true {
        didSet {
            if !isEnabled, drag != nil {
                drag = nil
                updateColors()
                needsLayout = true
            }
            setAccessibilityEnabled(isEnabled)
        }
    }
    public var isTrimmingEnabled: Bool = true {
        didSet {
            needsLayout = true
        }
    }

    public var isCoverSelection = false {
        didSet { needsLayout = true }
    }

    public var onBeginTrimming: (() -> Void)?
    public var onTrim: ((Double, Double, Bool) -> Void)?
    public var onEndTrimming: (() -> Void)?
    public var onBeginSeeking: (() -> Void)?
    public var onSeek: ((Double) -> Void)?
    public var onEndSeeking: (() -> Void)?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        strip.layer?.cornerRadius = VideoScrubberView.radius
        strip.layer?.masksToBounds = true
        strip.backgroundColor = NSColor.white.withAlphaComponent(0.1)
        strip.isEventLess = true
        thumbnails.isEventLess = true
        strip.addSubview(thumbnails)
        for curtain in [curtainLeft, curtainRight] {
            curtain.isEventLess = true
            curtain.backgroundColor = NSColor.black.withAlphaComponent(0.8)
            strip.addSubview(curtain)
        }
        for view in [trimFrame, leftGrip, rightGrip, playhead] {
            view.isEventLess = true
        }
        for grip in [leftGrip, rightGrip] {
            grip.backgroundColor = NSColor.black.withAlphaComponent(0.8)
            grip.layer?.cornerRadius = 1
        }
        playhead.backgroundColor = .white
        playhead.layer?.cornerRadius = 1
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 3
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowOffset = .zero
        playhead.shadow = shadow

        addSubview(strip)
        addSubview(trimFrame)
        trimFrame.addSubview(leftGrip)
        trimFrame.addSubview(rightGrip)
        addSubview(playhead)
        coverFrame.isEventLess = true
        coverFrame.isAccessibilityDecorative = true
        coverFrame.contentGravity = .resizeAspectFill
        coverFrame.layer?.cornerRadius = 8
        coverFrame.layer?.masksToBounds = true
        coverFrame.layer?.backgroundColor = NSColor.black.cgColor
        coverFrame.isHidden = true
        addSubview(coverFrame)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(strings().voiceOverMediaTrimmedRange)
        updateColors()
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(duration: Double, trimStart: Double, trimEnd: Double, position: Double) {
        self.duration = duration
        if drag == nil {
            self.trimStart = trimStart
            self.trimEnd = trimEnd
        }
        self.position = position
        updateColors()
        needsLayout = true
    }

    public func setPosition(_ position: Double) {
        self.position = position
        setAccessibilityValue(position)
        layoutPlayhead()
    }

    public func setCoverFrame(_ image: CGImage?) {
        coverFrame.image = image
    }

    public func setThumbnails(_ images: [CGImage], width: CGFloat? = nil) {
        thumbnailWidth = width
        while thumbnails.subviews.count > images.count {
            thumbnails.subviews.last?.removeFromSuperview()
        }
        while thumbnails.subviews.count < images.count {
            let view = ImageView()
            view.isEventLess = true
            view.isAccessibilityDecorative = true
            view.contentGravity = .resizeAspectFill
            view.layer?.masksToBounds = true
            thumbnails.addSubview(view)
        }
        for (i, image) in images.enumerated() {
            if let view = thumbnails.subviews[i] as? ImageView {
                view.image = image
            }
        }
        layoutThumbnails()
    }

    private func layoutThumbnails(transition: ContainedViewLayoutTransition = .immediate) {
        let width = thumbnailWidth ?? stripWidth / CGFloat(max(1, thumbnails.subviews.count))
        for (index, thumbnail) in thumbnails.subviews.enumerated() {
            transition.updateFrame(view: thumbnail, frame: NSMakeRect(CGFloat(index) * width, 0, width, stripRect.height))
        }
    }

    public var stripWidth: CGFloat {
        return max(1, frame.width)
    }

    private var stripRect: NSRect {
        let height = isCollapsedTrack ? max(0, frame.height - 4) : Self.stripHeight
        return NSMakeRect(0, floor((frame.height - height) / 2), stripWidth, height)
    }

    private var timelineRect: NSRect {
        return stripRect.insetBy(dx: VideoScrubberView.handleWidth, dy: 0)
    }

    private var leftHandleRect: NSRect {
        return NSMakeRect(x(for: trimStart) - VideoScrubberView.handleWidth, stripRect.minY, VideoScrubberView.handleWidth, stripRect.height)
    }

    private var rightHandleRect: NSRect {
        return NSMakeRect(x(for: trimEnd), stripRect.minY, VideoScrubberView.handleWidth, stripRect.height)
    }

    private func x(for value: Double) -> CGFloat {
        guard duration > 0 else {
            return timelineRect.minX
        }
        return timelineRect.minX + timelineRect.width * CGFloat(min(1, max(0, value / duration)))
    }

    private func value(for x: CGFloat) -> Double {
        let rect = timelineRect
        return Double(min(1, max(0, (x - rect.minX) / rect.width))) * duration
    }

    private var isTrimmed: Bool {
        return duration > 0 && (trimStart > 0.01 || trimEnd < duration - 0.01)
    }

    private func updateColors() {
        let active = drag?.isTrimming == true
        if usesStoryTrimming {
            trimFrame.color = active ? Self.storyTrimmingColor : .white
        } else {
            trimFrame.color = (active || isTrimmed) ? Self.trimmingColor : .white
        }
    }

    private func layoutPlayhead() {
        let rect = timelineRect
        let clamped = min(trimEnd, max(trimStart, position))
        let px = min(x(for: trimEnd), max(x(for: trimStart), x(for: clamped)))
        if isCoverSelection {
            let width = min(42, stripWidth)
            let left = min(stripWidth - width + 8, max(-8, floor(px - width / 2)))
            playhead.frame = NSMakeRect(left, 0, width, frame.height)
            playhead.layer?.cornerRadius = 10
            coverFrame.frame = playhead.frame.insetBy(dx: 2, dy: 2)
        } else {
            var span = bounds
            if let adjoiningTrackFrame, px >= adjoiningTrackFrame.minX, px <= adjoiningTrackFrame.maxX {
                span = span.union(adjoiningTrackFrame)
            }
            playhead.frame = NSMakeRect(floor(px - 1), span.minY, 2, span.height)
            playhead.layer?.cornerRadius = 1
        }
        playhead.isHidden = isCollapsedTrack || drag?.isTrimming == true || rect.width <= 1
        coverFrame.isHidden = !isCoverSelection || playhead.isHidden
    }

    public override func layout() {
        super.layout()
        updateTrackLayout(transition: .immediate)
    }

    public func updateTrackLayout(transition: ContainedViewLayoutTransition) {
        let rect = stripRect
        transition.updateFrame(view: strip, frame: rect)
        transition.updateFrame(view: thumbnails, frame: CGRect(origin: .zero, size: rect.size))
        layoutThumbnails(transition: transition)
        let startX = x(for: trimStart)
        let endX = x(for: trimEnd)
        curtainLeft.frame = NSMakeRect(0, 0, max(0, startX - 1), rect.height)
        curtainRight.frame = NSMakeRect(endX + 1, 0, max(0, rect.width - endX - 1), rect.height)
        let handle = VideoScrubberView.handleWidth
        trimFrame.frame = NSMakeRect(startX - handle, rect.minY, endX - startX + handle * 2, rect.height)
        let gripX = (handle - 1 - 2) / 2
        leftGrip.frame = NSMakeRect(gripX, floor((rect.height - 11) / 2), 2, 11)
        rightGrip.frame = NSMakeRect(trimFrame.frame.width - gripX - 2, leftGrip.frame.minY, 2, 11)
        let wasCollapsed = trimFrame.isHidden
        trimFrame.isHidden = isCollapsedTrack || !isTrimmingEnabled
        curtainLeft.isHidden = trimFrame.isHidden
        curtainRight.isHidden = trimFrame.isHidden
        layoutPlayhead()
        if wasCollapsed && !trimFrame.isHidden && transition.isAnimated {
            for view in [trimFrame, playhead] where !view.isHidden {
                view.layer?.animateAlpha(from: 0, to: 1, duration: transition.duration)
            }
        }
        window?.invalidateCursorRects(for: self)
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        guard isEnabled, isTrimmingEnabled, !isCollapsedTrack else {
            return
        }
        let slop = VideoScrubberView.hitSlop
        addCursorRect(leftHandleRect.insetBy(dx: -slop / 2, dy: 0), cursor: .resizeLeftRight)
        addCursorRect(rightHandleRect.insetBy(dx: -slop / 2, dy: 0), cursor: .resizeLeftRight)
    }

    public override func mouseDown(with event: NSEvent) {
        if isCollapsedTrack {
            guard isEnabled else { return }
            if onMoveCollapsedTrack != nil {
                drag = .pendingTrack(originX: event.locationInWindow.x)
            } else {
                onSelectTrack?()
            }
            return
        }
        guard isEnabled, duration > 0, timelineRect.width > 0 else {
            return
        }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let slop = VideoScrubberView.hitSlop
        let leftArea = leftHandleRect.insetBy(dx: -slop, dy: -slop)
        let rightArea = rightHandleRect.insetBy(dx: -slop, dy: -slop)
        let inRange = point.x >= x(for: trimStart) - 2 && point.x <= x(for: trimEnd) + 2
        let onPlayhead = usesStoryTrimming && inRange && abs(point.x - x(for: position)) <= 3
        let inLeft = isTrimmingEnabled && !onPlayhead && leftArea.contains(point)
        let inRight = isTrimmingEnabled && !onPlayhead && rightArea.contains(point)
        if inLeft && (!inRight || abs(point.x - leftHandleRect.midX) <= abs(point.x - rightHandleRect.midX)) {
            drag = .left(originX: point.x, value: trimStart)
            onBeginTrimming?()
        } else if inRight {
            drag = .right(originX: point.x, value: trimEnd)
            onBeginTrimming?()
        } else if inRange {
            if usesStoryTrimming, isTrimmingEnabled, abs(point.x - x(for: position)) > Self.playheadHitWidth {
                drag = .pendingRange(originX: point.x, start: trimStart, end: trimEnd)
            } else {
                drag = .seek
                onBeginSeeking?()
                seek(at: point.x)
            }
        } else {
            return
        }
        updateColors()
        needsLayout = true
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isEnabled, let drag else { return }
        let width = timelineRect.width
        guard isCollapsedTrack || (duration > 0 && width > 0) else { return }
        let point = convert(event.locationInWindow, from: nil)
        let perPoint = width > 0 ? duration / Double(width) : 0
        let minimum = min(duration, minimumDuration)
        let maximum = min(duration, max(minimum, maximumDuration ?? duration))
        switch drag {
        case let .left(originX, value):
            let earliest = usesStoryTrimming ? 0 : max(0, trimEnd - maximum)
            trimStart = min(max(0, trimEnd - minimum), max(earliest, value + Double(point.x - originX) * perPoint))
            if usesStoryTrimming { trimEnd = min(trimEnd, trimStart + maximum) }
            onTrim?(trimStart, trimEnd, false)
        case let .right(originX, value):
            let latest = usesStoryTrimming ? duration : min(duration, trimStart + maximum)
            trimEnd = max(min(duration, trimStart + minimum), min(latest, value + Double(point.x - originX) * perPoint))
            if usesStoryTrimming { trimStart = max(trimStart, trimEnd - maximum) }
            onTrim?(trimStart, trimEnd, true)
        case let .pendingRange(originX, start, end):
            guard abs(point.x - originX) >= Self.rangeDragThreshold else { return }
            self.drag = .range(originX: originX, start: start, end: end)
            updateColors()
            onBeginTrimming?()
            moveRange(start: start, end: end, by: Double(point.x - originX) * perPoint)
        case let .range(originX, start, end):
            moveRange(start: start, end: end, by: Double(point.x - originX) * perPoint)
        case .seek:
            seek(at: point.x)
        case let .pendingTrack(originX):
            let windowX = event.locationInWindow.x
            guard abs(windowX - originX) >= Self.rangeDragThreshold else { return }
            self.drag = .track(lastX: windowX)
            onBeginTrimming?()
            onMoveCollapsedTrack?(windowX - originX)
        case let .track(lastX):
            let windowX = event.locationInWindow.x
            self.drag = .track(lastX: windowX)
            onMoveCollapsedTrack?(windowX - lastX)
        }
        needsLayout = true
    }

    private func moveRange(start: Double, end: Double, by delta: Double) {
        let length = end - start
        trimStart = min(max(0, duration - length), max(0, start + delta))
        trimEnd = min(duration, trimStart + length)
        onTrim?(trimStart, trimEnd, false)
    }

    public override func mouseUp(with event: NSEvent) {
        guard let drag = drag else {
            return
        }
        self.drag = nil
        switch drag {
        case .left:
            if trimEnd <= maximumDuration ?? duration, x(for: trimStart) - timelineRect.minX <= VideoScrubberView.snapDistance {
                trimStart = 0
                onTrim?(trimStart, trimEnd, false)
            }
            onEndTrimming?()
        case .right:
            if duration - trimStart <= maximumDuration ?? duration, timelineRect.maxX - x(for: trimEnd) <= VideoScrubberView.snapDistance {
                trimEnd = duration
                onTrim?(trimStart, trimEnd, true)
            }
            onEndTrimming?()
        case .range, .track:
            onEndTrimming?()
        case .pendingTrack:
            onSelectTrack?()
        case .pendingRange:
            onBeginSeeking?()
            seek(at: convert(event.locationInWindow, from: nil).x)
            onEndSeeking?()
        case .seek:
            onEndSeeking?()
        }
        updateColors()
        needsLayout = true
    }

    public override var acceptsFirstResponder: Bool { isEnabled }

    public override func accessibilityPerformPress() -> Bool {
        guard isCollapsedTrack, isEnabled, let onSelectTrack else { return super.accessibilityPerformPress() }
        onSelectTrack()
        return true
    }

    public override func keyDown(with event: NSEvent) {
        if isCollapsedTrack {
            if isEnabled, event.keyCode == 36 || event.keyCode == 49 {
                onSelectTrack?()
            } else {
                super.keyDown(with: event)
            }
            return
        }
        guard isEnabled, duration > 0, event.keyCode == 123 || event.keyCode == 124 else {
            super.keyDown(with: event)
            return
        }
        onBeginSeeking?()
        seek(to: position + (event.keyCode == 123 ? -0.25 : 0.25))
        onEndSeeking?()
    }

    private func seek(at x: CGFloat) {
        seek(to: value(for: x))
    }

    private func seek(to time: Double) {
        setPosition(min(trimEnd, max(trimStart, time)))
        onSeek?(position)
    }
}
