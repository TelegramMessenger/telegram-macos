import Cocoa
import TGUIKit
import TelegramTheme
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme

public struct LoomScreenArguments {
    public let account: AnyObject?
    public let state: [String: Value]
    public let native: [String: Any]

    public init(account: AnyObject? = nil, state: [String: Value] = [:], native: [String: Any] = [:]) {
        self.account = account
        self.state = state
        self.native = native
    }

    public var context: (any AccountContextProtocol)? {
        account as? any AccountContextProtocol
    }

    public func native<T>(_ key: String, as type: T.Type = T.self) -> T? {
        native[key] as? T
    }
}

public struct LoomScreenConfiguration {
    public var environment: LoomUIEnvironment?
    public var account: AnyObject?
    public var title: String?
    public var state: [String: Value]
    public var libraries: LoomLibraries?
    public var media: LoomNativeControlFactory?
    public var mediaMeasure: LoomNativeControlMeasure?
    public var layers: LoomHostedLayerFactory?
    public var images: LoomImageSource?
    public var hostTextRegistry: LoomHostText?
    public var modal: ((LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController)?
    public var presentation: TelegramPresentationTheme?
    public var meta: [String: Value]
    public var onResult: ((Value) -> Void)?
    public var onClose: (() -> Void)?
    public var configure: ((ViewController) -> Void)?

    public init(
        environment: LoomUIEnvironment? = nil,
        account: AnyObject? = nil,
        title: String? = nil,
        state: [String: Value] = [:],
        libraries: LoomLibraries? = nil,
        media: LoomNativeControlFactory? = nil,
        mediaMeasure: LoomNativeControlMeasure? = nil,
        layers: LoomHostedLayerFactory? = nil,
        images: LoomImageSource? = nil,
        hostTextRegistry: LoomHostText? = nil,
        modal: ((LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController)? = nil,
        presentation: TelegramPresentationTheme? = nil,
        meta: [String: Value] = [:],
        onResult: ((Value) -> Void)? = nil,
        onClose: (() -> Void)? = nil,
        configure: ((ViewController) -> Void)? = nil
    ) {
        self.environment = environment
        self.account = account
        self.title = title
        self.state = state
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
    let configureEnvironment: ((LoomUIEnvironment) -> LoomUIEnvironment)?
    public let requiresAccount: Bool
    public let makeLibraries: ((AnyObject?, LoomScreenArguments) -> LoomLibraries?)?
    public let makeConfiguration: ((LoomUIEnvironment, AnyObject?, LoomScreenArguments) -> LoomScreenConfiguration?)?
}

public enum LoomScreenRegistry {
    private static var entries: [String: LoomScreenEntry] = [:]

    public static func register(_ id: String, bundle: Bundle, access: LoomAccess = .app, configureEnvironment: ((LoomUIEnvironment) -> LoomUIEnvironment)? = nil, makeLibraries: ((any AccountContextProtocol, LoomScreenArguments) -> LoomLibraries?)? = nil) {
        register(id, source: .bundled(id: id, bundle: bundle), access: access, configureEnvironment: configureEnvironment, makeLibraries: makeLibraries)
    }

    public static func register(_ id: String, source: LoomScreenSource, access: LoomAccess = .app, configureEnvironment: ((LoomUIEnvironment) -> LoomUIEnvironment)? = nil, makeLibraries: ((any AccountContextProtocol, LoomScreenArguments) -> LoomLibraries?)? = nil) {
        assert(Thread.isMainThread)
        let build: ((AnyObject?, LoomScreenArguments) -> LoomLibraries?)? = makeLibraries.map { make in
            { account, arguments in
                guard let context = account as? any AccountContextProtocol else { return nil }
                return make(context, arguments)
            }
        }
        entries[id] = LoomScreenEntry(
            id: id,
            source: source,
            access: access,
            configureEnvironment: configureEnvironment,
            requiresAccount: makeLibraries != nil,
            makeLibraries: build,
            makeConfiguration: nil
        )
    }

    public static func registerAccountless(_ id: String, bundle: Bundle, access: LoomAccess = .app, makeLibraries: @escaping (LoomScreenArguments) -> LoomLibraries?) {
        registerAccountless(id, source: .bundled(id: id, bundle: bundle), access: access, makeLibraries: makeLibraries)
    }

    public static func registerAccountless(_ id: String, source: LoomScreenSource, access: LoomAccess = .app, makeLibraries: @escaping (LoomScreenArguments) -> LoomLibraries?) {
        assert(Thread.isMainThread)
        entries[id] = LoomScreenEntry(
            id: id,
            source: source,
            access: access,
            configureEnvironment: nil,
            requiresAccount: false,
            makeLibraries: { _, arguments in makeLibraries(arguments) },
            makeConfiguration: nil
        )
    }

    public static func registerScreen(_ id: String, bundle: Bundle, access: LoomAccess = .app, requiresAccount: Bool = false, make: @escaping (LoomUIEnvironment, LoomScreenArguments) -> LoomScreenConfiguration?) {
        registerScreen(id, source: .bundled(id: id, bundle: bundle), access: access, requiresAccount: requiresAccount, make: make)
    }

    public static func registerScreen(_ id: String, source: LoomScreenSource, access: LoomAccess = .app, requiresAccount: Bool = false, make: @escaping (LoomUIEnvironment, LoomScreenArguments) -> LoomScreenConfiguration?) {
        assert(Thread.isMainThread)
        entries[id] = LoomScreenEntry(
            id: id,
            source: source,
            access: access,
            configureEnvironment: nil,
            requiresAccount: requiresAccount,
            makeLibraries: nil,
            makeConfiguration: { environment, _, arguments in make(environment, arguments) }
        )
    }

    public static func unregister(_ id: String) {
        entries[id] = nil
    }

    public static func entry(_ id: String) -> LoomScreenEntry? {
        entries[id]
    }

    public static func entry(_ id: String, trust: LoomTrust) -> LoomScreenEntry? {
        guard let entry = entries[id], trust.allows(entry.access) else { return nil }
        return entry
    }

    public static var ids: [String] {
        entries.keys.sorted()
    }
}

public extension LoomScreens {
    static func controller(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> ViewController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        return controller(id, environment: environment, account: context, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose)
    }

    static func controller(_ id: String, environment: LoomUIEnvironment, account: AnyObject? = nil, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> ViewController? {
        guard let entry = LoomScreenRegistry.entry(id, trust: trust) else { return nil }
        let environment = entry.configureEnvironment?(environment) ?? environment
        let arguments = LoomScreenArguments(account: account, state: state, native: native)
        if let makeConfiguration = entry.makeConfiguration {
            if entry.requiresAccount, !(account is any AccountContextProtocol) {
                return nil
            }
            guard let config = makeConfiguration(environment, account, arguments) else {
                return nil
            }
            let resolvedState = config.state.merging(state) { _, caller in caller }
            let mergedOnResult: ((Value) -> Void)?
            if let configResult = config.onResult, let callerResult = onResult {
                mergedOnResult = { value in
                    configResult(value)
                    callerResult(value)
                }
            } else {
                mergedOnResult = onResult ?? config.onResult
            }
            let mergedOnClose: (() -> Void)?
            if let configClose = config.onClose, let callerClose = onClose {
                mergedOnClose = {
                    configClose()
                    callerClose()
                }
            } else {
                mergedOnClose = onClose ?? config.onClose
            }
            let result = make(
                entry.source,
                environment: config.environment ?? environment,
                account: account ?? config.account,
                title: config.title,
                state: resolvedState,
                libraries: config.libraries,
                media: config.media,
                mediaMeasure: config.mediaMeasure,
                layers: config.layers,
                images: config.images,
                hostTextRegistry: config.hostTextRegistry,
                modal: config.modal,
                presentation: config.presentation ?? native["presentation"] as? TelegramPresentationTheme,
                meta: config.meta,
                onResult: mergedOnResult,
                onClose: mergedOnClose
            )
            if let result {
                config.configure?(result)
            }
            return result
        }
        let libraries = entry.makeLibraries?(account, arguments)
        return make(entry.source, environment: environment, account: account, state: state, libraries: libraries, presentation: native["presentation"] as? TelegramPresentationTheme, onResult: onResult, onClose: onClose)
    }

    static func modal(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> ModalViewController? {
        controller(id, context: context, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) as? ModalViewController
    }

    static func modal(_ id: String, environment: LoomUIEnvironment, account: AnyObject? = nil, state: [String: Value] = [:], native: [String: Any] = [:], trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> ModalViewController? {
        controller(id, environment: environment, account: account, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) as? ModalViewController
    }

    @discardableResult
    static func open(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], presentation: LoomScreenPresentation = .automatic, trust: LoomTrust = .app, navigation: NavigationViewController? = nil, onResult: ((Value) -> Void)? = nil) -> ViewController? {
        guard let controller = controller(id, context: context, state: state, native: native, trust: trust, onResult: onResult) else { return nil }
        return present(controller, presentation: presentation, push: { (navigation ?? context.bindings.rootNavigation()).push($0) }, show: { showModal(with: $0, for: context.window) })
    }

    static func present(_ controller: ViewController, presentation: LoomScreenPresentation, push: (ViewController) -> Void, show: (ModalViewController) -> Void) -> ViewController? {
        if let modal = controller as? ModalViewController {
            guard presentation != .push else { return nil }
            show(modal)
            return modal
        }
        guard presentation != .modal else { return nil }
        push(controller)
        return controller
    }
}
