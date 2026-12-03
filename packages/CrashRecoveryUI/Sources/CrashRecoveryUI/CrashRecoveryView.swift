import Cocoa
import LoomCore
import LoomNative
import LoomUI
import ColorPalette

struct CrashRecoveryContent: Equatable {
    enum Symbol: Equatable, CaseIterable {
        case activity
        case download
        case ready
        case upToDate
        case warning
        case appStore
        case website
    }
    var symbol: Symbol
    var title: String
    var detail: String
    var progress: CGFloat?
    var primaryTitle: String
    var primaryEnabled: Bool
    var secondaryEnabled: Bool
    var showsWebsite: Bool
    var showsReset: Bool
}

struct CrashRecoveryStrings {
    var title: String
    var message: String
    var continueTitle: String
    var websiteTitle: String
    var resetTitle: String
    var confirmTitle: String
    var confirmText: String
    var confirmCancel: String
    var confirmReset: String
}

private extension CrashRecoveryContent.Symbol {
    var imageName: String? {
        switch self {
        case .activity:
            return nil
        case .download:
            return "recovery.symbol.download"
        case .ready:
            return "recovery.symbol.ready"
        case .upToDate:
            return "recovery.symbol.upToDate"
        case .warning:
            return "recovery.symbol.warning"
        case .appStore:
            return "recovery.symbol.appStore"
        case .website:
            return "recovery.symbol.website"
        }
    }

    var symbolNames: [String] {
        switch self {
        case .activity:
            return []
        case .download:
            return ["arrow.down.circle.fill"]
        case .ready:
            return ["checkmark.seal.fill"]
        case .upToDate:
            return ["checkmark.circle.fill"]
        case .warning:
            return ["exclamationmark.triangle.fill"]
        case .appStore:
            return ["arrow.down.app.fill", "arrow.down.circle.fill"]
        case .website:
            return ["safari.fill"]
        }
    }

    func color(_ palette: ColorPalette) -> NSColor {
        switch self {
        case .activity, .download, .ready, .appStore, .website:
            return palette.accent
        case .upToDate:
            return palette.greenUI
        case .warning:
            return NSColor.systemOrange
        }
    }
}

private final class CrashRecoveryImages {
    static let iconName = "recovery.icon"

    private let palette: ColorPalette
    private let lock = NSLock()
    private var cache: [String: CGImage] = [:]

    init(palette: ColorPalette) {
        self.palette = palette
    }

    func image(_ name: String) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[name] {
            return cached
        }
        guard let created = make(name) else {
            return nil
        }
        cache[name] = created
        return created
    }

    private func make(_ name: String) -> CGImage? {
        if name == CrashRecoveryImages.iconName {
            return applicationIcon()
        }
        guard let symbol = CrashRecoveryContent.Symbol.allCases.first(where: { $0.imageName == name }) else {
            return nil
        }
        guard #available(macOS 11.0, *) else {
            return nil
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        let base = symbol.symbolNames.lazy.compactMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }.first
        return base?.withSymbolConfiguration(configuration)?.precomposed(symbol.color(palette))
    }

    private func applicationIcon() -> CGImage? {
        guard let icon = NSApp.applicationIconImage else {
            return nil
        }
        let side = CrashRecoveryView.iconSize * System.backingScale
        var rect = NSMakeRect(0, 0, side, side)
        return icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}

private final class CrashRecoveryGlass: LoomHostedGlass {
    let glass: LiquidGlassView
    private let theme: PresentationTheme
    private var themed = false
    var view: NSView { glass }

    init(_ spec: LoomGlassSpec, theme: PresentationTheme) {
        self.theme = theme
        let force: LiquidGlassAppearance? = spec.appearance == "dark" ? .forceDark : spec.appearance == "light" ? .forceLight : nil
        glass = LiquidGlassView(frame: .zero, cornerRadius: spec.radius, hasShadow: spec.shadow, hasBorder: spec.border, tintAlpha: spec.tintAlpha, forceAppearance: force, customTint: spec.tint.flatMap { NSColor(cgColor: $0) }, forceBlur: spec.forceBlur)
    }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
        glass.cornerRadius = spec.radius
        glass.hasShadow = spec.shadow
        glass.hasBorder = spec.border
        glass.tintAlpha = spec.tintAlpha
        glass.customTint = spec.tint.flatMap { NSColor(cgColor: $0) }
        if !themed {
            themed = true
            glass.updateLocalizationAndTheme(theme: theme)
        }
        let frame = CGRect(origin: .zero, size: size)
        guard let transition, glass.frame != frame else {
            glass.frame = frame
            glass.updateLayout(size: size, transition: .immediate)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = transition.duration
            context.timingFunction = transition.timingFunction
            context.allowsImplicitAnimation = true
            glass.frame = frame
            glass.updateLayout(size: size, transition: .immediate)
        }
    }
}

private func loadRecoveryDocument() -> Document? {
    let packageName = "CrashRecoveryUI_CrashRecoveryUI"
    for bundle in [Bundle.main, Bundle(for: CrashRecoveryView.self)] {
        if let packageURL = bundle.url(forResource: packageName, withExtension: "bundle"),
           let package = Bundle(url: packageURL),
           let resource = package.url(forResource: "recovery.window", withExtension: "loomb", subdirectory: "Loom"),
           let data = try? Data(contentsOf: resource),
           let document = try? Document(data: data) {
            return document
        }
    }
    return nil
}

