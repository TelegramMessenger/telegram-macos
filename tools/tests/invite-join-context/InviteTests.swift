import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest
import SwiftSignalKit

typealias PeerId = Int64
extension Int64 {
    func toInt64() -> Int64 { self }
}
final class Scope { var valid = true }
final class AnalyticsContext {
    let owner: Int
    let isExcluded: Bool
    let scope: Scope?
    init(_ owner: Int = 1, excluded: Bool = false, scope: Scope? = Scope()) { self.owner = owner; self.isExcluded = excluded; self.scope = excluded ? nil : scope }
    func restricting(peerId: PeerId) -> AnalyticsContext { AnalyticsContext(owner, excluded: isExcluded || peerId < 0, scope: scope) }
    func beginPresentation() -> AnalyticsPresentation { AnalyticsPresentation(self) }
__SIGNAL__
}
final class AnalyticsPresentation {
    let excluded: Bool
    var ended = false
    init(_ context: AnalyticsContext) { excluded = context.isExcluded || context.scope?.valid != true; if excluded { UI.exclusions += 1 } }
    func end() { guard !ended else { return }; ended = true; if excluded { UI.exclusions -= 1 } }
    deinit { end() }
}
final class Analytics {
    static let shared = Analytics()
    func unresolvedContext() -> AnalyticsContext { AnalyticsContext(excluded: true) }
    func captureContext(engine: Engine, peerId: PeerId, inherited: AnalyticsContext) -> AnalyticsContext {
        AnalyticsContext(engine.owner, excluded: inherited.isExcluded || peerId < 0, scope: inherited.owner == engine.owner ? inherited.scope : nil)
    }
}
protocol AccountContextProtocol: AnyObject { var engine: Engine { get }; var peerId: PeerId { get }; var window: Window { get } }
final class Context: AccountContextProtocol {
    let engine: Engine
    let peerId: PeerId = 1
    let window = Window()
    init(_ owner: Int = 1) { engine = Engine(owner) }
}
final class Window {}
final class Engine { let owner: Int; let peers = Peers(); init(_ owner: Int) { self.owner = owner } }
class Peer { let id: PeerId; init(_ id: PeerId) { self.id = id } }
struct EnginePeer { let peer: Peer; var id: PeerId { peer.id }; init(_ peer: Peer) { self.peer = peer }; func _asPeer() -> Peer { peer } }
enum JoinLinkError: Error { case generic, tooMuchJoined, tooMuchUsers, requestSent, flood }
struct JoinWebView { let botPeer: EnginePeer; let url: String?; let queryId: Int64; let peerId: PeerId? }
enum JoinLinkResult { case joined(EnginePeer?), webView(JoinWebView) }
final class Peers {
    var signal: Signal<JoinLinkResult, JoinLinkError> = .complete()
    var requests = 0
    func joinChatInteractively(with hash: String) -> Signal<JoinLinkResult, JoinLinkError> { requests += 1; UI.events.append("request"); UI.onRequest?(); return signal }
}
enum InactiveChannelsReason { case join, create, upgrade }
enum InactiveSource { case join, create, upgrade }
func showInactiveChannels(context: any AccountContextProtocol, source: InactiveSource) { UI.recovery.append(nil); UI.onRecovery?() }
func showInactiveChannels(context: any AccountContextProtocol, source: InactiveSource, analyticsContext: AnalyticsContext?) { UI.recovery.append(analyticsContext); UI.onRecovery?() }
func openJoinChatBotWebView(context: any AccountContextProtocol, botId: PeerId, url: String?, queryId: Int64, joinedPeerId: PeerId?) { UI.browser.append(nil); UI.browserPeers.append(joinedPeerId); UI.onBrowser?() }
func openJoinChatBotWebView(context: any AccountContextProtocol, botId: PeerId, url: String?, queryId: Int64, joinedPeerId: PeerId?, analyticsContext: AnalyticsContext?) { UI.browser.append(analyticsContext); UI.browserPeers.append(joinedPeerId); UI.events.append("browser"); UI.onBrowser?() }
func showModalProgress<T, E>(signal: Signal<T, E>, for window: Window) -> Signal<T, E> { UI.onProgress?(); return signal }
func showModalText(for window: Window, text: String) { UI.texts.append(text); UI.onFeedback?() }
func alert(for window: Window, info: String) { UI.alerts.append(info); UI.onFeedback?() }
struct AppAction<Input, Output> {
    let name: String
    init(_ name: String) { self.name = name }
}
extension AppAction where Input == (InactiveChannelsReason, AnalyticsContext?), Output == Void {
    static var featureShowInactiveChannels: Self { .init("feature.showInactiveChannels") }
}
extension AppAction where Input == (PeerId, String?, Int64, PeerId?, AnalyticsContext?), Output == Void {
    static var featureOpenJoinChatBotWebView: Self { .init("feature.openJoinChatBotWebView") }
}
enum AppActions {
    private static var handlers: [String: Any] = [:]
    static func register<Input, Output>(_ action: AppAction<Input, Output>, _ handler: @escaping (any AccountContextProtocol, Input) -> Output) {
        handlers[action.name] = handler
    }
    @discardableResult
    static func perform<Input, Output>(_ action: AppAction<Input, Output>, _ context: any AccountContextProtocol, _ input: Input) -> Output? {
        guard let handler = handlers[action.name] as? (any AccountContextProtocol, Input) -> Output else { return nil }
        return handler(context, input)
    }
}
enum FeatureNavigationAppActions {
__JOIN_HOOK__
__RECOVERY_HOOK__
}
func installHooks() {
__JOIN_INSTALL__
__RECOVERY_INSTALL__
}
__ACTION__
__PREVIEW__
__REQUEST__
__REQUEST_PRESENTATION__

