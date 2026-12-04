import Cocoa
import TGUIKit
import TelegramTheme
import TelegramMedia
import SwiftSignalKit
import Localization

struct ChatInputRecordingLayout: Equatable {
    static let composerButtonSize: CGFloat = 40
    static let composerGap: CGFloat = 10
    static let trimBarInset: CGFloat = 3
    static let barHeight: CGFloat = 40

    let size: NSSize
    let deleteFrame: NSRect?
    let glassFrame: NSRect
    let trimFrame: NSRect?
    let barMinX: CGFloat
    let glassMaxX: CGFloat
    let midY: CGFloat

    init(size: NSSize, glassInset: NSEdgeInsets, isPaused: Bool, isTranscribing: Bool, sendCenterX: CGFloat) {
        let bottomY = size.height - Self.barHeight
        let glassMinX = glassInset.left
        let glassMaxX = size.width - glassInset.right
        var barMinX = glassMinX
        var deleteFrame: NSRect?
        if isPaused || isTranscribing {
            let frame = NSMakeRect(glassMinX, bottomY, Self.composerButtonSize, Self.barHeight)
            deleteFrame = frame
            barMinX = frame.maxX + Self.composerGap
        }
        let glassFrame = Self.glassFrame(size: size, minX: barMinX, maxX: glassMaxX, isPaused: isPaused, isTranscribing: isTranscribing, sendCenterX: sendCenterX)
        self.size = size
        self.deleteFrame = deleteFrame
        self.glassFrame = glassFrame
        self.trimFrame = isPaused ? Self.trimFrame(in: glassFrame) : nil
        self.barMinX = barMinX
        self.glassMaxX = glassMaxX
        self.midY = bottomY + Self.barHeight / 2
    }

    static func glassFrame(size: NSSize, minX: CGFloat, maxX: CGFloat, isPaused: Bool, isTranscribing: Bool, sendCenterX: CGFloat) -> NSRect {
        let barMaxX = isPaused ? max(minX, sendCenterX - composerButtonSize / 2 - composerGap) : maxX
        let height = isTranscribing ? max(barHeight, size.height) : barHeight
        return NSMakeRect(minX, size.height - height, max(0, barMaxX - minX), height)
    }

    static func trimFrame(in glassFrame: NSRect) -> NSRect {
        glassFrame.insetBy(dx: trimBarInset, dy: trimBarInset)
    }

    static func layoutWidth(size: NSSize, glassInset: NSEdgeInsets) -> CGFloat {
        max(0, size.width - glassInset.left - glassInset.right)
    }

    static let timerLeading: CGFloat = 44
    static let descriptionGap: CGFloat = 12
    static let descriptionTrailingInset: CGFloat = 20

    static func descriptionWidth(layoutWidth: CGFloat, isTranscribing: Bool) -> CGFloat {
        layoutWidth - 50 - 60 - (isTranscribing ? composerButtonSize + composerGap : 0)
    }

    static func descriptionWidth(layoutWidth: CGFloat, isTranscribing: Bool, timerWidth: CGFloat) -> CGFloat {
        let width = descriptionWidth(layoutWidth: layoutWidth, isTranscribing: isTranscribing)
        guard !isTranscribing else {
            return width
        }
        return max(0, min(width, layoutWidth - descriptionMinX(timerWidth: timerWidth) - descriptionTrailingInset))
    }

    static func descriptionMinX(timerWidth: CGFloat) -> CGFloat {
        timerLeading + timerWidth + descriptionGap
    }

    static func descriptionX(barMinX: CGFloat, glassWidth: CGFloat, statusWidth: CGFloat, descWidth: CGFloat, scale: CGFloat) -> CGFloat {
        let maxDescWidth = glassWidth - (statusWidth + 20 + 50)
        return barMinX + 60 + floorToScreenPixels(scale, (maxDescWidth - descWidth) / 2)
    }

    static func descriptionX(barMinX: CGFloat, glassWidth: CGFloat, statusWidth: CGFloat, descWidth: CGFloat, timerWidth: CGFloat, scale: CGFloat) -> CGFloat {
        let centered = descriptionX(barMinX: barMinX, glassWidth: glassWidth, statusWidth: statusWidth, descWidth: descWidth, scale: scale)
        return max(centered, barMinX + descriptionMinX(timerWidth: timerWidth))
    }
}

enum ChatInputRecordingDescription: Equatable {
    case plain
    case fixed
    case transcribing

    init(hold: Bool, isTranscribing: Bool) {
        if isTranscribing {
            self = .transcribing
        } else {
            self = hold ? .fixed : .plain
        }
    }

