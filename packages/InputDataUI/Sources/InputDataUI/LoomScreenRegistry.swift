import AppAnalytics
import Foundation
import PlatformServices; import Colors
import TelegramTheme
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramContext

public extension Value {
    var fileURL: URL? {
        guard let value = asString, let url = URL(string: value), url.isFileURL else { return nil }
        return url
    }
}

public struct LoomScreenArguments {
    public let environment: LoomUIEnvironment?, account: AnyObject?
    public let state: [String: Value], native: [String: Any]
    public internal(set) var id = ""

    public init(environment: LoomUIEnvironment? = nil, account: AnyObject? = nil, state: [String: Value] = [:], native: [String: Any] = [:]) {
        (self.environment, self.account, self.state, self.native) = (environment, account, state, native)
    }

    public var context: (any AccountContextProtocol)? { account as? any AccountContextProtocol }
    public func native<T>(_ key: String, as _: T.Type = T.self) -> T? { native[key] as? T }
    public func peer(_ slot: String = "peerId") -> EnginePeer.Id? { native(slot) ?? state[slot].flatMap(EnginePeer.Id.init(loomArgument:)) }
}

public struct LoomScreenSlot { public let name, label: String, width, radius: CGFloat, isDark, isSelectable, isLimited, isAnimated: Bool }

public final class LoomScreenView: LoomSlotView {
    private let changed: ((LoomScreenSlot) -> Void)?

    public init?(_ view: PlatformHost, changed: ((LoomScreenSlot) -> Void)? = nil) {
        guard let host = view as? LoomHost else { return nil }
        self.changed = changed
        super.init(host)
    }

    public override func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        changed?(LoomScreenSlot(name: slot.image, label: slot.accessibilityLabel, width: slot.frame.width, radius: slot.cornerRadius, isDark: theme.isDark, isSelectable: slot.isSelectable, isLimited: slot.hasHeightLimit, isAnimated: animated))
    }
}

public struct LoomScreenConfiguration {
    public var views: ((_ name: String, _ label: String, _ changed: @escaping (Value) -> Void) -> LoomScreenView?)? {
        didSet { media = views.map { views in { views($0.style.image, $0.style.accessibilityLabel, $1) } } }
    }
    public var environment: LoomUIEnvironment?, account: AnyObject?
    public var title: String?, buttonTitle: String?
    public var buttonTheme: (() -> ModalTheme)?
    public var state: [String: Value]
    public var stickers: [TelegramMediaFile]
    public var libraries: LoomLibraries?
    public var media: LoomNativeControlFactory?
    public var mediaMeasure: LoomNativeControlMeasure?
    public var layers: LoomHostedLayerFactory?
    public var images: LoomImageSource?
    public var hostTextRegistry: LoomHostText?
    public var presentation: TelegramPresentationTheme?
    public var meta: [String: Value]
    public var onResult: ((Value) -> Void)?
    public var onClose: (() -> Void)?
    public var configure: ((LoomPresentable) -> Void)?
    public var configureView: ((LoomView) -> Void)?
    public internal(set) var hosts: [LoomScreenLibrary] = []

    public init(environment: LoomUIEnvironment? = nil, title: String? = nil, state: [String: Value] = [:], stickers: [TelegramMediaFile] = [], libraries: LoomLibraries? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, images: LoomImageSource? = nil, hostTextRegistry: LoomHostText? = nil, meta: [String: Value] = [:], onClose: (() -> Void)? = nil, configure: ((LoomPresentable) -> Void)? = nil) {
        (self.environment, self.title) = (environment, title)
        (self.state, self.stickers, self.libraries) = (state, stickers, libraries)
        (self.media, self.mediaMeasure) = (media, mediaMeasure)
        (self.layers, self.images, self.hostTextRegistry) = (layers, images, hostTextRegistry)
        (self.meta, self.onClose, self.configure) = (meta, onClose, configure)
    }
}

