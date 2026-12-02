import Cocoa
import Foundation
import TGUIKit
import SwiftSignalKit
import ColorPalette
import TelegramTheme
import TelegramMedia
import TelegramMediaUtils
import ObjcUtils
import Localization
import AVFoundation
import TelegramContext
import InputDataUI
import LoomUI

private enum Metrics {
    public static let handleWidth: CGFloat = 16
    public static let gripWidth: CGFloat = 3
    public static let gripHeight: CGFloat = 12
    public static let gripOffset: CGFloat = 8
    public static let gripVideoOffset: CGFloat = 10
    public static let hitSlop: CGFloat = 9
    public static let dimAlpha: CGFloat = 0.5
    public static let cropInset: CGFloat = 0.15
    public static let waveInset: CGFloat = handleWidth
    public static let sampleWidth: CGFloat = 2
    public static let sampleGap: CGFloat = 1
    public static let sampleMaxHeight: CGFloat = 11
    public static let sampleMinHeight: CGFloat = 2
    public static let pillWidth: CGFloat = 63
    public static let pillCollapsedWidth: CGFloat = 27
    public static let pillHeight: CGFloat = 22
    public static let pillCollapsePadding: CGFloat = 7
    public static let iconSize: CGFloat = 12
    public static let pillSpacing: CGFloat = 4
    public static let pillPadding: CGFloat = 6
    public static let minTrimWidth: CGFloat = 56
    public static let trimmableDuration: Double = 2
}

private final class TrimWaveformLayer: SimpleLayer {
    public var waveform: AudioWaveform?
    public var outsideColor: NSColor = .clear
    public var unplayedColor: NSColor = .clear
    public var playedColor: NSColor = .clear
    public var trimRange: Range<CGFloat> = 0 ..< 0
    public var progressX: CGFloat = 0

    public override init() {
        super.init()
        needsDisplayOnBoundsChange = true
    }
    public override init(layer: Any) { super.init(layer: layer) }
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override func draw(in ctx: CGContext) {
        guard let waveform, bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return }
        let step = Metrics.sampleWidth + Metrics.sampleGap
        guard let count = Int(exactly: max(1, floor(bounds.width / step))), count <= 4096 else { return }
        let peaks = waveform.peaks(count: count)
        guard !peaks.isEmpty else { return }
        func fill(_ path: CGPath, _ color: NSColor) {
            ctx.setFillColor(color.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }
        let outside = CGMutablePath()
        let unplayed = CGMutablePath()
        for (i, peak) in peaks.enumerated() {
            let offset = CGFloat(i) * step
            let height = min(Metrics.sampleMaxHeight, max(Metrics.sampleMinHeight, peak * Metrics.sampleMaxHeight))
            let bar = CGPath(roundedRect: CGRect(x: offset, y: (bounds.height - height) / 2, width: Metrics.sampleWidth, height: height), cornerWidth: Metrics.sampleWidth / 2, cornerHeight: Metrics.sampleWidth / 2, transform: nil)
            (trimRange.contains(offset + Metrics.sampleWidth / 2) ? unplayed : outside).addPath(bar)
        }
        fill(outside, outsideColor)
        fill(unplayed, unplayedColor)
        let playedWidth = max(0, min(progressX, trimRange.upperBound) - trimRange.lowerBound)
        if playedWidth > 0 {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: trimRange.lowerBound, y: 0, width: playedWidth, height: bounds.height))
            fill(unplayed, playedColor)
            ctx.restoreGState()
        }
    }
}

private final class TrimWaveformView: View {
    private let content = TrimWaveformLayer()

    var colors: (outside: NSColor, unplayed: NSColor, played: NSColor) {
        return (content.outsideColor, content.unplayedColor, content.playedColor)
    }