    func text(canTranscribe: Bool) -> String {
        switch self {
        case .plain:
            return canTranscribe ? L.chat.recordingTranscribeSwipe : L.audioRecord.helpPlain
        case .fixed:
            return L.audioRecord.helpFixed
        case .transcribing:
            return L.chatInput.recordingViewClickToEdit
        }
    }

    static func layout(_ text: String, color: NSColor, width: CGFloat) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: text, color: color, font: .normal(.text)), maximumNumberOfLines: 2, truncationType: .middle, alignment: .center)
        layout.measure(width: width)
        return layout
    }
}

struct ChatInputRecordingFloatingLayout {
    enum Control: Equatable {
        case lock
        case pause
        case once
        case transcribe
    }

    static let overlaySize: CGFloat = 100
    static let overlayVisibleDiameter: CGFloat = 60
    static let pausedOverlayDiameter: CGFloat = 40
    static let controlSize: CGFloat = 40
    static let lockHeight: CGFloat = 50
    static let stackGap: CGFloat = 10

    static func stack(state: ChatRecordingOverlayState, isTranscribing: Bool, canPause: Bool, canTranscribe: Bool, lockness: CGFloat) -> [(control: Control, height: CGFloat)] {
        if isTranscribing {
            return []
        }
        if state != .fixed {
            return [(.lock, lockHeight - (lockHeight - controlSize) * lockness)]
        }
        var stack: [(control: Control, height: CGFloat)] = canPause ? [(.pause, controlSize), (.once, controlSize)] : [(.once, controlSize)]
        if canTranscribe {
            stack.append((.transcribe, controlSize))
        }
        return stack
    }

    static func overlayFrame(center: NSPoint, dragX: CGFloat, dragY: CGFloat) -> NSRect {
        NSMakeRect(center.x - overlaySize / 2 - dragX, center.y - overlaySize / 2 + dragY, overlaySize, overlaySize)
    }

    static func containsSendPoint(_ point: NSPoint, overlay frame: NSRect, isPaused: Bool) -> Bool {
        if isPaused {
            return hypot(point.x - frame.midX, point.y - frame.midY) <= pausedOverlayDiameter / 2
        }
        return frame.contains(point)
    }

    static func baseY(center: NSPoint, anchorTop: CGFloat?) -> CGFloat {
        (anchorTop ?? center.y + overlayVisibleDiameter / 2) + stackGap
    }

    static func frames(center: NSPoint, anchorTop: CGFloat?, stack: [(control: Control, height: CGFloat)]) -> [(control: Control, frame: NSRect)] {
        let controlX = center.x - controlSize / 2
        var y = baseY(center: center, anchorTop: anchorTop)
        var result: [(control: Control, frame: NSRect)] = []
        for entry in stack {
            result.append((entry.control, NSMakeRect(controlX, y, controlSize, entry.height)))
            y += entry.height + stackGap
        }
        return result
    }

    static func restingFrame(center: NSPoint, anchorTop: CGFloat?, height: CGFloat) -> NSRect {
        NSMakeRect(center.x - controlSize / 2, baseY(center: center, anchorTop: anchorTop), controlSize, height)
    }
}

enum ChatInputRecordingDrag {
    static let lockThreshold: CGFloat = 110

    enum Outcome: Equatable {
        case transcribe
        case lock(transcribeProgress: CGFloat?)
        case update(lockness: CGFloat, dragOffset: CGFloat, transcribeProgress: CGFloat?)
    }

    static func evaluate(dx: CGFloat, dy: CGFloat, canTranscribe: Bool, transcribeProgress: CGFloat) -> Outcome {
        let dif = max(0, dy)
        var progress: CGFloat?
        if canTranscribe {
            let left = max(0, dx)
            let value = left > dif ? min(1, left / lockThreshold) : 0
            if value >= 1 {
                return .transcribe
            }
            progress = value
        }
        if dif > lockThreshold {
            return .lock(transcribeProgress: progress)
        }
        let current = progress ?? transcribeProgress
        return .update(lockness: min(1.0, dif / lockThreshold) * (1 - current), dragOffset: dif * 0.3, transcribeProgress: progress)
    }

    static func transcribeOffset(_ progress: CGFloat) -> CGFloat {
        progress * 60
    }
}

final class RecordingTimerClock {
    var onText: ((String) -> Void)?
    private var base: Double = 0
    private var baseTimestamp: Double = 0
    private var displayed: Double = 0
    private(set) var text: String = ""
    private var animator: ConstantDisplayLinkAnimator?

    func update(duration: TimeInterval, running: Bool) {
        if duration < base {
            displayed = duration
        }
        base = duration
        baseTimestamp = CACurrentMediaTime()
        if running {
            if animator == nil {
                animator = ConstantDisplayLinkAnimator(update: { [weak self] in
                    self?.render()
                })
                animator?.isPaused = false
            }
        } else {
            stop()
        }
        render()
    }