public enum LoomScreenPresentation: String {
    case automatic, push, modal
}

public struct LoomScreenEntry {
    public let source: LoomScreenSource
    public let header: LoomScreenHeader
    public var access = LoomAccess.app
    public var isDownloaded = false

    func configuration(_ arguments: LoomScreenArguments) -> LoomScreenConfiguration? {
        (try? source.bundledDocument()).flatMap { LoomScreenConfiguration(header, $0, arguments) }
    }
}

public enum LoomScreenRegistry {
    public static func bundledSource(_ id: String) -> LoomScreenSource? { LoomScreenIndex.bundledEntry(id)?.source }
    public static func entry(_ id: String) -> LoomScreenEntry? { LoomScreenIndex.entry(id) ?? LoomDownloadedScreens.addedEntry(id) }
    public static func entry(_ id: String, trust: LoomTrust) -> LoomScreenEntry? { entry(id).flatMap { trust.allows($0.access) ? $0 : nil } }
}

public extension LoomScreens {
    static func configuration(_ id: String, account: AnyObject?, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app) -> LoomScreenConfiguration? {
        guard let entry = LoomScreenRegistry.entry(id, trust: trust), let base = (account as? LoomUIContextProviding)?.loomUI else { return nil }
        return entry.configuration(LoomScreenArguments(environment: base, account: account, state: state, native: native))
    }

    static func childDocument(_ id: String, account: AnyObject?, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app) -> LoomChildDocument? {
        guard let entry = LoomScreenRegistry.entry(id, trust: trust), let document = try? entry.source.bundledDocument(),
              let provider = account as? LoomUIContextProviding,
              let config = configuration(id, account: account, state: state, native: native, trust: trust) else { return nil }
        var context = (config.environment ?? provider.loomUI).context
        if let libraries = config.libraries { context.libraries = context.libraries.merged(with: libraries) }
        return LoomChildDocument(document: document, trust: trust, context: context, images: config.images ?? provider.loomImages, media: Self.media(config.media, fallback: provider.loomMedia), layers: config.layers, initialState: config.state, configure: config.configureView)
    }

