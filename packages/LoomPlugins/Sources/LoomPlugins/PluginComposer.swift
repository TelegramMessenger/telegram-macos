import AppKit
import LoomCompilerXPC
import LoomCore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI

public struct LoomPluginComposerPeer: Equatable {
    public let title: String
    public let canSend: Bool
    public let unreadCount: Int
    public let restriction: String?

    public init(title: String, canSend: Bool, unreadCount: Int, restriction: String? = nil) {
        self.title = title
        self.canSend = canSend
        self.unreadCount = unreadCount
        self.restriction = restriction
    }
}

public protocol LoomPluginComposerBackend: AnyObject {
    func observeComposerPeer(_ peer: LoomPluginPeer, _ update: @escaping (LoomPluginComposerPeer?) -> Void) -> () -> Void
    func sendComposedText(_ text: String, to peer: LoomPluginPeer, completion: @escaping (Bool) -> Void)
    func markComposerPeerRead(_ peer: LoomPluginPeer)
}

public enum LoomPluginComposerRefusal: String, Equatable {
    case noTarget, unavailable, background, notVisible, labelTooRecent, empty, tooLong, cannotSend, rateLimited, busy, composerHidden
}

public struct LoomPluginComposerSlot: Equatable {
    public enum Style: String, Equatable { case plain, glass }

    public static let prefix = "composer:"
    public static let sizes: ClosedRange<CGFloat> = 11...18
    public static let defaultSize: CGFloat = 13

    public var style: Style
    public var monospaced: Bool
    public var size: CGFloat
    public var text: CGColor?
    public var placeholder: CGColor?
    public var accent: CGColor?
    public var commandPrefix: String?

    public init(style: Style = .plain, monospaced: Bool = false, size: CGFloat = Self.defaultSize,
                text: CGColor? = nil, placeholder: CGColor? = nil, accent: CGColor? = nil, commandPrefix: String? = nil) {
        self.style = style
        self.monospaced = monospaced
        self.size = size
        self.text = text
        self.placeholder = placeholder
        self.accent = accent
        self.commandPrefix = commandPrefix
    }

    public static func parse(_ name: String) -> LoomPluginComposerSlot? {
        guard name.hasPrefix(prefix) else { return nil }
        guard name.utf8.count <= 256 else { return LoomPluginComposerSlot() }
        let fields = name.dropFirst(prefix.count).split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        func field(_ index: Int) -> String { fields.indices.contains(index) ? fields[index] : "" }
        let size = Double(field(2)).map { CGFloat($0) }.flatMap { $0.isFinite ? $0 : nil } ?? defaultSize
        return LoomPluginComposerSlot(style: field(0) == "glass" ? .glass : .plain, monospaced: field(1) == "monospaced",
                                      size: min(sizes.upperBound, max(sizes.lowerBound, size)),
                                      text: color(field(3)), placeholder: color(field(4)), accent: color(field(5)),
                                      commandPrefix: prefix(field(6)))
    }

    static let prefixCharacters = Set("/!>:$#.\\")

    static func prefix(_ raw: String) -> String? {
        guard (1...2).contains(raw.count), raw.allSatisfy({ prefixCharacters.contains($0) }) else { return nil }
        return raw
    }

    static func color(_ hex: String) -> CGColor? {
        guard hex.hasPrefix("#"), hex.count == 7 || (hex.count == 9 && hex.uppercased().hasSuffix("FF")) else { return nil }
        let digits = hex.dropFirst().prefix(6)
        guard digits.allSatisfy({ $0.isHexDigit }), let value = UInt32(digits, radix: 16) else { return nil }
        let red = CGFloat((value >> 16) & 0xFF) / 255, green = CGFloat((value >> 8) & 0xFF) / 255, blue = CGFloat(value & 0xFF) / 255
        return CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), components: [red, green, blue, 1])
    }

    var minimumSize: CGSize {
        style == .glass ? CGSize(width: 200, height: 36) : CGSize(width: 160, height: max(20, size + 8))
    }
}

public enum LoomPluginComposerSlotProblem: String, Equatable {
    case hidden, transparent, transformed, scrolled, clipped, tooSmall
}

public struct LoomPluginComposerColors: Equatable {
    public let text: CGColor
    public let placeholder: CGColor
    public let accent: CGColor
    public let backdrop: Bool
}