    public var waveform: AudioWaveform? {
        didSet {
            content.waveform = waveform
            content.setNeedsDisplay()
        }
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        backgroundColor = .clear
        layer?.addSublayer(content)
    }
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func set(outsideColor: NSColor, unplayedColor: NSColor, playedColor: NSColor) {
        content.outsideColor = outsideColor
        content.unplayedColor = unplayedColor
        content.playedColor = playedColor
        content.setNeedsDisplay()
    }
    public func update(trimRange: Range<CGFloat>, progressWidth: CGFloat) {
        content.trimRange = trimRange
        content.progressX = progressWidth
        content.setNeedsDisplay()
    }
    public override func layout() {
        super.layout()
        content.frame = bounds
    }
}

private final class TrimHandle: Control {
    private let content = View()
    private let fill = CALayer()
    private let grip = View()

    public var isLeft = true {
        didSet {
            if isLeft != oldValue {
                needsLayout = true
            }
        }
    }
    public var isVideo = false {
        didSet {
            if isVideo != oldValue {
                updateLocalizationAndTheme(theme: theme)
            }
        }
    }
    public var drawsContent = true {
        didSet {
            content.isHidden = !drawsContent
        }
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        fill.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull(), "hidden": NSNull(), "contents": NSNull()]
        layer?.masksToBounds = false
        content.isEventLess = true
        content.backgroundColor = .clear
        content.layer?.masksToBounds = true
        content.layer?.addSublayer(fill)
        grip.isEventLess = true
        grip.layer?.cornerRadius = Metrics.gripWidth / 2
        content.addSubview(grip)
        addSubview(content)
        set(cursor: .resizeLeftRight, for: .Hover)
        set(cursor: .resizeLeftRight, for: .Highlight)
        updateLocalizationAndTheme(theme: theme)
    }
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = .clear
        fill.backgroundColor = theme.colors.accent.cgColor
        fill.isHidden = !isVideo
        grip.backgroundColor = isVideo ? .white : theme.colors.underSelectedColor
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        content.frame = bounds.insetBy(dx: Metrics.hitSlop, dy: 0)
        let w = content.frame.width
        let h = content.frame.height
        fill.cornerRadius = h / 2
        fill.frame = CGRect(x: isLeft ? 0 : -w, y: 0, width: w * 2, height: h)
        let offset = isVideo ? Metrics.gripVideoOffset : Metrics.gripOffset
        grip.frame = CGRect(x: isLeft ? offset : w - offset - Metrics.gripWidth, y: floorToScreenPixels(backingScaleFactor, (h - Metrics.gripHeight) / 2), width: Metrics.gripWidth, height: Metrics.gripHeight)
    }
}

private final class TrimThumbnailsView: View {
    public var isEmpty: Bool { subviews.isEmpty }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        backgroundColor = .clear
        layer?.masksToBounds = true
    }
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func render(_ images: [CGImage]) {
        while subviews.count > images.count { subviews.removeLast() }
        while subviews.count < images.count { addSubview(makeThumb()) }
        for (view, image) in zip(subviews, images) {
            (view as? ImageView)?.image = image
        }
        needsLayout = true
    }

    private func makeThumb() -> ImageView {
        let view = ImageView()
        view.isEventLess = true
        view.isAccessibilityDecorative = true
        view.contentGravity = .resizeAspectFill
        view.layer?.masksToBounds = true
        view.layer?.contentsRect = CGRect(x: Metrics.cropInset, y: Metrics.cropInset, width: 1 - Metrics.cropInset * 2, height: 1 - Metrics.cropInset * 2)
        let separator = View()
        separator.isEventLess = true
        separator.backgroundColor = .black.withAlphaComponent(0.3)
        view.addSubview(separator)
        return view
    }

    public override func layout() {
        super.layout()
        guard !subviews.isEmpty, frame.size.width.isFinite, frame.size.height.isFinite, frame.size.width >= 0, frame.size.height >= 0 else { return }
        let width = frame.size.width / CGFloat(subviews.count)
        for (i, view) in subviews.enumerated() {
            view.frame = CGRect(x: CGFloat(i) * width, y: 0, width: width, height: frame.height)
            view.subviews.first?.frame = CGRect(x: width - .borderSize, y: 0, width: .borderSize, height: frame.height)
        }
    }
}