    static func controller(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> LoomPresentable? {
        (context as? LoomUIContextProviding).flatMap { controller(id, environment: $0.loomUI, account: context, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) }
    }

    static func controller(_ id: String, environment: LoomUIEnvironment, account: AnyObject? = nil, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> LoomPresentable? {
        let result = registeredController(id, environment: environment, account: account, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose)
        #if DEBUG
        if let screen = (result as? LoomScreenModal)?.screen ?? result as? LoomScreenController {
            screen.liveReopen?.make = { [weak account] carried in
                controller(id, environment: environment, account: account, state: state.merging(carried) { $1 }, native: native, trust: trust, onResult: onResult, onClose: onClose)
            }
        }
        #endif
        return result
    }

    private static func registeredController(_ id: String, environment: LoomUIEnvironment, account: AnyObject?, state: [String: Value], native: [String: Any], trust: LoomTrust, onResult: ((Value) -> Void)?, onClose: (() -> Void)?) -> LoomPresentable? {
        guard let entry = LoomScreenRegistry.entry(id, trust: trust) else {
            LoomScreenConfiguration.missingScreen(id)
            return nil
        }
        if entry.isDownloaded, LoomDownloadedScreens.refusal(id, source: entry.source, libraries: { environment.context.libraries }) != nil { return nil }
        guard let config = entry.configuration(LoomScreenArguments(environment: environment, account: account, state: state, native: native)) else { return nil }
        let hosts = config.hosts, resultHandlers = [config.onResult, onResult].compactMap { $0 }, closeHandlers = [config.onClose, onClose].compactMap { $0 }
        let result = make(entry.source, environment: config.environment ?? environment, account: account ?? config.account, title: config.title, buttonTitle: config.buttonTitle, state: config.state, stickers: config.stickers, libraries: config.libraries, media: config.media, mediaMeasure: config.mediaMeasure, layers: config.layers, images: config.images, hostTextRegistry: config.hostTextRegistry, buttonTheme: config.buttonTheme, presentation: config.presentation ?? native["presentation"] as? TelegramPresentationTheme, meta: config.meta,
                          onResult: hosts.isEmpty && resultHandlers.isEmpty ? nil : { value in hosts.forEach { $0.finish(value) }; resultHandlers.forEach { $0(value) } },
                          onClose: hosts.isEmpty && closeHandlers.isEmpty ? nil : { hosts.forEach { $0.close() }; closeHandlers.forEach { $0() } })
        guard let result else { return nil }
        if let screen = (result as? LoomScreenModal)?.screen ?? result as? LoomScreenController {
            screen.hosts = hosts
            if let analytics = analyticsContext(for: screen, account: account, inherited: native["analyticsContext"] as? AnalyticsContext) {
                screen.adoptAnalytics(analytics)
            }
            screen.sectionControllers = (screen.meta["sectionScreens"]?.asList ?? []).compactMap { section in
                guard case let .record(fields) = section, let id = fields["screen"]?.asString else { return nil }
                return controller(id, environment: environment, account: account, state: fields.reduce(into: [:]) { $0[$1.key] = $1.value }, native: ["analyticsContext": screen.analyticsContext as Any], trust: trust) as? LoomScreenHost
            }
            if let height = screen.meta["barHeight"]?.asDouble { screen.barHeight = CGFloat(height) }
            if let check = native["check"] as? (String) -> Signal<Never, String> { screen.checkSecret(check) }
            hosts.forEach { $0.attach(screen) }
        }
        config.configure?(result)
        return result
    }

    private static func analyticsContext(for screen: LoomScreenController, account: AnyObject?, inherited: AnalyticsContext?) -> AnalyticsContext? {
        guard let slot = screen.meta["analyticsPeer"]?.asString, let context = account as? any AccountContextProtocol, let peerId = screen.slotValue(slot).flatMap(EnginePeer.Id.init(loomArgument:)) else { return inherited }
        return Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    }

    static func modal(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> LoomScreenModal? {
        controller(id, context: context, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) as? LoomScreenModal
    }

    static func modal(_ id: String, environment: LoomUIEnvironment, account: AnyObject? = nil, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> LoomScreenModal? {
        controller(id, environment: environment, account: account, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) as? LoomScreenModal
    }

    @discardableResult
    static func open(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], presentation: LoomScreenPresentation = .automatic, trust: LoomTrust = .app, navigation: LoomNavigationHost? = nil, window: PlatformWindow? = nil, style: LoomModalStyle = .sheet, source: LoomModalSource = .automatic, onClose: (() -> Void)? = nil, onResult: ((Value) -> Void)? = nil) -> LoomPresentable? {
        guard let controller = controller(id, context: context, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) else { return nil }
        if presentation == .automatic, navigation == nil || navigation?.chromePlacement != nil, !(controller is ModalPresentable), let host = controller as? LoomScreenHost,
           LoomSkinHost.present(id, controller: host, in: context.window) { return controller }
        return present(controller, presentation: presentation, push: { open($0, in: navigation ?? context.bindings.rootNavigation()) }, show: { LoomScreens.present($0, for: window ?? context.window, style: style, source: source) })
    }

    static func open(_ controller: LoomScreenHost, in navigation: LoomNavigationHost, animated: Bool = true, style: ViewControllerStyle? = nil) {
        navigation.push(controller, animated, style: style)
    }

    static func present(_ controller: LoomPresentable, presentation: LoomScreenPresentation, push: (LoomScreenHost) -> Void, show: (ModalPresentable) -> Void) -> LoomPresentable? {
        if let modal = controller as? ModalPresentable {
            guard presentation != .push else { return nil }
            show(modal)
            return modal
        }
        guard presentation != .modal, let controller = controller as? LoomScreenHost else { return nil }
        push(controller)
        return controller
    }
}