public final class LoomPluginComposer {
    public static let height: CGFloat = 76
    public static let labelDelay: TimeInterval = 0.3
    public static let minimumInterval: TimeInterval = 0.3
    public static let burst = 10
    public static let burstWindow: TimeInterval = 10
    public static let maxLength = 4096
    static let readMarkInterval: TimeInterval = 1
    static let pendingFocusLifetime: TimeInterval = 1

    public let view: LoomView
    public let embeddedView: LoomView
    public private(set) var target: LoomPluginPeer?
    public private(set) var peer: LoomPluginComposerPeer?
    public private(set) var lastRefusal: LoomPluginComposerRefusal?
    public private(set) var slot: LoomPluginComposerSlot?
    public private(set) var slotFrame: CGRect = .zero
    public private(set) var slotProblem: LoomPluginComposerSlotProblem?
    public private(set) var slotColors: LoomPluginComposerColors?
    public var isFrontmost: () -> Bool
    public var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var onVisibilityChange: (() -> Void)?
    var onLeave: (() -> Void)?
    var resync: (() -> Void)?

    private weak var session: LoomPluginSession?
    private weak var registry: LoomPluginRegistry?
    private let backend: LoomPluginComposerBackend
    private let journal: TelegramWriteJournal
    private let localize: (String) -> String
    private let format: (String, [String]) -> String
    private var theme: LoomTheme
    private var labelShownAt: TimeInterval = .infinity
    private var slotStableSince: TimeInterval = -.infinity
    private var drafts: [String: String] = [:]
    private var sendTimes: [TimeInterval] = []
    private var sending = false
    private var stopObserving: (() -> Void)?
    private var lastReadMark: TimeInterval = -.infinity
    private var observers: [NSObjectProtocol] = []
    private var focusWhenReady = false
    private var pendingFocusUntil: TimeInterval = -.infinity
    private var pluginTextAt: TimeInterval = -.infinity