public final class RecordingTrimScrubberView: View {
    private let thumbnails = TrimThumbnailsView(frame: NSZeroRect)
    private let dimClip = View()
    private let dimLeft = View()
    private let dimRight = View()
    private let selection = View()
    private let waveformView = TrimWaveformView(frame: NSZeroRect)
    private let leftHandle = TrimHandle(frame: NSZeroRect)
    private let rightHandle = TrimHandle(frame: NSZeroRect)
    private let seekArea = Control()
    private let playPill = Control()
    private let playPillGlass = LiquidGlassView(frame: NSZeroRect, cornerRadius: Metrics.pillHeight / 2, hasShadow: true, hasBorder: true, tintAlpha: 0.5)
    private let playIcon = ImageView()
    private let durationView = TextView()

    private var duration: Double = 0
    private var trimRange: Range<Double> = 0 ..< 0
    private var position: Double = 0
    private var isPlaying = false
    private var isVideo = false
    private var selectionFrame: NSRect = .zero
    private var durationText = ""
    private var videoPath: String?
    private var videoPlaceholder: CGImage?
    private var thumbnailsRequest: (path: String, count: Int, size: NSSize)?
    private var thumbnailsGeneration = UUID()
    private var drag: DragState?
    private let thumbnailsDisposable = MetaDisposable()
    private var loomPill: ChatInputTrimPillLoomHost?
    private var loomWave: ChatInputTrimWaveLoomHost?
    private var loomTrim: ChatInputRecordingTrimLoomHost?
    private var waveform: AudioWaveform?

    func enableLoom(context: any AccountContextProtocol, size: NSSize) {
        guard loomPill == nil, let host = ChatInputTrimPillLoomHost(context: context, icon: playIcon.image, size: playPill.frame.size) else { return }
        loomPill = host
        playIcon.removeFromSuperview()
        durationView.removeFromSuperview()
        playPill.addSubview(host.container)
        if let trim = ChatInputRecordingTrimLoomHost(context: context, size: size) {
            loomTrim = trim
            dimClip.removeFromSuperview()
            selection.removeFromSuperview()
            waveformView.removeFromSuperview()
            leftHandle.drawsContent = false
            rightHandle.drawsContent = false
            addSubview(trim.container, positioned: .above, relativeTo: thumbnails)
        } else if let wave = ChatInputTrimWaveLoomHost(context: context, frame: Self.waveformFrame(size: size)) {
            loomWave = wave
            waveformView.removeFromSuperview()
            addSubview(wave.container, positioned: .above, relativeTo: selection)
        }
        playPill.setAccessibilityLabel(isPlaying ? L.voiceOver.commonPause : L.voiceOver.commonPlay)
        updateLayout(size: size, transition: .immediate)
    }

    private func syncLoomPill() {
        guard let loomPill, let text = durationView.textLayout?.attributedString, text.length > 0,
              let color = text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor else { return }
        loomPill.update(icon: playIcon.image, iconFrame: playIcon.frame, text: durationText, textFrame: durationView.frame, showText: !durationView.isHidden, color: color, size: playPill.frame.size)
        playPill.setAccessibilityValue(loomPill.accessibilityDuration)
    }

    public var trimUpdated: ((Range<Double>, Bool, Bool) -> Void)?
    public var seek: ((Double) -> Void)?
    public var togglePlay: (() -> Void)?

    private struct DragState {
        public var origin: NSPoint
        public var range: Range<Double>
        public var isEnd: Bool
        public var width: CGFloat
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for view in [thumbnails, dimClip, selection, waveformView, seekArea, leftHandle, rightHandle, playPill] as [NSView] {
            addSubview(view)
        }
        dimClip.addSubview(dimLeft)
        dimClip.addSubview(dimRight)
        for view in [playPillGlass, playIcon, durationView] as [NSView] {
            playPill.addSubview(view)
        }
        dimClip.isEventLess = true
        dimClip.backgroundColor = .clear
        dimClip.layer?.masksToBounds = true
        for dim in [dimLeft, dimRight] {
            dim.isEventLess = true
            dim.backgroundColor = .black.withAlphaComponent(Metrics.dimAlpha)
        }
        playIcon.isEventLess = true
        playIcon.isAccessibilityDecorative = true
        playPill.setAccessibilityLabel(L.voiceOver.commonPlay)
        seekArea.setAccessibilityLabel(L.voiceOver.commonPlaybackPosition)
        durationView.isEventLess = true
        durationView.isSelectable = false
        durationView.userInteractionEnabled = false
        selection.isEventLess = true
        selection.layer?.masksToBounds = true
        rightHandle.isLeft = false
        playPill.layer?.masksToBounds = false
        playPill.scaleOnClick = true
        playPill.set(handler: { [weak self] _ in self?.togglePlay?() }, for: .Click)
        setupGestures()
        updateLocalizationAndTheme(theme: theme)
    }
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { thumbnailsDisposable.dispose() }

