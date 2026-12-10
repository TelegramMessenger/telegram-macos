import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import InAppSettings
import AppTooltips
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import ChatHistoryModel
import MessageTextUtils
import LoomCore
import LoomUI

enum ChatInputSendModel {
    struct State: Equatable {
        enum Kind: Equatable {
            case voice
            case stop
            case send
            case slowMode(text: String, isBoost: Bool)
            case inlineCancel
            case paidStars(amount: Int64)
        }
        var kind: Kind
        var isEditing: Bool
        var isSendEnabled: Bool
        var isInlineLoading: Bool

        static let initial = State(kind: .voice, isEditing: false, isSendEnabled: true, isInlineLoading: false)
    }
    typealias Part = ChatInputSendClusterLoomHost.Part
    typealias Transition = ChatInputSendClusterLoomHost.Transition

    static let fieldSize = NSMakeSize(40, 32)
    static let buttonSize = NSMakeSize(40, 40)
    static let fieldInset: CGFloat = 4
    static let fieldTextGap: CGFloat = 6
    static let fieldMotionDuration: Double = 0.22
    static let fieldSpringStiffness: CGFloat = 555.027
    static let fieldSpringDamping: CGFloat = 47.118
    static let fieldFadeDuration: Double = 0.08
    static let fadeOutDuration: Double = 0.2
    static let planeFlightOffset = NSMakePoint(-22, 18)
    static let slowModePadding: CGFloat = 20
    static let slowModeFont: NSFont = .normalMonospaced(.text)
    static let dictationWaveFrame = NSMakeRect(7, 5, 26, 22)
    static let dictationBubbleInset: CGFloat = 8
    static let dictationRevealDelay: Double = 0.06
    static let dictationRevealDuration: Double = 0.2
    static let dictationFinishRevealDelay: Double = 0.04
    static let waveLevelDuration: Double = 0.1
    static let progressSize: CGFloat = 22
    static let paidHorizontalInset: CGFloat = 8
    static let paidContentSpacing: CGFloat = 4

    static var sendCapsuleRadius: CGFloat {
        fieldSize.height / 2
    }

    static func activePart(_ state: State) -> Part {
        if case .stop = state.kind {
            return .stop
        }
        if state.isInlineLoading {
            return .progress
        }
        switch state.kind {
        case .voice: return .voice
        case .stop: return .stop
        case .send: return .send
        case .slowMode: return .slow
        case .inlineCancel: return .cancel
        case .paidStars: return .paid
        }
    }

    static func isField(_ part: Part) -> Bool {
        part == .send || part == .paid
    }

    static func kindChanged(_ old: State, _ new: State) -> Bool {
        old.kind != new.kind || old.isInlineLoading != new.isInlineLoading
    }

    static func morphsIcon(old: State, new: State, animated: Bool, first: Bool) -> Bool {
        animated && !first && old.isEditing != new.isEditing && old.kind == .send && new.kind == .send
    }

    static func transitions(fieldInvolved field: Bool, animated: Bool) -> (appear: Transition?, disappear: Transition?) {
        guard animated else { return (nil, nil) }
        return (field ? .fieldIn : .bounceIn, field ? .fieldOut : .fadeOut)
    }

    static func hideDelay(fieldInvolved field: Bool) -> Double {
        field ? fieldFadeDuration : fadeOutDuration
    }

    static func slowModeSize(_ text: String) -> NSSize {
        let size = ChatInputSlowModeLoomHost.measure(text, font: slowModeFont)
        return NSMakeSize(size.width + slowModePadding, buttonSize.height)
    }

    static func desiredSize(active: Part, state: State, slowWidth: CGFloat, paidWidth: CGFloat) -> NSSize {
        if active == .paid {
            return NSMakeSize(paidWidth, buttonSize.height)
        }
        if case .slowMode = state.kind {
            return NSMakeSize(max(buttonSize.width, slowWidth), buttonSize.height)
        }
        return buttonSize
    }

    static func capsule(theme: TelegramPresentationTheme, visible: Bool) -> (visible: Bool, fill: NSColor, pressedFill: NSColor, radius: CGFloat) {
        let fill = theme.colors.accent
        return (visible, fill, fill.withAlphaComponent(0.8), sendCapsuleRadius)
    }

    static func wantsSparkles(available: Bool, inProgress: Bool, dictating: Bool, editing: Bool) -> Bool {
        available && !inProgress && !dictating && !editing
    }