    func stop() {
        animator?.isPaused = true
        animator = nil
    }

    private func render() {
        let elapsed = animator != nil ? max(0, CACurrentMediaTime() - baseTimestamp) : 0
        displayed = max(displayed, base + elapsed)
        let seconds = Int(displayed)
        let centiseconds = Int((displayed - TimeInterval(seconds)) * 100)
        let text = String.durationTransformed(elapsed: seconds) + String(format: ",%02d", centiseconds)
        guard text != self.text else {
            return
        }
        self.text = text
        onText?(text)
    }

    deinit {
        stop()
    }
}

enum RecordingTrimGeometry {
    static let handleWidth: CGFloat = 16
    static let gripWidth: CGFloat = 3
    static let gripHeight: CGFloat = 12
    static let gripOffset: CGFloat = 8
    static let gripVideoOffset: CGFloat = 10
    static let hitSlop: CGFloat = 9
    static let dimAlpha: CGFloat = 0.5
    static let cropInset: CGFloat = 0.15
    static let waveInset: CGFloat = handleWidth
    static let pillWidth: CGFloat = 63
    static let pillCollapsedWidth: CGFloat = 27
    static let pillHeight: CGFloat = 22
    static let pillCollapsePadding: CGFloat = 7
    static let iconSize: CGFloat = 12
    static let pillSpacing: CGFloat = 4
    static let pillPadding: CGFloat = 6
    static let minTrimWidth: CGFloat = 56
    static let trimmableDuration: Double = 2

    struct Frames: Equatable {
        var handleWidth: CGFloat
        var left: CGRect
        var right: CGRect
        var selection: CGRect
        var dimLeft: CGFloat
        var dimRight: CGFloat
        var wave: CGRect
        var waveTrim: Range<CGFloat>
        var played: CGFloat
        var gap: CGFloat
        var gripY: CGFloat
    }

    struct Pill: Equatable {
        var frame: CGRect
        var icon: CGRect
        var text: CGRect
        var collapsed: Bool
        var hidden: Bool
    }

    static func trackWidth(_ width: CGFloat) -> CGFloat {
        guard width.isFinite else { return 0 }
        return max(0, width - handleWidth * 2)
    }

    static func minimumDuration(duration: Double, width: CGFloat) -> Double {
        guard duration > 0, trackWidth(width) > 0 else { return duration }
        return min(duration, max(1, Double(minTrimWidth / trackWidth(width)) * duration))
    }