    private func setupGestures() {
        seekArea.set(handler: { [weak self] c in self?.performSeek(from: c) }, for: .Down)
        seekArea.set(handler: { [weak self] c in self?.performSeek(from: c) }, for: .MouseDragging)
        for (handle, isEnd) in [(leftHandle, false), (rightHandle, true)] {
            handle.set(handler: { [weak self] c in self?.beginDrag(from: c, isEnd: isEnd) }, for: .Down)
            handle.set(handler: { [weak self] _ in self?.endDrag() }, for: .Up)
            handle.set(handler: { [weak self] c in self?.moveDrag(from: c, isEnd: isEnd) }, for: .MouseDragging)
        }
    }

    private func performSeek(from control: Control) {
        guard duration > 0, trackWidth(frame.width) > 0, let location = control.window?.mouseLocationOutsideOfEventStream else { return }
        let point = convert(location, from: nil)
        guard point.x.isFinite else { return }
        seek?(value(forX: point.x))
    }

    private func beginDrag(from control: Control, isEnd: Bool) {
        guard duration >= Metrics.trimmableDuration, trackWidth(frame.width) > 0, let point = control.window?.mouseLocationOutsideOfEventStream, point.x.isFinite else {
            drag = nil
            return
        }
        drag = DragState(origin: point, range: trimRange, isEnd: isEnd, width: frame.width)
    }

    private func endDrag() {
        guard let state = drag, state.width == frame.width else {
            drag = nil
            return
        }
        drag = nil
        trimUpdated?(trimRange, state.isEnd, true)
    }

    private func moveDrag(from control: Control, isEnd: Bool) {
        guard let state = drag, state.isEnd == isEnd, state.width == frame.width, let current = control.window?.mouseLocationOutsideOfEventStream, current.x.isFinite, duration > 0, trackWidth(frame.width) > 0 else {
            drag = nil
            return
        }
        guard let range = RecordingTrimGeometry.dragged(state.range, dx: current.x - state.origin.x, isEnd: isEnd, duration: duration, width: frame.width) else { return }
        guard range != trimRange else { return }
        trimRange = range
        needsLayout = true
        trimUpdated?(range, isEnd, false)
    }

    private func trackWidth(_ width: CGFloat) -> CGFloat {
        return RecordingTrimGeometry.trackWidth(width)
    }
    private func value(forX x: CGFloat) -> Double {
        return RecordingTrimGeometry.value(forX: x, range: trimRange, duration: duration, width: frame.width, scale: backingScaleFactor)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        if loomTrim != nil {
            needsLayout = true
        }
        if loomPill != nil {
            playPill.setAccessibilityLabel(isPlaying ? L.voiceOver.commonPause : L.voiceOver.commonPlay)
            needsLayout = true
        }
        backgroundColor = .clear
        selection.backgroundColor = isVideo ? .clear : theme.colors.accent
        waveformView.set(outsideColor: theme.colors.grayIcon.withAlphaComponent(0.4), unplayedColor: theme.colors.underSelectedColor.withAlphaComponent(0.5), playedColor: theme.colors.underSelectedColor)
        playPill.backgroundColor = .clear
        refreshPlayIcon()
        updateDurationText(force: true)
    }

    private func refreshPlayIcon() {
        playIcon.image = playImage()
        playIcon.sizeToFit()
        syncLoomPill()
    }