private func hexString(_ color: NSColor, alpha: CGFloat) -> String {
    let rgb = color.usingColorSpace(.sRGB) ?? color
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    rgb.getRed(&red, green: &green, blue: &blue, alpha: nil)
    func component(_ value: CGFloat) -> Int {
        return Int((max(0, min(1, value)) * 255).rounded())
    }
    return String(format: "#%02x%02x%02x%02x", component(red), component(green), component(blue), component(alpha))
}

final class CrashRecoveryView {
    static let width: CGFloat = 420
    static let iconSize: CGFloat = 84

    var primary: (() -> Void)?
    var secondary: (() -> Void)?
    var website: (() -> Void)?
    var reset: (() -> Void)?
    var confirmCancel: (() -> Void)?
    var confirmReset: (() -> Void)?

    let loomView: LoomView
    private var content: CrashRecoveryContent?
    private var confirming = false
    private var shownKey: String?
    private let images: CrashRecoveryImages
    private let fallbackHeight: CGFloat

    init?(palette: ColorPalette, strings: CrashRecoveryStrings) {
        guard let document = loadRecoveryDocument() else {
            return nil
        }
        let images = CrashRecoveryImages(palette: palette)
        self.images = images

        var theme = palette.isDark ? LoomTheme.dark : LoomTheme.light
        var colors = theme.colors
        colors["text"] = palette.text.cgColor
        colors["secondary"] = palette.grayText.cgColor
        colors["accent"] = palette.accent.cgColor
        colors["accentText"] = (palette.accent.lightness > 0.8 ? NSColor.black : NSColor.white).cgColor
        colors["red"] = palette.redUI.cgColor
        theme.colors = colors
        theme.imageScale = System.backingScale
        theme.images = { images.image($0) }

        var context = LoomUIContext(theme: theme, localize: { $0 })
        let installedTheme = presentation
        context.makeGlass = { CrashRecoveryGlass($0, theme: installedTheme) }

        let glow: [Value]
        if #available(macOS 10.14, *) {
            let alpha: CGFloat = palette.isDark ? 0.32 : 0.2
            glow = [.string(hexString(palette.accent, alpha: alpha)), .string(hexString(palette.accent, alpha: 0))]
        } else {
            glow = [.string("#00000000"), .string("#00000000")]
        }

        self.fallbackHeight = 400

        let loom = LoomView(document: document, context: context, initialState: [
            "glow": .list(glow),
            "appearance": .string(palette.isDark ? "dark" : "light"),
            "icon": .string(CrashRecoveryImages.iconName),
            "title": .string(strings.title),
            "message": .string(strings.message),
            "continueTitle": .string(strings.continueTitle),
            "websiteTitle": .string(strings.websiteTitle),
            "resetTitle": .string(strings.resetTitle),
            "confirmTitle": .string(strings.confirmTitle),
            "confirmText": .string(strings.confirmText),
            "confirmCancel": .string(strings.confirmCancel),
            "confirmReset": .string(strings.confirmReset)
        ], frame: NSMakeRect(0, 0, CrashRecoveryView.width, 400), trust: .app, startsSources: false, rendersInitially: false)
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.autoresizingMask = [.width, .height]
        self.loomView = loom

        loom.onEmit = { [weak self] name, _ in
            self?.handle(name)
        }
    }

    var requiredHeight: CGFloat {
        loomView.updateNow()
        guard let stack = loomView.element(id: "content") else {
            return fallbackHeight
        }
        return ceil(stack.frame.height)
    }

    func update(content: CrashRecoveryContent, animated: Bool) {
        let previous = self.content
        self.content = content

        let symbolName = content.symbol.imageName.flatMap { images.image($0) != nil ? $0 : nil } ?? ""
        let key = "\(content.symbol)|\(content.title)"
        let progress: Value = content.progress.map { Value.double(Double($0)) } ?? Value.null
        let card = Value.record([
            "key": .string(key),
            "symbol": .string(symbolName),
            "spinning": .bool(content.symbol == .activity),
            "title": .string(content.title),
            "detail": .string(content.detail),
            "progress": progress
        ])

        let runtime = loomView.runtime
        if animated {
            let cardChanged = shownKey != key
            let progressMoved = previous?.progress != nil && content.progress != nil && previous?.progress != content.progress
            if cardChanged || progressMoved {
                runtime.animateNextFlush(0.2)
            }
        }
        shownKey = key
        runtime.set("card", card)
        runtime.set("primaryTitle", .string(content.primaryTitle))
        runtime.set("primaryEnabled", .bool(content.primaryEnabled))
        runtime.set("secondaryEnabled", .bool(content.secondaryEnabled))
        runtime.set("showsWebsite", .bool(content.showsWebsite))
        runtime.set("showsReset", .bool(content.showsReset))
        loomView.updateNow()
    }

    func setConfirming(_ confirming: Bool, animated: Bool) {
        guard self.confirming != confirming else {
            return
        }
        self.confirming = confirming
        if animated {
            loomView.runtime.animateNextFlush(0.2)
        }
        loomView.runtime.set("confirming", .bool(confirming))
        loomView.updateNow()
    }

    private func handle(_ name: String) {
        switch name {
        case "primary":
            primary?()
        case "secondary":
            secondary?()
        case "website":
            website?()
        case "reset":
            reset?()
        case "confirmCancel":
            confirmCancel?()
        case "confirmReset":
            confirmReset?()
        default:
            break
        }
    }
}