    static func clamp01(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    static func handleOriginX(for value: Double, duration: Double, width: CGFloat, scale: CGFloat) -> CGFloat {
        guard duration > 0 else { return 0 }
        return floorToScreenPixels(scale, trackWidth(width) * CGFloat(clamp01(value / duration)))
    }

    static func value(forX x: CGFloat, range: Range<Double>, duration: Double, width: CGFloat, scale: CGFloat) -> Double {
        guard x.isFinite, trackWidth(width) > 0 else { return range.lowerBound }
        if x <= handleWidth + handleOriginX(for: range.lowerBound, duration: duration, width: width, scale: scale) {
            return range.lowerBound
        }
        if x >= handleWidth + handleOriginX(for: range.upperBound, duration: duration, width: width, scale: scale) {
            return range.upperBound
        }
        let value = clamp01(Double((x - handleWidth) / trackWidth(width))) * duration
        return min(range.upperBound, max(range.lowerBound, value))
    }

    static func dragged(_ range: Range<Double>, dx: CGFloat, isEnd: Bool, duration: Double, width: CGFloat) -> Range<Double>? {
        guard duration > 0, trackWidth(width) > 0 else { return nil }
        let delta = Double(dx / trackWidth(width)) * duration
        guard delta.isFinite else { return nil }
        let minimum = min(minimumDuration(duration: duration, width: width), range.upperBound - range.lowerBound)
        if isEnd {
            return range.lowerBound ..< min(duration, max(range.lowerBound + minimum, range.upperBound + delta))
        } else {
            return max(0, min(range.upperBound - minimum, range.lowerBound + delta)) ..< range.upperBound
        }
    }

    static func frames(size: NSSize, range: Range<Double>, position: Double, duration: Double, isVideo: Bool, scale: CGFloat) -> Frames {
        let handle = min(handleWidth, size.width / 2)
        let leftX = handleOriginX(for: range.lowerBound, duration: duration, width: size.width, scale: scale)
        let rightX = handle + max(leftX, handleOriginX(for: range.upperBound, duration: duration, width: size.width, scale: scale))
        let left = CGRect(x: leftX, y: 0, width: handle, height: size.height)
        let right = CGRect(x: rightX, y: 0, width: handle, height: size.height)
        let selection = CGRect(x: left.minX, y: 0, width: max(0, right.maxX - left.minX), height: size.height)
        let dimL = isVideo ? left.maxX : selection.minX
        let dimR = isVideo ? right.minX : selection.maxX
        let wave = CGRect(x: waveInset, y: 0, width: max(0, size.width - waveInset * 2), height: size.height)
        let played = handle + handleOriginX(for: position, duration: duration, width: size.width, scale: scale)
        return Frames(handleWidth: handle, left: left, right: right, selection: selection, dimLeft: dimL, dimRight: dimR, wave: wave, waveTrim: left.maxX - waveInset ..< right.minX - waveInset, played: played, gap: max(0, right.minX - left.maxX), gripY: floorToScreenPixels(scale, (size.height - gripHeight) / 2))
    }

    static func pill(gap: CGFloat, leftX: CGFloat, height: CGFloat, icon: NSSize, text: NSSize, isVideo: Bool, scale: CGFloat) -> Pill {
        func snap(_ value: CGFloat) -> CGFloat { floorToScreenPixels(scale, value) }
        let contentWidth = icon.width + pillSpacing + text.width
        let expandedWidth = max(pillWidth, contentWidth + pillPadding * 2)
        let collapsed = gap < expandedWidth + pillCollapsePadding
        let width = collapsed ? pillCollapsedWidth : expandedWidth
        let frame = CGRect(x: leftX + snap((gap - width) / 2), y: snap((height - pillHeight) / 2), width: width, height: pillHeight)
        let iconY = snap((pillHeight - icon.height) / 2)
        let iconFrame: CGRect
        let textFrame: CGRect
        if collapsed {
            iconFrame = CGRect(x: snap((width - icon.width) / 2), y: iconY, width: icon.width, height: icon.height)
            textFrame = .zero
        } else {
            let contentX = snap((width - contentWidth) / 2)
            iconFrame = CGRect(x: contentX, y: iconY, width: icon.width, height: icon.height)
            textFrame = CGRect(x: contentX + icon.width + pillSpacing, y: snap((pillHeight - text.height) / 2), width: text.width, height: text.height)
        }
        return Pill(frame: frame, icon: iconFrame, text: textFrame, collapsed: collapsed, hidden: isVideo || gap < pillCollapsedWidth)
    }

    static func playIcon(color: NSColor, playing: Bool) -> CGImage {
        return generateImage(CGSize(width: iconSize, height: iconSize), rotatedContext: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(color.cgColor)
            if playing {
                ctx.fill(CGRect(x: 1, y: 1, width: 4, height: 10))
                ctx.fill(CGRect(x: 7, y: 1, width: 4, height: 10))
            } else {
                ctx.move(to: CGPoint(x: 1, y: 0))
                ctx.addLine(to: CGPoint(x: 1, y: 12))
                ctx.addLine(to: CGPoint(x: 11, y: 6))
                ctx.closePath()
                ctx.fillPath()
            }
        })!
    }

    static func durationText(position: Double, range: Range<Double>, isPlaying: Bool) -> String {
        let elapsed = isPlaying ? max(0, position - range.lowerBound).rounded(.down) : max(0, range.upperBound - range.lowerBound).rounded()
        return String.durationTransformed(elapsed: Int(exactly: elapsed) ?? 0)
    }

    static func durationLayout(_ text: String, color: NSColor) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: text, color: color, font: .digits(13, weight: .semibold)), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
    }

    static func thumbnailRequest(size: NSSize) -> (size: NSSize, pixel: NSSize, count: Int)? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let thumbnailSize = NSMakeSize(size.height, size.height)
        let pixelSize = thumbnailSize.multipliedByScreenScale()
        guard pixelSize.width.isFinite, pixelSize.height.isFinite, pixelSize.width > 0, pixelSize.height > 0, pixelSize.width <= 4096, pixelSize.height <= 4096, let count = Int(exactly: ceil(size.width / size.height)), count > 0, count <= 4096 else { return nil }
        return (thumbnailSize, pixelSize, count)
    }

    static func croppedThumbnail(_ image: CGImage, cell: NSSize) -> CGImage {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > 0, height > 0, cell.width > 0, cell.height > 0 else { return image }
        let inner = CGRect(x: width * cropInset, y: height * cropInset, width: width * (1 - cropInset * 2), height: height * (1 - cropInset * 2))
        let aspect = cell.width / cell.height
        var crop = inner
        if inner.width / inner.height > aspect {
            let w = inner.height * aspect
            crop = CGRect(x: inner.midX - w / 2, y: inner.minY, width: w, height: inner.height)
        } else {
            let h = inner.width / aspect
            crop = CGRect(x: inner.minX, y: inner.midY - h / 2, width: inner.width, height: h)
        }
        return image.cropping(to: crop.integral) ?? image
    }
}