    private func playImage() -> CGImage {
        return RecordingTrimGeometry.playIcon(color: theme.colors.text.withAlphaComponent(0.7), playing: isPlaying)
    }

    private func updateDurationText(force: Bool = false) {
        let text = RecordingTrimGeometry.durationText(position: position, range: trimRange, isPlaying: isPlaying)
        guard force || text != durationText else { return }
        durationText = text
        durationView.update(RecordingTrimGeometry.durationLayout(text, color: theme.colors.text.withAlphaComponent(0.7)))
        syncLoomPill()
    }

    public func update(duration: Double, waveform: AudioWaveform?, trimRange: Range<Double>, position: Double, isPlaying: Bool, isVideo: Bool) {
        let wasPlaying = self.isPlaying
        let wasVideo = self.isVideo
        let state = RecordingTrimState(duration: duration, range: trimRange)
        if self.duration != state.duration || self.trimRange != state.range || wasVideo != isVideo {
            drag = nil
        }
        self.duration = state.duration
        self.trimRange = state.range
        self.position = state.position(position)
        self.isPlaying = isPlaying
        self.isVideo = isVideo
        playPill.setAccessibilityLabel(isPlaying ? L.voiceOver.commonPause : L.voiceOver.commonPlay)
        let canTrim = state.duration >= Metrics.trimmableDuration
        self.waveform = waveform
        if loomWave == nil, loomTrim == nil {
            waveformView.waveform = waveform
        }
        waveformView.isHidden = waveform == nil
        thumbnails.isHidden = !isVideo
        dimClip.isHidden = !isVideo
        for handle in [leftHandle, rightHandle] {
            handle.isVideo = isVideo
            handle.isHidden = !canTrim
        }
        if wasPlaying != isPlaying { refreshPlayIcon() }
        if wasVideo != isVideo {
            selection.backgroundColor = isVideo ? .clear : theme.colors.accent
            if !isVideo {
                invalidateThumbnails(clear: true)
            }
        }
        updateDurationText()
        needsLayout = true
    }

    private func invalidateThumbnails(clear: Bool) {
        thumbnailsGeneration = UUID()
        thumbnailsDisposable.set(nil)
        thumbnailsRequest = nil
        if clear {
            thumbnails.render([])
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            drag = nil
            invalidateThumbnails(clear: false)
        } else {
            needsLayout = true
        }
    }

    public func setVideo(path: String?, placeholder: CGImage?) {
        drag = nil
        invalidateThumbnails(clear: true)
        videoPath = path
        videoPlaceholder = placeholder
        needsLayout = true
    }