    static func twinkles(_ context: any AccountContextProtocol) -> Bool {
        !context.isLite(.animations) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func animatesDictation(_ context: any AccountContextProtocol) -> Bool {
        !context.isLite(.animations) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func stopIcon(theme: TelegramPresentationTheme) -> CGImage {
        return generateImage(NSMakeSize(14, 14), contextGenerator: { size, context in
            context.clear(size.bounds)
            context.setFillColor(theme.colors.text.cgColor)
            context.addPath(CGPath(roundedRect: size.bounds, cornerWidth: 3, cornerHeight: 3, transform: nil))
            context.fillPath()
        })!
    }

    static func sendIcon(theme: TelegramPresentationTheme, editing: Bool) -> CGImage {
        editing ? theme.icons.chat_header_done : theme.icons.send_message_large
    }

    static func sendLabel(dictating: Bool, editing: Bool) -> String {
        if dictating || editing {
            return L.voiceOver.commonDone
        }
        return L.voiceOver.messageContextSend
    }

    static func sendTooltip(dictating: Bool) -> String? {
        dictating ? L.voiceOver.commonDone : nil
    }

    static func voiceTooltip(_ chatInteraction: ChatInteraction) -> String? {
        if chatInteraction.assistantLayout {
            return nil
        }
        return chatInteraction.recordingMode == .voice ? L.app.tooltipVoiceRecord : L.app.tooltipVideoRecord
    }

    static func voiceLabel(_ chatInteraction: ChatInteraction) -> String {
        chatInteraction.recordingMode == .voice ? L.voiceOver.chatRecordModeVoiceMessage : L.voiceOver.chatRecordModeVideoMessage
    }

    static func cancelInline(_ chatInteraction: ChatInteraction) {
        if case let .contextRequest(_, query) = chatInteraction.presentation.inputContext {
            if query.isEmpty {
                chatInteraction.clearInput()
            } else {
                chatInteraction.clearContextQuery()
            }
        }
    }

    static func stop(_ chatInteraction: ChatInteraction) {
        if let contents = chatInteraction.mode.customChatContents {
            contents.stopAnswering()
            return
        }
        _ = chatInteraction.interactionContext.engine.messages.stopIncomingTypingDraft(
            peerId: chatInteraction.peerId,
            threadId: chatInteraction.chatLocation.threadId
        ).startStandalone()
    }

    static func slowModeTap(_ chatInteraction: ChatInteraction, anchor: NSView) {
        if let totalBoostNeed = chatInteraction.presentation.totalBoostNeed {
            chatInteraction.boostToUnrestrict(.unblockSlowmode(totalBoostNeed))
        } else if let slowMode = chatInteraction.presentation.slowMode {
            showSlowModeTimeoutTooltip(slowMode, for: anchor)
        }
    }

    static func activateSend(_ chatInteraction: ChatInteraction, dictating: Bool) {
        if dictating {
            chatInteraction.voiceTranscription?.perform(.edit)
        } else {
            chatInteraction.sendMessage(false, nil, chatInteraction.presentation.messageEffect)
        }
    }

    static func showSendMenu(_ chatInteraction: ChatInteraction, dictating: Bool, event: NSEvent, anchor: NSView) {
        if dictating {
            if let menu = chatInteraction.voiceTranscription?.languageMenu() {
                chatInteraction.showInputMenu(menu, event: event, for: anchor)
            }
            return
        }
        let sendMenu = chatInteraction.sendMessageMenu(false) |> deliverOnMainQueue
        _ = sendMenu.startStandalone(next: { [weak chatInteraction] menu in
            if let menu, let chatInteraction {
                chatInteraction.showInputMenu(menu, event: event, for: anchor)
            }
        })
    }

    static func toggleRecordMode(_ chatInteraction: ChatInteraction) -> Bool {
        guard !chatInteraction.assistantLayout else { return false }
        FastSettings.toggleRecordingState()
        return true
    }

    static func showRecordModeTooltip(anchor: NSView) {
        getAppTooltip(for: FastSettings.recordingState == .voice ? .voiceRecording : .videoRecording, callback: { value in
            tooltip(for: anchor, text: value)
        })
    }

    static func menuEvent(_ event: NSEvent?, anchor: NSView, atPointer: Bool) -> NSEvent? {
        guard let window = anchor.window else { return nil }
        if let event, event.window === window {
            return event
        }
        let location: NSPoint
        if atPointer {
            location = window.mouseLocationOutsideOfEventStream
        } else {
            location = anchor.convert(NSMakePoint(anchor.bounds.midX, anchor.bounds.midY), to: nil)
        }
        return NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    static func paidContent(price: Int64, theme: TelegramPresentationTheme) -> (width: CGFloat, text: TextViewLayout, star: CGImage) {
        let layout = TextViewLayout(.initialize(string: price.prettyNumber, color: theme.colors.underSelectedColor, font: .medium(.text)))
        layout.measure(width: .greatestFiniteMagnitude)
        let star = theme.icons.chat_input_star
        let contentWidth = star.systemSize.width + paidContentSpacing + layout.layoutSize.width
        return (max(fieldSize.width, contentWidth + paidHorizontalInset * 2), layout, star)
    }

    static func paidRecord(price: Int64, theme: TelegramPresentationTheme, starName: String) -> (width: CGFloat, record: [String: Value]) {
        let content = paidContent(price: price, theme: theme)
        let size = NSMakeSize(content.width, fieldSize.height)
        let icon = content.star.systemSize
        let inner = icon.width + paidContentSpacing + content.text.layoutSize.width
        let iconX = floorToScreenPixels(System.backingScale, (size.width - inner) / 2)
        return (content.width, [
            "price": .string(price.prettyNumber),
            "icon": .string(starName),
            "iconW": .double(Double(icon.width)),
            "iconH": .double(Double(icon.height)),
            "iconX": .double(Double(iconX)),
            "iconY": .double(Double(floorToScreenPixels(System.backingScale, (size.height - icon.height) / 2))),
            "textX": .double(Double(iconX + icon.width + paidContentSpacing)),
            "textY": .double(Double(floorToScreenPixels(System.backingScale, (size.height - content.text.layoutSize.height) / 2))),
            "pw": .double(Double(size.width)),
            "bg": .string(ChatInputAccessoryLoomContent.color(theme.colors.accent)),
            "fg": .string(ChatInputAccessoryLoomContent.color(theme.colors.underSelectedColor)),
        ])
    }

    static func partSize(_ part: Part, slot: NSSize, cancelIcon: NSSize, paidWidth: CGFloat) -> NSSize {
        switch part {
        case .send: return fieldSize
        case .voice, .stop, .progress: return buttonSize
        case .cancel: return cancelIcon
        case .slow: return NSMakeSize(slot.width, buttonSize.height)
        case .paid: return NSMakeSize(paidWidth, fieldSize.height)
        }
    }

    static func partFrame(_ part: Part, slot: NSSize, cancelIcon: NSSize, paidWidth: CGFloat) -> NSRect {
        let size = partSize(part, slot: slot, cancelIcon: cancelIcon, paidWidth: paidWidth)
        return NSMakeRect((slot.width - size.width) / 2, (slot.height - size.height) / 2, size.width, size.height)
    }

    static func waveBars(_ waveform: ChatDictationWaveform, size: NSSize) -> [Value] {
        let spacing: CGFloat = 3.5
        let weights: [CGFloat] = [0.5, 0.75, 1, 0.85, 1, 0.75, 0.5]
        let start = (size.width - spacing * CGFloat(weights.count - 1)) / 2
        let samples = waveform.samples
        return weights.indices.map { index in
            let sample = samples[samples.count - weights.count + index]
            let height = 2 + sample * max(0, min(17, size.height - 4)) * weights[index]
            let x = start + CGFloat(index) * spacing
            return .list([.double(Double(x - 1)), .double(Double((size.height - height) / 2 - 1)), .double(Double(height + 2))])
        }
    }

    static func svgPath(_ path: CGPath, box: NSSize) -> String {
        func f(_ value: CGFloat) -> String {
            String(format: "%.2f", Double(value))
        }
        var parts: [String] = ["M0 0 L0 0"]
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                parts.append("M\(f(points[0].x)) \(f(points[0].y))")
            case .addLineToPoint:
                parts.append("L\(f(points[0].x)) \(f(points[0].y))")
            case .addQuadCurveToPoint:
                parts.append("Q\(f(points[0].x)) \(f(points[0].y)) \(f(points[1].x)) \(f(points[1].y))")
            case .addCurveToPoint:
                parts.append("C\(f(points[0].x)) \(f(points[0].y)) \(f(points[1].x)) \(f(points[1].y)) \(f(points[2].x)) \(f(points[2].y))")
            case .closeSubpath:
                parts.append("Z")
            @unknown default:
                break
            }
        }
        parts.append("M\(f(box.width)) \(f(box.height))")
        return parts.joined(separator: " ")
    }

    static func springTimeline(stiffness: CGFloat, damping: CGFloat) -> (duration: Double, steps: [Double], displacement: [Double]) {
        let omega = sqrt(Double(stiffness))
        let zeta = Double(damping) / (2 * omega)
        func displacement(_ t: Double) -> Double {
            if zeta < 1 {
                let wd = omega * sqrt(1 - zeta * zeta)
                return exp(-zeta * omega * t) * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
            } else if zeta == 1 {
                return (1 + omega * t) * exp(-omega * t)
            } else {
                let r1 = -omega * (zeta - sqrt(zeta * zeta - 1))
                let r2 = -omega * (zeta + sqrt(zeta * zeta - 1))
                return (r2 * exp(r1 * t) - r1 * exp(r2 * t)) / (r2 - r1)
            }
        }
        var duration = 0.05
        while duration < 3, abs(displacement(duration)) > 0.001 {
            duration += 0.01
        }
        let samples = 60
        let steps = (0 ... samples).map { Double($0) / Double(samples) }
        return (duration, steps, steps.map { displacement(duration * $0) })
    }

    static func fade(at time: Double, delay: Double, duration: Double, from: Double, to: Double, easeInOut: Bool) -> Double {
        let p = max(0, min(1, (time - delay) / duration))
        let eased = easeInOut ? p * p * (3 - 2 * p) : 1 - (1 - p) * (1 - p)
        return from + (to - from) * eased
    }

    static func dictationFlight(offset: NSPoint, now: CFTimeInterval) -> (send: Value, wave: Value, icon: Value) {
        let spring = springTimeline(stiffness: fieldSpringStiffness, damping: fieldSpringDamping)
        let times: [Value] = spring.steps.map { .double($0) }
        let x: [Value] = spring.displacement.map { .double(Double(offset.x) * $0) }
        let y: [Value] = spring.displacement.map { .double(Double(offset.y) * $0) }
        let ones: [Value] = spring.steps.map { _ in .double(1) }
        let reveal: [Value] = spring.steps.map { .double(fade(at: spring.duration * $0, delay: dictationRevealDelay, duration: dictationRevealDuration, from: 0, to: 1, easeInOut: false)) }
        let out: [Value] = spring.steps.map { .double(fade(at: spring.duration * $0, delay: 0, duration: dictationRevealDuration, from: 1, to: 0, easeInOut: true)) }
        let since = Value.double(now)
        let d = Value.double(spring.duration)
        return (
            .record(LoomRecord(["since": since, "x": .list(x), "y": .list(y), "o": .list(ones), "t": .list(times), "d": d])),
            .record(LoomRecord(["since": since, "o": .list(reveal), "t": .list(times), "d": d])),
            .record(LoomRecord(["since": since, "o": .list(out), "t": .list(times), "d": d]))
        )
    }

    static let restingFlight: Value = .record(LoomRecord(["since": .double(0), "x": .list([.double(0), .double(0)]), "y": .list([.double(0), .double(0)]), "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.01)]))
}

struct ChatInputSendBubbleMotion {
    static let settleDuration: CFTimeInterval = 0.24
    static let size = NSMakeSize(ChatInputSendModel.fieldSize.width + ChatInputSendModel.dictationBubbleInset * 2, ChatInputSendModel.fieldSize.height + ChatInputSendModel.dictationBubbleInset * 2)

    private(set) var level: CGFloat = 0
    private(set) var target: CGFloat = 0
    private(set) var energy: CGFloat = 1
    private var lastStep: CFTimeInterval
    private let origin: CFTimeInterval
    private(set) var stopping: CFTimeInterval?

    init(now: CFTimeInterval) {
        origin = now
        lastStep = now
    }

    mutating func restart(now: CFTimeInterval) {
        stopping = nil
        energy = 1
        lastStep = now
    }

    mutating func update(level value: CGFloat) {
        let clamped = min(1, max(0, value))
        if clamped - target > 0.22 {
            energy = min(1, energy + 0.3 * (clamped - target))
        }
        target = clamped
    }

    mutating func stop(now: CFTimeInterval) {
        guard stopping == nil else { return }
        stopping = now
    }

    mutating func step(now: CFTimeInterval) -> (path: CGPath, gloss: NSRect)? {
        let delta = CGFloat(min(0.05, max(0, now - lastStep)))
        lastStep = now
        let rate: CGFloat = target > level ? 18 : 5
        level += (target - level) * min(1, rate * delta)
        energy *= exp(-delta * 3.2)
        var calm: CGFloat = 1
        if let stopping {
            calm = max(0, 1 - CGFloat((now - stopping) / Self.settleDuration))
            if calm <= 0 {
                return nil
            }
            calm = calm * calm * (3 - 2 * calm)
        }
        let time = now - origin
        let inset = ChatInputSendModel.dictationBubbleInset
        let inner = NSMakeSize(Self.size.width - inset * 2, Self.size.height - inset * 2)
        let swell = 1 + (0.035 * level + 0.03 * energy * CGFloat(sin(time * 15))) * calm
        let level = self.level
        let energy = self.energy
        let points = ChatDictationBubble.outline(size: inner, swell: swell) { fraction in
            ChatDictationBubble.offset(at: fraction, time: time, level: level, energy: energy) * calm
        }
        let path = ChatDictationBubble.smoothPath(points.map { NSMakePoint($0.x + inset, $0.y + inset) })
        return (path, path.boundingBoxOfPath)
    }
}

func chatInputResolvedTheme(_ chatTheme: TelegramPresentationTheme?) -> TelegramPresentationTheme {
    return chatTheme ?? theme
}