    init(session: LoomPluginSession, registry: LoomPluginRegistry, backend: LoomPluginComposerBackend, journal: TelegramWriteJournal,
         theme: LoomTheme, images: LoomImageSource?, localize: @escaping (String) -> String,
         format: @escaping (String, [String]) -> String) {
        self.session = session
        self.registry = registry
        self.backend = backend
        self.journal = journal
        self.localize = localize
        self.format = format
        self.theme = theme
        let caption = format("Composer.Caption", [session.manifest.name])
        let shared: [String: Value] = ["sendTitle": .string(localize("Plugins.Composer.Send")), "caption": .string(caption), "lockLabel": .string(caption)]
        self.view = LoomPluginInterface.view("plugin.composer", theme: theme, state: shared,
                                             size: NSSize(width: 480, height: Self.height), localize: localize, images: images)
        self.embeddedView = LoomPluginInterface.view("plugin.composer.embedded", theme: theme, state: shared,
                                                     size: NSSize(width: 320, height: 28), localize: localize, images: images, natives: true)
        self.isFrontmost = { false }
        isFrontmost = { [weak view] in
            guard let window = view?.window, window.isVisible, window.isKeyWindow else { return false }
            return NSApp.isActive
        }
        view.isHidden = true
        embeddedView.isHidden = true
        embeddedView.backgroundToken = "clear"
        embeddedView.routesKeys = true
        embeddedView.routesShortcutKeys = true
        view.onEmit = { [weak self] action, args in
            guard action == "send", let self, self.slot == nil else { return }
            self.submit(args.first?.asString ?? "")
        }
        embeddedView.onEmit = { [weak self] action, args in
            guard let self else { return }
            switch action {
            case "send" where self.slot != nil: self.submit(args.first?.asString ?? "")
            case "leave": self.onLeave?()
            case "pass": self.embeddedView.passEvent()
            case "edit": self.textEdited(args.first?.asString ?? "")
            case "key": if !self.routeKey(args.first?.asString ?? "") { self.embeddedView.passEvent() }
            default: break
            }
        }
        let center = NotificationCenter.default
        observers = [NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.markReadIfShown() }
        }
    }

    deinit {
        stopObserving?()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    public var isShown: Bool { target != nil && slot == nil }
    public var isEmbedded: Bool { slot != nil }
    public var activeView: LoomView { slot == nil ? view : embeddedView }
    var showsEmbedded: Bool { (target != nil || commandPrefix != nil) && slot != nil && slotProblem != .hidden }
    public var commandPrefix: String? { slot?.commandPrefix }

    func isCommand(_ text: String) -> Bool {
        guard let prefix = commandPrefix else { return false }
        return text.hasPrefix(prefix) && !text.hasPrefix(prefix + prefix)
    }

    var isReadOnly: Bool { target != nil && peer?.canSend == false }

    var ownsLine: Bool { commandPrefix != nil && (target == nil || isReadOnly) }

    func textEdited(_ text: String) {
        guard let session, commandPrefix != nil, text.isEmpty || isCommand(text) || ownsLine else { return }
        session.composerInput(text)
    }

    func routeKey(_ name: String) -> Bool {
        guard let session, ["up", "down", "tab"].contains(name), commandPrefix != nil else { return false }
        let text = currentText()
        guard text.isEmpty || isCommand(text) || ownsLine else { return false }
        return session.composerKey(name, text: text)
    }

    @discardableResult
    func setCommandText(_ text: String) -> Bool {
        guard slot != nil, (text.isEmpty || isCommand(text) || ownsLine), text.utf16.count <= Self.maxLength,
              !text.contains(where: { $0.isNewline }) else { return false }
        let current = currentText()
        guard current.isEmpty || isCommand(current) || ownsLine else { return false }
        pluginTextAt = uptime()
        showText(text, in: embeddedView)
        return true
    }

    private func showText(_ text: String, in target: LoomView) {
        target.publish("text", .string(text))
        target.updateNow()
        if let editor = target.window?.firstResponder as? NSTextView, let field = target.firstTextInputResponder(),
           (editor.delegate as AnyObject?) === field, editor.string != text {
            editor.string = text
            editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
    }

    private func readOnlyText(_ peer: LoomPluginComposerPeer) -> String {
        peer.restriction ?? format("Composer.ReadOnly", [peer.title])
    }

    private func commandPlaceholder(_ prefix: String, title: String) -> String {
        guard target != nil else { return format("Composer.CommandsOnly", [prefix]) }
        if let peer, !peer.canSend { return format("Composer.ReadOnlyCommands", [readOnlyText(peer), prefix]) }
        return format("Composer.CommandPlaceholder", [title, prefix])
    }

    private func refreshPrompt() {
        let title = peer?.title ?? ""
        embeddedView.publish("readOnly", .bool(isReadOnly))
        if let prefix = commandPrefix {
            embeddedView.publish("prompt", .string(target == nil ? "$" : title + " ›"))
            embeddedView.publish("placeholder", .string(commandPlaceholder(prefix, title: title)))
            embeddedView.publish("commands", .bool(true))
        } else {
            embeddedView.publish("prompt", .string(title + " ›"))
            embeddedView.publish("commands", .bool(false))
        }
    }

    func retheme(_ theme: LoomTheme) {
        self.theme = theme
        view.update(theme: LoomUIContext(theme: theme, localize: localize))
        applyEmbeddedTheme()
    }

    private func applyEmbeddedTheme() {
        var themed = theme
        if slot?.style == .plain, let colors = slotColors, !colors.backdrop {
            themed.colors["text"] = colors.text
            themed.colors["secondary"] = colors.placeholder
            themed.colors["accent"] = colors.accent
        }
        var context = LoomUIContext(theme: themed, localize: localize)
        LoomSandboxNatives.installed.apply(to: &context)
        embeddedView.update(theme: context)
    }

    private func publish(_ key: String, _ value: Value) {
        view.publish(key, value)
        embeddedView.publish(key, value)
    }

    private func refreshViews() {
        view.updateNow()
        embeddedView.updateNow()
    }

    func setTarget(_ next: LoomPluginPeer?, focus: Bool) {
        guard next != target else {
            if focus, next != nil { requestFocus() }
            return
        }
        if let target { drafts[target.id] = currentText() }
        stopObserving?()
        stopObserving = nil
        target = next
        peer = nil
        lastRefusal = nil
        labelShownAt = .infinity
        lastReadMark = -.infinity
        focusWhenReady = focus
        publish("peerId", .string(next?.id ?? ""))
        publish("title", .string(""))
        publish("hint", .string(""))
        publish("canSend", .bool(false))
        publish("text", .string(next.flatMap { drafts[$0.id] } ?? ""))
        publish("placeholder", .string(localize("Plugins.Composer.Loading")))
        publish("targetLabel", .string(""))
        refreshPrompt()
        applyVisibility()
        refreshViews()
        onVisibilityChange?()
        guard let next else { return }
        stopObserving = backend.observeComposerPeer(next) { [weak self] info in
            self?.peerChanged(info, for: next)
        }
    }

    private func applyVisibility() {
        view.isHidden = !isShown
        embeddedView.isHidden = !showsEmbedded
    }

    private func peerChanged(_ info: LoomPluginComposerPeer?, for peerId: LoomPluginPeer) {
        guard target == peerId else { return }
        guard let info, !info.title.isEmpty else {
            peer = nil
            labelShownAt = .infinity
            publish("canSend", .bool(false))
            embeddedView.publish("readOnly", .bool(false))
            refreshViews()
            return
        }
        let titleChanged = peer?.title != info.title
        peer = info
        publish("title", .string(info.title))
        publish("canSend", .bool(info.canSend))
        publish("placeholder", .string(info.canSend ? format("Composer.Placeholder", [info.title]) : readOnlyText(info)))
        publish("targetLabel", .string(info.canSend ? format("Composer.Target", [info.title]) : readOnlyText(info)))
        refreshPrompt()
        refreshViews()
        if titleChanged { labelShownAt = uptime() }
        if focusWhenReady, info.canSend || ownsLine {
            focusWhenReady = false
            requestFocus()
        }
        markReadIfShown()
    }

    func updateSlot(_ next: LoomPluginComposerSlot?, frame: CGRect, problem: LoomPluginComposerSlotProblem?, colors: LoomPluginComposerColors?) {
        let wasEmbedded = slot != nil
        let moved = abs(frame.minX - slotFrame.minX) > 0.5 || abs(frame.minY - slotFrame.minY) > 0.5 ||
            abs(frame.width - slotFrame.width) > 0.5 || abs(frame.height - slotFrame.height) > 0.5
        let presentationChanged = next != slot || problem != slotProblem || moved
        guard presentationChanged || colors != slotColors else {
            if pendingFocusUntil >= uptime() { requestFocus() }
            return
        }
        if wasEmbedded != (next != nil) {
            let text = currentText()
            slot = next
            activeView.publish("text", .string(text))
            (next == nil ? embeddedView : view).publish("text", .string(""))
        } else {
            slot = next
        }
        if presentationChanged { slotStableSince = uptime() }
        slotFrame = frame
        slotProblem = problem
        slotColors = colors
        if let next {
            embeddedView.publish("style", .string(next.style.rawValue))
            embeddedView.publish("mono", .bool(next.monospaced))
            embeddedView.publish("size", .double(Double(next.size)))
            embeddedView.publish("enabled", .bool(problem == nil))
            embeddedView.publish("backdrop", .bool(colors?.backdrop ?? false))
            embeddedView.publish("hint", .string(problem == nil || problem == .hidden ? "" : localize("Plugins.Composer.Covered")))
            refreshPrompt()
            applyEmbeddedTheme()
        }
        applyVisibility()
        refreshViews()
        if wasEmbedded != (next != nil) { onVisibilityChange?() }
        if pendingFocusUntil >= uptime() { requestFocus() }
    }

    func revalidate() {
        guard let target else { return }
        guard let session, session.active, session.allows(LoomPluginManifest.composePermission), session.canSeePeer(target.id) else {
            drafts.removeAll()
            setTarget(nil, focus: false)
            return
        }
    }

    func close() {
        drafts.removeAll()
        stopObserving?()
        stopObserving = nil
        target = nil
        view.onEmit = nil
        embeddedView.onEmit = nil
        view.isHidden = true
        embeddedView.isHidden = true
        session?.composerLayoutChanged()
    }

    func currentText() -> String {
        activeView.runtime.value(of: "text")?.asString ?? ""
    }

    func focusForTyping() -> Bool {
        let target = activeView
        guard !target.isHidden, slotProblem == nil, !isReadOnly || ownsLine else { return false }
        guard let window = target.window, let responder = target.firstTextInputResponder() else { return false }
        return window.makeFirstResponder(responder)
    }

    private func requestFocus() {
        if slot != nil, slotProblem != nil || (peer?.canSend != true && !ownsLine) {
            pendingFocusUntil = uptime() + Self.pendingFocusLifetime
            return
        }
        pendingFocusUntil = -.infinity
        let target = activeView
        guard let window = target.window, let responder = target.firstTextInputResponder() else { return }
        window.makeFirstResponder(responder)
    }

    private func showHint(_ key: String?) {
        let text = key.map { localize("Plugins.Composer." + $0) } ?? ""
        view.publish("hint", .string(text))
        embeddedView.publish("hint", .string(text.isEmpty && slotProblem != nil && slotProblem != .hidden ? localize("Plugins.Composer.Covered") : text))
        refreshViews()
    }

    @discardableResult
    public func submit(_ entered: String) -> Bool {
        var typed = entered
        if let prefix = commandPrefix, slot != nil {
            if typed.hasPrefix(prefix + prefix) {
                typed = String(typed.dropFirst(prefix.count))
            } else if typed.hasPrefix(prefix) {
                return routeCommand(typed)
            } else if ownsLine {
                return routeCommand(typed)
            }
        }
        let now = uptime()
        let permission = TelegramReadPermission(rawValue: LoomPluginManifest.composePermission)
        guard let session, let target else { return refuse(.noTarget, hint: nil, now: now) }
        func deny(_ refusal: LoomPluginComposerRefusal, hint: String?, decision: TelegramWriteDecision = .denied,
                  code: TelegramAPIErrorCode) -> Bool {
            _ = journal.recordHostWrite(pluginId: session.id, operation: .sendText, permission: permission, decision: decision,
                                        timestamp: now, targetPeerId: target.id, errorCode: code)
            return refuse(refusal, hint: hint, now: now)
        }
        guard session.active, session.runtimeAvailable, session.allows(LoomPluginManifest.composePermission) else {
            return deny(.unavailable, hint: nil, code: .permissionDenied)
        }
        guard !session.context.point.background, isFrontmost() else {
            return deny(.background, hint: nil, code: .confirmationUnavailable)
        }
        guard session.canSeePeer(target.id) else {
            setTarget(nil, focus: false)
            return deny(.notVisible, hint: nil, code: .hiddenPeer)
        }
        if slot != nil {
            resync?()
            guard slotProblem == nil else {
                return deny(.composerHidden, hint: "Covered", code: .confirmationUnavailable)
            }
        }
        let presented = slot == nil ? labelShownAt : max(labelShownAt, slotStableSince, pluginTextAt)
        guard let peer, now - presented >= Self.labelDelay else {
            return deny(.labelTooRecent, hint: "CheckRecipient", code: .confirmationRequired)
        }
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return refuse(.empty, hint: nil, now: now) }
        guard text.utf16.count <= Self.maxLength else { return refuse(.tooLong, hint: "TooLong", now: now) }
        guard peer.canSend else { return deny(.cannotSend, hint: nil, code: .permissionDenied) }
        guard !sending else { return refuse(.busy, hint: nil, now: now) }
        sendTimes.removeAll { now - $0 >= Self.burstWindow }
        if let last = sendTimes.last, now - last < Self.minimumInterval {
            return deny(.rateLimited, hint: "Slow", decision: .rateLimited, code: .rateLimited)
        }
        guard sendTimes.count < Self.burst else {
            return deny(.rateLimited, hint: "Slow", decision: .rateLimited, code: .rateLimited)
        }
        sendTimes.append(now)
        sending = true
        lastRefusal = nil
        drafts[target.id] = nil
        publish("text", .string(""))
        showText("", in: activeView)
        publish("hint", .string(""))
        publish("sending", .bool(true))
        refreshViews()
        backend.sendComposedText(text, to: target) { [weak self, weak session] sent in
            let finish = {
                guard let self else { return }
                self.sending = false
                self.publish("sending", .bool(false))
                _ = self.journal.recordHostWrite(pluginId: session?.id ?? "", operation: .sendText, permission: permission,
                                                 decision: sent ? .executed : .failed, timestamp: self.uptime(),
                                                 targetPeerId: target.id, errorCode: sent ? nil : .backendFailed)
                if !sent, self.target == target, self.currentText().isEmpty {
                    self.showText(typed, in: self.activeView)
                    self.publish("hint", .string(self.localize("Plugins.Composer.Failed")))
                }
                self.refreshViews()
                if sent, let session, session.active { session.composerDidSend(target) }
            }
            if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
        }
        return true
    }

    private func routeCommand(_ text: String) -> Bool {
        guard let session, session.active, session.runtimeAvailable, slotProblem == nil,
              text.utf16.count <= Self.maxLength else { return false }
        lastRefusal = nil
        embeddedView.publish("hint", .string(""))
        showText("", in: embeddedView)
        registry?.access(session.id, permission: LoomPluginManifest.composePermission, operation: "composer.command", allowed: true)
        session.composerCommand(text)
        return true
    }

    private func refuse(_ refusal: LoomPluginComposerRefusal, hint: String?, now: TimeInterval) -> Bool {
        lastRefusal = refusal
        showHint(hint)
        return false
    }

    func markReadIfShown() {
        guard let session, let target, let peer, peer.unreadCount > 0, !activeView.isHidden, slot == nil || slotProblem == nil,
              session.active, session.runtimeAvailable, session.allows(LoomPluginManifest.composePermission),
              session.canSeePeer(target.id), session.liveView?.window != nil, isFrontmost() else { return }
        let now = uptime()
        guard now - lastReadMark >= Self.readMarkInterval else { return }
        lastReadMark = now
        registry?.access(session.id, permission: LoomPluginManifest.composePermission, operation: "composer.markRead", allowed: true)
        backend.markComposerPeerRead(target)
    }
}