final class PreviewDialog {
    let runtime: LoomRuntime
    let analyticsContext: AnalyticsContext
    private(set) var closes = 0

    init(context: Context, origin: AnalyticsContext, interaction: @escaping (Peer) -> Void) throws {
        UI.onControllerInit?()
        analyticsContext = origin
        let source = try String(contentsOfFile: __PREVIEW_SCREEN_PATH__, encoding: .utf8)
        let submission = JoinLinkPreviewSubmission(context: context, hash: "synthetic", interaction: interaction)
        let libraries = LoomTelegramLibraries.registry()
        weak var runtimeReference: LoomRuntime?
        libraries.implementSource("inviteJoin.preview") { _, _, update in
            update(.record(["title": .string("synthetic"), "count": .int(0), "participants": .list([])]))
            return submission.cancel
        }
        libraries.implementAction("inviteJoin.join") { args, _ in
            submission.join(window: context.window, origin: origin) { status, peer in
                runtimeReference?.handle(args[0].text, [.string(status), peer])
            }
        }
        libraries.implementAction("inviteJoin.cancelJoin") { _, _ in submission.cancel() }
        libraries.implementAction("inviteJoin.openDestination") { _, _ in submission.openWebView() }
        libraries.implementAction("inviteJoin.openChannelLimit") { _, _ in
            FeatureNavigationAppActions.showInactiveChannelsObserved(context, .join, analyticsContext: origin)
        }
        libraries.implementAction("ui.info") { args, _ in
            alert(for: context.window, info: args[0].text == "UnknownError" ? "unknown" : args[0].text)
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtimeReference = runtime
        libraries.implementAction("ui.done") { [weak self] args, _ in
            submission.finish(args.first ?? .null)
            self?.closes += 1
            UI.events.append("close")
            UI.onClose?()
        }
        runtime.libraries = libraries
        runtime.activateSources()
        _ = runtime.flush()
    }

    var accept: () -> Void {
        { [weak self] in self?.runtime.handle("primary") }
    }

    func close() { runtime.handle("close") }
}

final class RequestDialog {
    private final class RuntimeReference {
        weak var runtime: LoomRuntime?
    }

    let runtime: LoomRuntime
    let analyticsContext: AnalyticsContext