    private func updateThumbnails(size: NSSize) {
        guard window != nil, isVideo, let path = videoPath, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        let thumbnailSize = NSMakeSize(size.height, size.height)
        let pixelSize = thumbnailSize.multipliedByScreenScale()
        guard pixelSize.width.isFinite, pixelSize.height.isFinite, pixelSize.width > 0, pixelSize.height > 0, pixelSize.width <= 4096, pixelSize.height <= 4096, let count = Int(exactly: ceil(size.width / size.height)), count > 0, count <= 4096 else { return }
        if let request = thumbnailsRequest, request.path == path, request.count == count, request.size == pixelSize {
            return
        }
        thumbnailsGeneration = UUID()
        let generation = thumbnailsGeneration
        thumbnailsRequest = (path, count, pixelSize)
        let request = MetaDisposable()
        thumbnailsDisposable.set(request)
        if let placeholder = videoPlaceholder, thumbnails.isEmpty {
            thumbnails.render(Array(repeating: placeholder.blurred, count: count))
        }
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        request.set((generateVideoScrubberThumbs(for: asset, composition: nil, size: thumbnailSize, count: count, gradually: true, blur: true) |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, self.window != nil, self.isVideo, self.thumbnailsGeneration == generation, !value.0.isEmpty else { return }
            self.thumbnails.render(value.0)
            self.needsLayout = true
        }))
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    private static func waveformFrame(size: NSSize) -> CGRect {
        CGRect(x: Metrics.waveInset, y: 0, width: max(0, size.width - Metrics.waveInset * 2), height: size.height)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        guard size.width.isFinite, size.height.isFinite, size.width >= 0, size.height >= 0 else { return }
        let radius = size.height / 2
        let geometry = RecordingTrimGeometry.frames(size: size, range: trimRange, position: position, duration: duration, isVideo: isVideo, scale: backingScaleFactor)
        let handleWidth = geometry.handleWidth
        let left = geometry.left
        let right = geometry.right
        transition.updateFrame(view: leftHandle, frame: left.insetBy(dx: -Metrics.hitSlop, dy: 0))
        transition.updateFrame(view: rightHandle, frame: right.insetBy(dx: -Metrics.hitSlop, dy: 0))
        selectionFrame = geometry.selection
        transition.updateFrame(view: selection, frame: selectionFrame)
        selection.layer?.cornerRadius = radius
        transition.updateFrame(view: thumbnails, frame: size.bounds)
        thumbnails.layer?.cornerRadius = radius
        transition.updateFrame(view: dimClip, frame: size.bounds)
        dimClip.layer?.cornerRadius = radius
        let dimL = geometry.dimLeft
        let dimR = geometry.dimRight
        transition.updateFrame(view: dimLeft, frame: CGRect(x: 0, y: 0, width: max(0, dimL), height: size.height))
        transition.updateFrame(view: dimRight, frame: CGRect(x: dimR, y: 0, width: max(0, size.width - dimR), height: size.height))
        let waveFrame = geometry.wave
        transition.updateFrame(view: waveformView, frame: waveFrame)
        let played = geometry.played
        let waveTrim = geometry.waveTrim
        if let loomTrim {
            let colors = waveformView.colors
            let trimLayout = ChatInputRecordingTrimLoomHost.Layout(size: size, isVideo: isVideo, showsHandles: !leftHandle.isHidden, handleWidth: handleWidth, left: left, right: right, selection: selectionFrame, dimLeft: dimL, dimRight: dimR, gripOffset: isVideo ? Metrics.gripVideoOffset : Metrics.gripOffset, gripY: geometry.gripY, waveFrame: waveFrame, trim: waveTrim)
            let trimColors = ChatInputRecordingTrimLoomHost.Colors(accent: theme.colors.accent, grip: isVideo ? .white : theme.colors.underSelectedColor, dim: .black.withAlphaComponent(Metrics.dimAlpha), outside: colors.outside, unplayed: colors.unplayed, played: colors.played)
            loomTrim.update(layout: trimLayout, waveform: waveform, progress: played - Metrics.waveInset, colors: trimColors, transition: transition)
        } else if let loomWave {
            let colors = waveformView.colors
            loomWave.update(frame: waveFrame, waveform: waveform, trim: waveTrim, progress: played - Metrics.waveInset, outside: colors.outside, unplayed: colors.unplayed, played: colors.played)
        } else {
            waveformView.update(trimRange: waveTrim, progressWidth: played - Metrics.waveInset)
        }
        let gap = geometry.gap
        transition.updateFrame(view: seekArea, frame: CGRect(x: left.maxX, y: 0, width: gap, height: size.height))
        layoutPlayPill(gap: gap, leftX: left.maxX, height: size.height, transition: transition)
        updateThumbnails(size: size)
    }

    private func layoutPlayPill(gap: CGFloat, leftX: CGFloat, height: CGFloat, transition: ContainedViewLayoutTransition) {
        let pill = RecordingTrimGeometry.pill(gap: gap, leftX: leftX, height: height, icon: playIcon.frame.size, text: durationView.frame.size, isVideo: isVideo, scale: backingScaleFactor)
        let frame = pill.frame
        transition.updateFrame(view: playPill, frame: frame)
        transition.updateFrame(view: playPillGlass, frame: frame.size.bounds)
        playPillGlass.cornerRadius = Metrics.pillHeight / 2
        playPillGlass.updateLayout(size: frame.size, transition: transition)
        playPill.isHidden = pill.hidden
        playIcon.frame = pill.icon
        if !pill.collapsed {
            durationView.frame = pill.text
        }
        durationView.isHidden = pill.collapsed
        syncLoomPill()
    }
}
