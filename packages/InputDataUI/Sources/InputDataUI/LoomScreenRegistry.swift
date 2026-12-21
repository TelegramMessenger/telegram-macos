import Foundation
import LoomAppKit; import FoundationUtils; import Colors
import TelegramTheme
import LoomCore
import LoomUI
import TelegramCore
import TelegramContext

public struct LoomScreenArguments {
    public let account: AnyObject?
    public let state: [String: Value], native: [String: Any]

    public init(account: AnyObject? = nil, state: [String: Value] = [:], native: [String: Any] = [:]) {
        self.account = account
        self.state = state
        self.native = native
    }

    public var context: (any AccountContextProtocol)? { account as? any AccountContextProtocol }
    public func native<T>(_ key: String, as _: T.Type = T.self) -> T? { native[key] as? T }
}

public struct LoomScreenConfiguration {
    public var environment: LoomUIEnvironment?
    public var account: AnyObject?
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
    public var modal: ((LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal)?
    public var presentation: TelegramPresentationTheme?
    public var meta: [String: Value]
    public var onResult: ((Value) -> Void)?
    public var onClose: (() -> Void)?
    public var configure: ((LoomPresentable) -> Void)?
    public var configureView: ((LoomView) -> Void)?

    public init(environment: LoomUIEnvironment? = nil, account: AnyObject? = nil, title: String? = nil, buttonTitle: String? = nil, state: [String: Value] = [:], stickers: [TelegramMediaFile] = [], libraries: LoomLibraries? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, images: LoomImageSource? = nil, hostTextRegistry: LoomHostText? = nil, modal: ((LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal)? = nil, presentation: TelegramPresentationTheme? = nil, meta: [String: Value] = [:], onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil, configure: ((LoomPresentable) -> Void)? = nil, configureView: ((LoomView) -> Void)? = nil) {
        self.environment = environment
        self.account = account
        self.title = title
        self.buttonTitle = buttonTitle
        self.state = state
        self.stickers = stickers
        self.libraries = libraries
        self.media = media
        self.mediaMeasure = mediaMeasure
        self.layers = layers
        self.images = images
        self.hostTextRegistry = hostTextRegistry
        self.modal = modal
        self.presentation = presentation
        self.meta = meta
        self.onResult = onResult
        self.onClose = onClose
        self.configure = configure
        self.configureView = configureView
    }
}

public enum LoomScreenPresentation: String {
    case automatic
    case push
    case modal
}

public struct LoomScreenEntry {
    public let id: String
    public let source: LoomScreenSource
    public let access: LoomAccess
    public let requiresAccount: Bool
    public let makeLibraries: ((any AccountContextProtocol, LoomScreenArguments) -> LoomLibraries?)?
    public let makeConfiguration: ((LoomUIEnvironment, AnyObject?, LoomScreenArguments) -> LoomScreenConfiguration?)?
    public var isDownloaded = false
}

public enum LoomScreenRegistry {
    private static var entries: [String: LoomScreenEntry] = [:]

    public static func register(_ id: String, bundle: Bundle, access: LoomAccess = .app, makeLibraries: ((any AccountContextProtocol, LoomScreenArguments) -> LoomLibraries?)? = nil) {
        register(id, source: .bundled(id: id, bundle: bundle), access: access, makeLibraries: makeLibraries)
    }

    public static func register(_ id: String, source: LoomScreenSource, access: LoomAccess = .app, makeLibraries: ((any AccountContextProtocol, LoomScreenArguments) -> LoomLibraries?)? = nil) {
        assert(Thread.isMainThread)
        entries[id] = LoomScreenEntry(id: id, source: source, access: access, requiresAccount: makeLibraries != nil, makeLibraries: makeLibraries, makeConfiguration: nil)
    }

    public static func registerScreen(_ id: String, bundle: Bundle, access: LoomAccess = .app, requiresAccount: Bool = false, make: @escaping (LoomUIEnvironment, LoomScreenArguments) -> LoomScreenConfiguration?) {
        registerScreen(id, source: .bundled(id: id, bundle: bundle), access: access, requiresAccount: requiresAccount, make: make)
    }

    public static func registerScreen(_ id: String, source: LoomScreenSource, access: LoomAccess = .app, requiresAccount: Bool = false, make: @escaping (LoomUIEnvironment, LoomScreenArguments) -> LoomScreenConfiguration?) {
        assert(Thread.isMainThread)
        entries[id] = LoomScreenEntry(id: id, source: source, access: access, requiresAccount: requiresAccount, makeLibraries: nil, makeConfiguration: { environment, _, arguments in make(environment, arguments) })
    }

    public static func unregister(_ id: String) { entries[id] = nil }
    public static func entry(_ id: String) -> LoomScreenEntry? { entries[id] ?? LoomDownloadedScreens.addedEntry(id) }
    public static func entry(_ id: String, trust: LoomTrust) -> LoomScreenEntry? { entry(id).flatMap { trust.allows($0.access) ? $0 : nil } }
}

public extension LoomScreens {
    static func configuration(_ id: String, account: AnyObject?, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app) -> LoomScreenConfiguration? {
        guard let entry = LoomScreenRegistry.entry(id, trust: trust), let make = entry.makeConfiguration,
              let base = (account as? LoomUIContextProviding)?.loomUI,
              !entry.requiresAccount || account is any AccountContextProtocol else { return nil }
        return make(base, account, LoomScreenArguments(account: account, state: state, native: native))
    }

    static func childDocument(_ id: String, account: AnyObject?, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app) -> LoomChildDocument? {
        guard let entry = LoomScreenRegistry.entry(id, trust: trust), let document = try? entry.source.bundledDocument(),
              let provider = account as? LoomUIContextProviding,
              let config = configuration(id, account: account, state: state, native: native, trust: trust) else { return nil }
        var context = (config.environment ?? provider.loomUI).context
        if let libraries = config.libraries { context.libraries = context.libraries.merged(with: libraries) }
        return LoomChildDocument(document: document, trust: trust, context: context, images: config.images ?? provider.loomImages, media: Self.media(config.media, fallback: provider.loomMedia), layers: config.layers, initialState: config.state.merging(state) { _, caller in caller }, configure: config.configureView)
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
        guard let entry = LoomScreenRegistry.entry(id, trust: trust) else { return nil }
        if entry.isDownloaded, LoomDownloadedScreens.refusal(id, source: entry.source, libraries: { environment.context.libraries }) != nil { return nil }
        let arguments = LoomScreenArguments(account: account, state: state, native: native)
        if let makeConfiguration = entry.makeConfiguration {
            guard !entry.requiresAccount || account is any AccountContextProtocol,
                  let config = makeConfiguration(environment, account, arguments) else { return nil }
            let (resultHandler, closeHandler) = (config.onResult, config.onClose)
            let result = make(entry.source, environment: config.environment ?? environment, account: account ?? config.account, title: config.title, buttonTitle: config.buttonTitle, state: config.state.merging(state) { _, caller in caller }, stickers: config.stickers, libraries: config.libraries, media: config.media, mediaMeasure: config.mediaMeasure, layers: config.layers, images: config.images, hostTextRegistry: config.hostTextRegistry, modal: config.modal, buttonTheme: config.buttonTheme, presentation: config.presentation ?? native["presentation"] as? TelegramPresentationTheme, meta: config.meta,
                              onResult: onResult.map { caller in { resultHandler?($0); caller($0) } } ?? resultHandler,
                              onClose: onClose.map { caller in { closeHandler?(); caller() } } ?? closeHandler)
            if let result { config.configure?(result) }
            return result
        }
        let libraries = (account as? any AccountContextProtocol).flatMap { entry.makeLibraries?($0, arguments) }
        return make(entry.source, environment: environment, account: account, state: state, libraries: libraries, presentation: native["presentation"] as? TelegramPresentationTheme, onResult: onResult, onClose: onClose)
    }

    static func modal(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> LoomScreenModal? {
        controller(id, context: context, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) as? LoomScreenModal
    }

    static func modal(_ id: String, environment: LoomUIEnvironment, account: AnyObject? = nil, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> LoomScreenModal? {
        controller(id, environment: environment, account: account, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) as? LoomScreenModal
    }

    @discardableResult
    static func open(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], presentation: LoomScreenPresentation = .automatic, trust: LoomTrust = .app, navigation: LoomNavigationHost? = nil, onResult: ((Value) -> Void)? = nil) -> LoomPresentable? {
        guard let controller = controller(id, context: context, state: state, native: native, trust: trust, onResult: onResult) else { return nil }
        if presentation == .automatic, navigation == nil || navigation?.chromePlacement != nil, !(controller is ModalPresentable), let host = controller as? LoomScreenHost,
           LoomSkinHost.present(id, controller: host, in: context.window) { return controller }
        return present(controller, presentation: presentation, push: { open($0, in: navigation ?? context.bindings.rootNavigation()) }, show: { LoomScreens.present($0, for: context.window) })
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