enum LoomPluginComposerContrast {
    static let textRatio: CGFloat = 4.5
    static let markRatio: CGFloat = 3

    struct RGB: Equatable {
        let red: CGFloat, green: CGFloat, blue: CGFloat
    }

    static func rgb(_ color: CGColor) -> RGB? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: space, intent: .defaultIntent, options: nil),
              let components = converted.components, components.count >= 3 else { return nil }
        return RGB(red: components[0], green: components[1], blue: components[2])
    }

    static func luminance(_ color: RGB) -> CGFloat {
        func channel(_ value: CGFloat) -> CGFloat {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.red) + 0.7152 * channel(color.green) + 0.0722 * channel(color.blue)
    }

    static func ratio(_ a: RGB, _ b: RGB) -> CGFloat {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func worstRatio(_ color: CGColor?, against samples: [RGB]) -> CGFloat {
        guard let color, let ink = rgb(color), !samples.isEmpty else { return 0 }
        return samples.map { ratio(ink, $0) }.min() ?? 0
    }

    static func samples(of view: LoomView, in rect: CGRect, columns: Int = 24, rows: Int = 6) -> [RGB] {
        guard rect.width >= 1, rect.height >= 1, rect.width.isFinite, rect.height.isFinite, view.bounds.width >= 1, view.bounds.height >= 1 else { return [] }
        let scale = max(0.1, min(1, CGFloat(columns) / rect.width, CGFloat(rows) / rect.height))
        guard let image = view.snapshotImage(scale: scale) else { return [] }
        let pixelScale = CGFloat(image.width) / view.bounds.width
        let crop = CGRect(x: rect.minX * pixelScale, y: rect.minY * pixelScale, width: rect.width * pixelScale, height: rect.height * pixelScale)
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !crop.isEmpty, let region = image.cropping(to: crop) else { return [] }
        let bitmap = NSBitmapImageRep(cgImage: region)
        let stepX = max(1, bitmap.pixelsWide / columns), stepY = max(1, bitmap.pixelsHigh / rows)
        var out: [RGB] = []
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: stepY) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: stepX) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                out.append(RGB(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent))
            }
        }
        return out
    }

    static func resolve(_ slot: LoomPluginComposerSlot, samples: [RGB]) -> LoomPluginComposerColors {
        let fallbackDark = LoomPluginComposerColors(text: CGColor(gray: 0.96, alpha: 1), placeholder: CGColor(gray: 0.68, alpha: 1),
                                                    accent: CGColor(gray: 1, alpha: 1), backdrop: false)
        let fallbackLight = LoomPluginComposerColors(text: CGColor(gray: 0.07, alpha: 1), placeholder: CGColor(gray: 0.38, alpha: 1),
                                                     accent: CGColor(gray: 0, alpha: 1), backdrop: false)
        func readable(_ colors: LoomPluginComposerColors) -> Bool {
            worstRatio(colors.text, against: samples) >= textRatio && worstRatio(colors.placeholder, against: samples) >= markRatio &&
                worstRatio(colors.accent, against: samples) >= markRatio
        }
        guard !samples.isEmpty else {
            return LoomPluginComposerColors(text: fallbackLight.text, placeholder: fallbackLight.placeholder, accent: fallbackLight.accent, backdrop: true)
        }
        let average = samples.map(luminance).reduce(0, +) / CGFloat(samples.count)
        let fallback = average < 0.18 ? fallbackDark : fallbackLight
        if let text = slot.text {
            let wanted = LoomPluginComposerColors(text: text, placeholder: slot.placeholder ?? fallback.placeholder,
                                                  accent: slot.accent ?? fallback.accent, backdrop: false)
            if readable(wanted) { return wanted }
        }
        if readable(fallback) { return fallback }
        let other = fallback == fallbackDark ? fallbackLight : fallbackDark
        if readable(other) { return other }
        return LoomPluginComposerColors(text: fallbackLight.text, placeholder: fallbackLight.placeholder, accent: fallbackLight.accent, backdrop: true)
    }
}
