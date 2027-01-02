import Foundation
import LoomCore
import LoomUI
import Loom3D
import LoomCompilerXPC
#if canImport(AppKit) && !LOOM_PORTABLE
import Loom2D
#endif

public enum LoomWidgetRequestFailure: String, Error {
    case notAllowed
    case busy
    case tooLarge
    case timeout
    case failed
}

public final class LoomWidgetSession {
    public typealias Request = (String, @escaping (Result<String?, LoomWidgetRequestFailure>) -> Void) -> Void

    public static let askInterval: TimeInterval = 3
    public static let maximumAskBytes = 60
    public static let maximumRequestBytes = 64
    public static let maximumResponseBytes = 1024
    public static let maximumHeight: CGFloat = 16_384
    public static let minimumHeight: CGFloat = 32
    public static let responseSlot = "response"
    public static let responseErrorSlot = "responseError"

    public static var allowedViews: [String] { LoomSandboxViews.allowedViews(.widget) }

    public let document: Document
    private var pendingState: [String: Value]
    private let theme: LoomTheme
    private let locale: String
    private let canRequest: Bool
    private let ask: (String) -> Void
    private let request: Request
    private let now: () -> TimeInterval

    private var lastAsk: TimeInterval = -.infinity
    private var requesting = false
    private var page: LoomApplicationPage?
    public var view: (any LoomPageView)? { page?.platformView }

    public init(document: Document, state: [String: Value], theme: LoomTheme, locale: String, canRequest: Bool,
                ask: @escaping (String) -> Void, request: @escaping Request,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.document = document
        self.pendingState = state
        self.theme = theme
        self.locale = locale
        self.canRequest = canRequest
        self.ask = ask
        self.request = request
        self.now = now
    }

    public func makeView(width: CGFloat) -> any LoomPageView {
        if let view { return view }
        let slots = Set(document.state.map(\.name))
        let initialState = pendingState.filter { slots.contains($0.key) }
        let page = Self.makePage(document: document, state: initialState, theme: theme, locale: locale,
                                 frame: NSRect(x: 0, y: 0, width: width, height: Self.minimumHeight))
        page.onEvent = { [weak self] in self?.handle($0, $1) }
        self.page = page
        pendingState = [:]
        return page.platformView
    }

    public static func makePage(document: Document, state: [String: Value], theme: LoomTheme, locale: String, frame: NSRect) -> LoomApplicationPage {
        let page = LoomApplicationPage(id: "widget", document: document, context: context(theme, locale), initialState: state, frame: frame, trust: .untrusted)
        page.platformView.routesKeys = true
        page.platformView.setPlaybackActive(false)
        page.platformView.updateNow()
        return page
    }

    static func context(_ theme: LoomTheme, _ locale: String) -> LoomUIContext {
        #if canImport(AppKit) && !LOOM_PORTABLE
        Loom2D.install()
        Loom3D.install()
        #endif
        var colors = theme
        colors.images = nil
        colors.symbolsOnly = true
        var ui = LoomUIContext(theme: colors, localize: { $0 })
        ui.locale = Locale(identifier: locale)
        ui.libraries = LoomWidgetProfile.libraries
        ui.pageRules = "widget"
        ui.usesFrameTimers = true
        ui.maximumElements = LoomWidgetProfile.maximumElements
        ui.virtualizesLists = false
        LoomSandboxNatives.installed.apply(to: &ui)
        return ui
    }

    func handle(_ name: String, _ args: [Value]) {
        guard args.count == 1, let text = args[0].asString else { return }
        switch name {
        case "ask":
            performAsk(text)
        case "request":
            performRequest(text)
        default:
            break
        }
    }

    private func performAsk(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= LoomWidgetSession.maximumAskBytes, !trimmed.hasPrefix("/") else { return }
        guard view?.isHandlingDirectInput == true else { return }
        let time = now()
        guard time - lastAsk >= LoomWidgetSession.askInterval else { return }
        lastAsk = time
        ask(trimmed)
    }

    private func performRequest(_ data: String) {
        guard canRequest else {
            deliver(.failure(.notAllowed))
            return
        }
        guard !data.isEmpty, data.utf8.count <= LoomWidgetSession.maximumRequestBytes else {
            deliver(.failure(.tooLarge))
            return
        }
        guard !requesting else {
            deliver(.failure(.busy))
            return
        }
        requesting = true
        request(data) { [weak self] result in
            let finish = {
                guard let self else { return }
                self.requesting = false
                self.deliver(result)
            }
            if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
        }
    }

    private func deliver(_ result: Result<String?, LoomWidgetRequestFailure>) {
        guard let view else { return }
        switch result {
        case let .success(answer):
            let text = answer.map { String(decoding: Array($0.utf8.prefix(LoomWidgetSession.maximumResponseBytes)), as: UTF8.self) } ?? ""
            view.set(LoomWidgetSession.responseErrorSlot, .null)
            view.set(LoomWidgetSession.responseSlot, .string(text))
        case let .failure(failure):
            view.set(LoomWidgetSession.responseErrorSlot, .string(failure.rawValue))
        }
        view.updateNow()
    }

    public func height(for width: CGFloat, fixed: CGFloat) -> CGFloat {
        if fixed > 0 { return min(max(fixed, LoomWidgetSession.minimumHeight), LoomWidgetSession.maximumHeight) }
        let view = makeView(width: width)
        let size = view.measurePage(in: CGSize(width: width, height: .infinity))
        guard size.height.isFinite else { return LoomWidgetSession.maximumHeight }
        return min(max(ceil(size.height), LoomWidgetSession.minimumHeight), LoomWidgetSession.maximumHeight)
    }
}
