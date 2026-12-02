import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import Localization
import InputDataUI
import LoomCore
import LoomUI

final class ChatDictationEnhanceLoom: NSObject, ChatDictationEnhanceSurface {
    static let height: CGFloat = ChatDictationEnhanceView.height
    private static let inset: CGFloat = 12
    private static let spacing: CGFloat = 5
    private static let iconSide: CGFloat = 16
    private static let bandWidth: CGFloat = 46
    private static let dividerGap: CGFloat = 8
    private static let chevronSize = NSMakeSize(4.5, 8)
    private static let chevronInset: CGFloat = 11

    let screen: ChatInputPartScreen
    var view: NSView { screen.view }
    var onEnhance: (() -> Void)?
    var onStyles: ((NSEvent) -> Void)?
    var anchor: ((NSView) -> CGFloat?)?
    private(set) var isWorking = false
    private(set) var accentColor: NSColor = .systemBlue

    private let images: ChatLoomImageMap
    private var textColor: NSColor = .white
    private var labelLayout: TextViewLayout?
    private var icon: CGImage?
    private var chevron: CGImage?
    private var size: NSSize = NSMakeSize(0, ChatDictationEnhanceLoom.height)
    private var appear = 0
    private var pillOpacity: CGFloat = 1
    private var pillOpacityDuration: Double = 0
    private var shrink = false
    private var flow: (cover: NSRect, frames: [NSRect], run: Int)?
    private var flowRun = 0
    private var flowing = false
    private var pillHidden = false
    private var last: Value = .null

    init?(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let images = ChatLoomImageMap(prefix: "chatDictationEnhance")
        self.images = images
        weak var owner: ChatDictationEnhanceLoom?
        let libraries = ChatInputPartsLoomLibrary.dictation { owner }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.dictation.enhance", bundle: .module), environment: environment, account: nil, frame: .zero, state: [:], libraries: libraries, images: images), screen.part != nil else { return nil }
        self.screen = screen
        super.init()
        screen.role = "dictation.enhance"
        owner = self
        updateLocalizationAndTheme(theme: theme)
    }

    var handlerKey: NSObject { self }

    var surfaceWindow: NSWindow? {
        screen.view.window ?? screen.presenter?.view.window
    }

    var menuAnchorView: NSView? {
        screen.menuAnchor
    }

    private weak var host: NSView?
    private(set) var frameInContainer: NSRect = .zero

    var flowContainer: NSView? {
        screen.view.superview ?? (screen.isAttached ? host : nil)
    }

    var isShown: Bool {
        screen.isAttached || screen.view.superview != nil
    }

    func show(in inputView: ChatInputView) {
        host = inputView
        if let document = inputView.document {
            screen.attach(to: document, role: "dictation.enhance")
        } else {
            inputView.addSubview(screen.view)
        }
    }

    private func dismount() {
        if screen.isAttached {
            screen.detach()
        } else {
            screen.view.removeFromSuperview()
        }
    }

    private func windowRect() -> NSRect? {
        if let presenter = screen.presenter, presenter.view.window != nil, let element = presenter.view.element(id: presenter.prefix + "enhance.root") {
            return presenter.view.convert(presenter.view.rect(of: element), to: nil)
        }
        guard screen.view.window != nil else { return nil }
        return screen.view.convert(screen.view.bounds, to: nil)
    }

    var isMouseInside: Bool {
        guard let window = surfaceWindow, let rect = windowRect() else { return false }
        return rect.contains(window.mouseLocationOutsideOfEventStream)
    }

    func containsWindowPoint(_ point: NSPoint) -> Bool {
        windowRect()?.contains(point) ?? false
    }

    private var dividerX: CGFloat {
        Self.inset + Self.iconSide + Self.spacing + (labelLayout?.layoutSize.width ?? 0) + Self.dividerGap
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        guard let theme = theme as? TelegramPresentationTheme else { return }
        textColor = theme.colors.underSelectedColor
        accentColor = theme.colors.accent
        icon = TelegramThemeHooks.shared.image(.iconAiInput).precomposed(textColor)
        let layout = TextViewLayout(.initialize(string: L.chat.inputDictationEnhance, color: textColor, font: .medium(12.5)), maximumNumberOfLines: 1)
        layout.measure(width: 300)
        labelLayout = layout
        let color = textColor
        chevron = generateImage(NSMakeSize(ceil(Self.chevronSize.width + 2), ceil(Self.chevronSize.height + 2)), rotatedContext: { size, context in
            context.clear(size.bounds)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(1.6)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.move(to: CGPoint(x: 1, y: 1))
            context.addLine(to: CGPoint(x: 1 + Self.chevronSize.width, y: 1 + Self.chevronSize.height / 2))
            context.addLine(to: CGPoint(x: 1, y: 1 + Self.chevronSize.height))
            context.strokePath()
        })
        size = NSMakeSize(ceil(Self.inset + Self.iconSide + Self.spacing + layout.layoutSize.width + Self.dividerGap + 1 + Self.chevronInset * 2 + Self.chevronSize.width - 2), Self.height)
        push()
    }