    init(context: Context, origin: AnalyticsContext, interaction: @escaping (Peer) -> Void) throws {
        analyticsContext = origin
        UI.onControllerInit?()
        let source = try String(contentsOfFile: __REQUEST_SCREEN_PATH__, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let action = InviteJoinAction()
        let reference = RuntimeReference()
        var destination: JoinLinkResult?
        libraries.implementAction("ui.done") { _, _ in
            UI.events.append("close")
            UI.onClose?()
        }
        libraries.implementAction("inviteJoin.request") { args, _ in
            guard let runtime = reference.runtime, let attempt = action.begin(), let takeResult = action.detach(attempt) else { return }
            _ = requestInviteJoin(context: context, hash: "synthetic", window: context.window, origin: origin, takeResult: takeResult) { result, status in
                destination = result
                runtime.handle(args[0].text, [.string(status)])
                destination = nil
            }
        }
        libraries.implementAction("inviteJoin.openDestination") { _, _ in
            if let destination {
                openInviteJoinDestination(destination, context: context, origin: origin, interaction: interaction)
            }
        }
        libraries.implementAction("inviteJoin.openChannelLimit") { _, _ in
            FeatureNavigationAppActions.showInactiveChannelsObserved(context, .join, analyticsContext: origin)
        }
        libraries.implementAction("ui.info") { args, _ in alert(for: context.window, info: args[0].text) }
        libraries.implementAction("ui.toast") { args, _ in showModalText(for: context.window, text: args[0].text) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        reference.runtime = runtime
    }

    func accept() { runtime.handle("primary") }
    func close() { runtime.handle("close") }
}

enum UI {
    static var exclusions = 0
    static var browser: [AnalyticsContext?] = []
    static var browserPeers: [PeerId?] = []
    static var recovery: [AnalyticsContext?] = []
    static var alerts: [String] = []
    static var texts: [String] = []
    static var events: [String] = []
    static var onRequest: (() -> Void)?
    static var onProgress: (() -> Void)?
    static var onControllerInit: (() -> Void)?
    static var onClose: (() -> Void)?
    static var onFeedback: (() -> Void)?
    static var onRecovery: (() -> Void)?
    static var onBrowser: (() -> Void)?
    static func reset() {
        browser = []; browserPeers = []; recovery = []; alerts = []; texts = []; events = []
        onRequest = nil; onProgress = nil; onControllerInit = nil; onClose = nil; onFeedback = nil; onRecovery = nil; onBrowser = nil
        installHooks()
    }
}
final class InviteTests: XCTestCase {
    override func setUp() { UI.reset(); XCTAssertEqual(UI.exclusions, 0) }
    override func tearDown() { UI.reset(); XCTAssertEqual(UI.exclusions, 0) }
    func preview(_ context: Context, origin: AnalyticsContext? = nil, interaction: @escaping (Peer) -> Void = { _ in }) throws -> PreviewDialog {
        try withPresentation(context, inherited: origin) { captured in
            try PreviewDialog(context: context, origin: captured, interaction: interaction)
        }
    }
    func request(_ context: Context, origin: AnalyticsContext? = nil, interaction: @escaping (Peer) -> Void = { _ in }) throws -> RequestDialog {
        try withPresentation(context, inherited: origin) { captured in
            try RequestDialog(context: context, origin: captured, interaction: interaction)
        }
    }
    func webview(_ peerId: PeerId? = 3) -> JoinLinkResult { .webView(JoinWebView(botPeer: EnginePeer(Peer(2)), url: "synthetic", queryId: 901, peerId: peerId)) }
    func testFactoriesDenyConstructionWithoutAnOrigin() throws {
        let context = Context()
        UI.onControllerInit = { XCTAssertGreaterThan(UI.exclusions, 0) }
        let a = try preview(context)
        let b = try request(context)
        XCTAssertTrue(a.analyticsContext.isExcluded == true)
        XCTAssertTrue(b.analyticsContext.isExcluded)
    }
    func testPreviewOwnsPendingRequestAndClosingSuppressesLateResult() throws {
        let context = Context(); var result: Subscriber<JoinLinkResult, JoinLinkError>?
        var disposed = 0
        context.engine.peers.signal = Signal { result = $0; return ActionDisposable { disposed += 1; XCTAssertGreaterThan(UI.exclusions, 0) } }
        UI.onRequest = { XCTAssertGreaterThan(UI.exclusions, 0) }; UI.onProgress = { XCTAssertGreaterThan(UI.exclusions, 0) }
        var joined = 0
        let modal = try preview(context, origin: AnalyticsContext(excluded: true), interaction: { _ in joined += 1 })
        modal.accept(); modal.accept()
        XCTAssertEqual(context.engine.peers.requests, 1); XCTAssertGreaterThan(UI.exclusions, 0)
        modal.close(); result?.putNext(.joined(EnginePeer(Peer(3))))
        XCTAssertEqual(disposed, 1); XCTAssertEqual(joined, 0); XCTAssertEqual(UI.exclusions, 0)
    }
    func testPreviewBrowserHandoffClosesBeforeOpeningAndKeepsOriginAfterDisposal() throws {
        let context = Context(); let origin = AnalyticsContext(excluded: true)
        context.engine.peers.signal = .single(webview())
        UI.onBrowser = { XCTAssertGreaterThan(UI.exclusions, 0) }
        let modal = try preview(context, origin: origin)
        modal.accept(); modal.accept()
        XCTAssertEqual(UI.events, ["request", "close", "browser"])
        XCTAssertTrue(UI.browser.last??.isExcluded == true); XCTAssertEqual(UI.browserPeers, [3])
    }
    func testRequestSubmissionSurvivesParentReleaseButCannotBeSubmittedTwice() throws {
        let context = Context(); var result: Subscriber<JoinLinkResult, JoinLinkError>?
        var disposed = 0; var joined = 0
        context.engine.peers.signal = Signal { result = $0; return ActionDisposable { disposed += 1; XCTAssertGreaterThan(UI.exclusions, 0) } }
        var modal: RequestDialog? = try request(context, origin: AnalyticsContext(excluded: true), interaction: { _ in joined += 1; XCTAssertGreaterThan(UI.exclusions, 0) })
        modal?.accept(); modal?.accept()
        XCTAssertEqual(UI.events, ["close", "request"])
        modal = nil
        XCTAssertEqual(disposed, 0); XCTAssertGreaterThan(UI.exclusions, 0)
        result?.putNext(.joined(EnginePeer(Peer(3)))); result?.putNext(.joined(EnginePeer(Peer(3))))
        XCTAssertEqual(joined, 1); XCTAssertEqual(disposed, 1); XCTAssertEqual(UI.exclusions, 0)
    }
    func testCancelledRequestDialogRejectsRetainedReturnKeyHandler() throws {
        let context = Context(); let modal = try request(context)
        let invoke = modal.accept
        modal.close(); invoke(); modal.accept()
        XCTAssertEqual(context.engine.peers.requests, 0)
    }
    func testPreviewCanRetryAfterErrorOrEmptyCompletionWithoutStaleAttemptWinning() throws {
        let context = Context(); let modal = try preview(context)
        context.engine.peers.signal = .fail(.generic)
        modal.accept()
        context.engine.peers.signal = .complete()
        modal.accept()
        context.engine.peers.signal = .single(.joined(nil))
        modal.accept(); modal.accept()
        XCTAssertEqual(context.engine.peers.requests, 3); XCTAssertEqual(UI.alerts, ["unknown"]); XCTAssertEqual(modal.closes, 1)
        let gate = InviteJoinAction(); let first = gate.begin()!
        XCTAssertTrue(gate.take(first, terminal: false))
        let second = gate.begin()!
        XCTAssertFalse(gate.take(first, terminal: false)); XCTAssertNil(gate.begin()); XCTAssertTrue(gate.take(second, terminal: true))
    }
    func testRequestSentFeedbackPreservesEachDialogsExistingBehavior() throws {
        let context = Context(); context.engine.peers.signal = .fail(.requestSent)
        UI.onFeedback = { XCTAssertGreaterThan(UI.exclusions, 0) }
        let a = try preview(context); a.accept()
        let b = try request(context); b.accept()
        XCTAssertEqual(UI.alerts, ["unknown"]); XCTAssertEqual(UI.texts, ["RequestJoin.Sent"])
    }
    func testRecoveryAndOtherErrorsKeepOriginAfterRequestDialogCloses() throws {
        for error in [JoinLinkError.tooMuchJoined, .tooMuchUsers, .flood, .generic] {
            let context = Context(); context.engine.peers.signal = .fail(error)
            UI.onRecovery = { XCTAssertGreaterThan(UI.exclusions, 0) }; UI.onFeedback = { XCTAssertGreaterThan(UI.exclusions, 0) }
            let modal = try request(context, origin: AnalyticsContext(excluded: true)); modal.accept()
            XCTAssertEqual(UI.recovery.count + UI.alerts.count, 1)
            if !UI.recovery.isEmpty { XCTAssertTrue(UI.recovery[0]?.isExcluded == true) }
            UI.reset()
        }
    }
    func testKnownOrdinaryDestinationKeepsGrantAndUnknownOrSecretDestinationDenies() throws {
        for peerId: PeerId? in [3, nil, -3] {
            let context = Context(); let origin = AnalyticsContext()
            context.engine.peers.signal = .single(webview(peerId))
            let modal = try preview(context, origin: origin); modal.accept()
            if peerId == 3 { XCTAssertTrue(UI.browser.last??.scope === origin.scope) }
            else { XCTAssertTrue(UI.browser.last??.isExcluded == true) }
            XCTAssertEqual(UI.browserPeers, [peerId]); UI.reset()
        }
    }
    func testRevocationAndForeignAccountDoNotRefreshGrantBeforeDelayedBrowserDelivery() throws {
        for foreign in [false, true] {
            let context = Context(foreign ? 2 : 1); let origin = AnalyticsContext()
            var result: Subscriber<JoinLinkResult, JoinLinkError>?
            context.engine.peers.signal = Signal { result = $0; return EmptyDisposable }
            let modal = try request(context, origin: origin); modal.accept()
            origin.scope?.valid = false
            UI.onBrowser = { XCTAssertGreaterThan(UI.exclusions, 0) }
            result?.putNext(webview())
            if foreign { XCTAssertNil(UI.browser.last??.scope) } else { XCTAssertTrue(UI.browser.last??.scope === origin.scope) }
            UI.reset()
        }
    }
    func testJoinedDestinationIsRestrictedBeforeNavigationAndNilPeerDoesNotNavigate() throws {
        let context = Context(); var peers: [PeerId] = []
        context.engine.peers.signal = .single(.joined(EnginePeer(Peer(-3))))
        let first = try preview(context, origin: AnalyticsContext(), interaction: { peer in peers.append(peer.id); XCTAssertGreaterThan(UI.exclusions, 0) })
        first.accept()
        context.engine.peers.signal = .single(.joined(nil))
        let second = try request(context, origin: AnalyticsContext(), interaction: { peer in peers.append(peer.id) })
        second.accept()
        XCTAssertEqual(peers, [-3]); XCTAssertEqual(first.closes, 1)
    }
    func testReentrantSuccessCannotStartAnotherPreviewSubmission() throws {
        let context = Context(); context.engine.peers.signal = .single(.joined(EnginePeer(Peer(3))))
        var accept: (() -> Void)?
        let modal = try preview(context, interaction: { _ in accept?() })
        accept = modal.accept
        accept?()
        XCTAssertEqual(context.engine.peers.requests, 1); XCTAssertEqual(modal.closes, 1)
        accept = nil
    }
    func testPreviewReleaseDisposesRequestAndRetainedAcceptCannotRestart() throws {
        let context = Context(); var disposed = 0
        context.engine.peers.signal = Signal { _ in ActionDisposable { disposed += 1; XCTAssertGreaterThan(UI.exclusions, 0) } }
        var modal: PreviewDialog? = try preview(context, origin: AnalyticsContext(excluded: true))
        let accept = modal!.accept
        accept(); modal = nil; accept()
        XCTAssertEqual(context.engine.peers.requests, 1); XCTAssertEqual(disposed, 1); XCTAssertEqual(UI.exclusions, 0)
    }
    func testReentrantErrorRetryKeepsNewAttemptAndCompletesOnlyOnce() throws {
        let context = Context(); context.engine.peers.signal = .fail(.generic)
        let modal = try preview(context)
        var result: Subscriber<JoinLinkResult, JoinLinkError>?
        UI.onFeedback = {
            context.engine.peers.signal = Signal { result = $0; return EmptyDisposable }
            modal.accept()
        }
        modal.accept()
        XCTAssertEqual(context.engine.peers.requests, 2)
        result?.putNext(.joined(nil))
        XCTAssertEqual(modal.closes, 1)
        UI.onFeedback = nil
    }

}