    func updateLayout(field: NSRect, transition: ContainedViewLayoutTransition) {
        guard !flowing, let container = flowContainer else { return }
        let anchorX = anchor?(container) ?? field.midX
        let x = max(field.minX + 6, min(anchorX - size.width / 2, field.maxX - size.width - 6))
        let y = field.minY - size.height - 8
        let frame = NSMakeRect(floorToScreenPixels(System.backingScale, x), floorToScreenPixels(System.backingScale, y), size.width, size.height)
        frameInContainer = frame
        if !screen.isAttached {
            transition.updateFrame(view: screen.view, frame: frame)
        }
    }

    func animateIn() {
        appear += 1
        push()
    }

    func remove(animated: Bool) {
        guard !flowing else { return }
        if animated {
            pillOpacity = 0
            pillOpacityDuration = 0.2
            shrink = true
            push()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                withExtendedLifetime(self) {
                    self.dismount()
                }
            }
        } else {
            dismount()
        }
    }

    func setWorking(_ working: Bool) {
        guard isWorking != working else { return }
        isWorking = working
        push()
    }

    func flow(into target: NSRect?) -> CFTimeInterval {
        guard flowContainer != nil, let target, target.width > 0, target.height > 0 else {
            remove(animated: true)
            return 0
        }
        let pill = frameInContainer
        let cover = target.insetBy(dx: -4, dy: -1)
        let gather = Self.scaled(pill, by: 0.92).offsetBy(dx: 0, dy: -2)
        let overshoot = Self.scaled(cover, by: 1.035)
        flowRun += 1
        flow = (cover, [pill, gather, overshoot, cover], flowRun)
        flowing = true
        pillOpacity = 0
        pillOpacityDuration = 0.12
        push()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withExtendedLifetime(self) {
                self.pillHidden = true
                self.push()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatDictationEnhanceView.flowDuration + 0.05) {
            withExtendedLifetime(self) {
                self.dismount()
            }
        }
        return ChatDictationEnhanceView.flowDuration * ChatDictationEnhanceView.landingFraction
    }

    private static func scaled(_ rect: NSRect, by factor: CGFloat) -> NSRect {
        let width = rect.width * factor
        let height = rect.height * factor
        return NSMakeRect(rect.midX - width / 2, rect.midY - height / 2, width, height)
    }

    private func sweep(delay: Double) -> (x: [Value], times: [Value], duration: Double) {
        let sweep = isWorking ? 0.9 : 1.1
        let pause = isWorking ? 0.0 : 1.6
        let total = sweep + pause + delay
        let start = -Self.bandWidth
        let end = size.width
        return ([.double(Double(start)), .double(Double(start)), .double(Double(end)), .double(Double(end))], [.double(0), .double(delay / total), .double((delay + sweep) / total), .double(1)], total)
    }

    private func push() {
        let scale = System.backingScale
        let h = size.height
        let labelSize = labelLayout?.layoutSize ?? .zero
        let labelX = Self.inset + Self.iconSide + Self.spacing
        let dividerX = self.dividerX
        let chevronSize = chevron?.backingSize ?? .zero
        let sheen = sweep(delay: 0)
        let outline = sweep(delay: 0.12)
        let spring = ChatInputRecordingSpring.bounce(from: 0.3, to: 1, duration: 0.45)
        let lift: [Value] = spring.values.map { value in .double(Double(h / 2) * (1 - (value.asDouble ?? 1))) }
        let clear = ChatInputAccessoryLoomContent.color(NSColor.white.withAlphaComponent(0))
        var fields: [String: Value] = [
            "pill": .bool(!pillHidden),
            "w": .double(Double(size.width)),
            "h": .double(Double(h)),
            "tint": ChatInputRootGlassLoomHost.tintValue(accentColor),
            "accent": .string(ChatInputAccessoryLoomContent.color(accentColor)),
            "icon": images.replaceSlot("icon", icon),
            "iy": .double(Double(floorToScreenPixels(scale, (h - Self.iconSide) / 2))),
            "label": .string(labelLayout?.attributedString.string ?? ""),
            "fg": .string(ChatInputAccessoryLoomContent.color(textColor)),
            "lx": .double(Double(labelX)),
            "ly": .double(Double(floorToScreenPixels(scale, (h - labelSize.height) / 2))),
            "dx": .double(Double(floorToScreenPixels(scale, dividerX))),
            "dy": .double(Double(floorToScreenPixels(scale, (h - 14) / 2))),
            "dw": .double(Double(1 / max(1, scale))),
            "dc": .string(ChatInputAccessoryLoomContent.color(textColor.withAlphaComponent(0.35))),
            "chevron": images.replaceSlot("chevron", chevron),
            "cx": .double(Double(floorToScreenPixels(scale, dividerX + 1 + Self.chevronInset - 1) - 1)),
            "cy": .double(Double((h - Self.chevronSize.height) / 2 - 1)),
            "cw": .double(Double(chevronSize.width)),
            "ch": .double(Double(chevronSize.height)),
            "split": .double(Double(dividerX - 2)),
            "band": .double(Double(Self.bandWidth)),
            "sheen": .list([.string(clear), .string(ChatInputAccessoryLoomContent.color(NSColor.white.withAlphaComponent(0.28))), .string(clear)]),
            "rim": .list([.string(clear), .string(ChatInputAccessoryLoomContent.color(NSColor.white.withAlphaComponent(0.85))), .string(clear)]),
            "sx": .list(sheen.x), "st": .list(sheen.times), "sd": .double(sheen.duration),
            "ox": .list(outline.x), "ot": .list(outline.times), "od": .double(outline.duration),
            "sr": .int(isWorking ? 1 : 0),
            "working": .bool(isWorking),
            "o": .double(Double(pillOpacity)),
            "fd": .double(pillOpacityDuration),
            "as": .list(spring.values), "at": .list(spring.times), "ay": .list(lift), "ar": .int(appear),
            "shrink": .bool(shrink),
            "a11y": .string(isWorking ? L.chat.inputDictationEnhancing : L.chat.inputDictationEnhanceAccessibility),
        ]
        if let flow, let pill = flow.frames.first {
            let cover = flow.cover
            let widths: [Value] = flow.frames.map { .double(Double($0.width)) }
            let heights: [Value] = flow.frames.map { .double(Double($0.height)) }
            let xs: [Value] = flow.frames.map { .double(Double($0.midX - cover.midX)) }
            let ys: [Value] = flow.frames.map { .double(Double($0.midY - cover.midY)) }
            fields["flow"] = .record(LoomRecord([
                "on": .bool(true),
                "x": .double(Double(cover.minX - pill.minX)),
                "y": .double(Double(cover.minY - pill.minY)),
                "w": .double(Double(cover.width)),
                "h": .double(Double(cover.height)),
                "r": .double(Double(min(7, cover.height / 2))),
                "fw": .list(widths), "fh": .list(heights), "fx": .list(xs), "fy": .list(ys),
                "ft": .list([.double(0), .double(0.2), .double(ChatDictationEnhanceView.landingFraction), .double(1)]),
                "fo": .list([.double(0), .double(1), .double(1), .double(0.9), .double(0)]),
                "fot": .list([.double(0), .double(0.08), .double(0.45), .double(ChatDictationEnhanceView.landingFraction), .double(1)]),
                "d": .double(ChatDictationEnhanceView.flowDuration),
                "run": .int(flow.run),
            ]))
        } else {
            fields["flow"] = .record(LoomRecord(["on": .bool(false)]))
        }
        let value: Value = .record(LoomRecord(fields))
        guard value != last else { return }
        last = value
        _ = screen.handle("update", [value])
    }
}

extension ChatControllerView {
    func showDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom) -> Bool {
        if let current = dictationEnhanceLoom, current !== loom {
            current.remove(animated: false)
        }
        dictationEnhanceLoom = loom
        loom.updateLocalizationAndTheme(theme: theme)
        loom.show(in: inputView)
        inputView.dictationEnhance = loom
        layoutDictationEnhanceLoom(transition: .immediate)
        loom.animateIn()
        return true
    }

    func hideDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom, animated: Bool) {
        if dictationEnhanceLoom === loom {
            dictationEnhanceLoom = nil
        }
        guard loom.isShown else { return }
        loom.remove(animated: animated && window != nil)
    }

    func layoutDictationEnhanceLoom(transition: ContainedViewLayoutTransition) {
        guard let loom = dictationEnhanceLoom, let container = loom.flowContainer else { return }
        loom.updateLayout(field: inputView.transcriptionFrame(in: container), transition: transition)
    }
}
