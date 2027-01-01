@_exported import ChatExport
import Foundation
import PlatformServices; import FoundationUtils
import Localization
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomApp
import TelegramUtils

func sizeLimitBytes(_ mb: Int32) -> Int64 { mb == -1 ? .max : Int64(mb) * 1024 * 1024 }

// MARK: - Export session (single run, multicast progress)

final class ExportSession {
    let context: any AccountContextProtocol
    let passwordBox: ExportPasswordBox?

    private(set) var state: ExportState
    private let takeoutId: Int64?
    fileprivate weak var progress: LoomScreenModal?
    private let statePipe = ValuePipe<Void>()
    private let disposable = MetaDisposable()
    fileprivate let banners = DisposableSet()
    fileprivate private(set) var hidesBanner = false
    private var stopping: (() -> Void)?

    init(context: any AccountContextProtocol, state: ExportState, password: String?, takeoutId: Int64?, updates: Signal<ExportUpdate, NoError>) {
        self.context = context
        self.state = state
        self.passwordBox = password.map { ExportPasswordBox(password: $0) }
        self.takeoutId = takeoutId
        disposable.set((updates |> deliverOnMainQueue).start(next: { [weak self] update in
            guard let self else { return }
            let effects = self.state.apply(update)
            self.statePipe.putNext(())
            effects.forEach(self.perform)
        }))
    }

    var changes: Signal<Void, NoError> {
        return statePipe.signal()
    }

    func cancel() {
        state.cancel().forEach(perform)
    }

    func end() { cancel(); progress?.close() }

    func askToStop(in window: PlatformWindow, then leave: @escaping () -> Void = {}) {
        let isAsking = stopping != nil
        stopping = leave
        guard !isAsking else { return }
        LoomAppUI.ask(translate(key: "ExportData.Stop.Text", []), title: translate(key: "ExportData.Stop.Title", []), ok: translate(key: "ExportData.Stop.OK", []), destructive: true, for: window) { [weak self] answer in
            guard let self, let leave = stopping else { return }
            stopping = nil
            guard answer.ok, !state.isFinished else { return }
            end()
            leave()
        }
    }

    func reveal() {
        if let url = state.result {
            perform(.reveal(url))
        }
    }

    private func perform(_ effect: ExportEffect) {
        switch effect {
        case let .finish(success):
            disposable.dispose()
            if takeoutId != nil {
                _ = finishTakeoutSession(network: context.account.network, success: success).start()
            }
            runningExport.release(self)
        case let .showPassword(url):
            if let box = passwordBox, let ready = encryptedExportReady(context: context, box: box, folderURL: url) {
                LoomScreens.present(ready, for: context.hostWindow)
            }
        case .hideBanner:
            hidesBanner = true
            statePipe.putNext(())
        case let .reveal(url):
            Platform.current.workspace.activateFileViewerSelecting([url])
        case .reportCompleted:
            exportNotice("completed", context: context)
        case let .reportFailure(failure):
            exportNotice("failed", [failure.value], context: context)
        }
    }

    deinit {
        banners.dispose()
        disposable.dispose()
    }
}

extension ExportFailure {
    var value: Value {
        .record(["kind": .string(kind.rawValue), "detail": detail.map(Value.string) ?? .null, "required": required.map { .int(Int($0)) } ?? .null, "available": available.map { .int(Int($0)) } ?? .null])
    }
}

extension ExportState {
    func value(password: String? = nil) -> Value {
        var state: [String: Value] = ["downloadsMedia": .bool(downloadsMedia), "secret": password.map(Value.string) ?? .null]
        if case let .chat(title) = kind {
            state["peerTitle"] = .string(title)
        }
        switch update {
        case let .progress(progress):
            state["phase"] = "progress"
            state["stage"] = progress.stage.map { .string($0.rawValue) } ?? .null
            state["chatIndex"] = .int(progress.chatIndex)
            state["chatCount"] = .int(progress.chatCount)
            state["peerId"] = progress.peerId.map { .string(String($0)) } ?? .null
            state["processed"] = .int(progress.processed)
            state["total"] = .int(progress.total)
            state["media"] = progress.media.map { .record(["name": .string($0.name), "fraction": .double(Double($0.progress))]) } ?? .null
            state["failed"] = failedValue(progress.failedChats)
        case let .encrypting(fraction):
            state["phase"] = "encrypting"
            state["fraction"] = .double(Double(fraction))
        case let .completed(_, failedChats, _):
            state["phase"] = "completed"
            state["failed"] = failedValue(failedChats)
        case let .failed(failure):
            state["phase"] = "failed"
            state["failure"] = failure.value
        case nil:
            state["phase"] = "preparing"
        }
        return .record(LoomRecord(state))
    }

    private func failedValue(_ chats: [ExportFailedChat]) -> Value {
        .list(chats.map { .record(["peerId": .string(String($0.peerId)), "reason": $0.reason.value]) })
    }
}

private func exportNotice(_ event: String, _ arguments: [Value] = [], context: any AccountContextProtocol) {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
    LoomScreens.notice(.bundled(id: "export.account.notice", bundle: .module), environment: environment, account: context, event: event, arguments: arguments, for: context.window)
}

public func showExportBanner(in context: any AccountContextProtocol) {
    let navigation = context.bindings.rootNavigation()
    guard let session = runningExport.session as? ExportSession, let environment = (context as? LoomUIContextProviding)?.loomUI,
          let screen = LoomEmbeddedScreen(.bundled(id: "export.banner", bundle: .module), environment: environment, account: context, frame: navigation.view.bounds, state: ["accountExport": .bool(session.state.kind == .account), "data": session.state.value()]) else { return }
    screen.onEvent = { [weak window = context.hostWindow] event, _ in
        if event == "showProgress" { _ = presentRunningExport(session, in: window) }
    }
    session.banners.add((session.changes |> deliverOnMainQueue).start(next: { [weak navigation, weak screen, weak session] in
        guard let session else { return }
        if session.hidesBanner { navigation?.hideHeader(.additional, animated: true) }
        screen?.set("data", session.state.value())
    }))
    let height = screen.platformView.measurePage(in: CGSize(width: navigation.view.bounds.width, height: .infinity)).height
    navigation.headerOwners[.additional] = screen
    navigation.showHeader(.additional, view: screen.platformView, height: height)
}

// MARK: - Start / banner presentation

private func startExport(context: any AccountContextProtocol, state: ExportState, encrypted: Bool, takeoutId: Int64? = nil, updates: (String?) -> Signal<ExportUpdate, NoError>) {
    let isRunning = presentRunningExport()
    let password = encrypted && !isRunning ? makeExportPassword() : nil
    if isRunning || (encrypted && password == nil) {
        if takeoutId != nil {
            _ = finishTakeoutSession(network: context.account.network, success: false).start()
        }
        if !isRunning {
            exportNotice("failed", [ExportFailure(.password).value], context: context)
        }
        return
    }
    let session = ExportSession(context: context, state: state, password: password, takeoutId: takeoutId, updates: updates(password))
    _ = runningExport.claim(session, while: context.staysLoggedIn, end: session.end)
    showExportBanner(in: context)
    _ = presentRunningExport(session)
}

public func startChatExport(context: any AccountContextProtocol, peerId: EnginePeer.Id, peerTitle: String, settings: ChatExportSettings) {
    startExport(context: context, state: ExportState(kind: .chat(title: peerTitle), downloadsMedia: !settings.mediaTypes.isEmpty), encrypted: settings.encrypted) {
        exportChatToHtml(context: ChatExportContext(context), peerId: peerId, peerTitle: peerTitle, settings: settings, password: $0)
    }
}

private func startFullExport(context: any AccountContextProtocol, settings: FullExportSettings, takeoutId: Int64?) {
    startExport(context: context, state: ExportState(kind: .account, downloadsMedia: !settings.mediaTypes.isEmpty), encrypted: settings.encrypted, takeoutId: takeoutId) {
        exportAllChatsToHtml(context: context, settings: settings, password: $0)
    }
}

func presentRunningExport(_ session: AnyObject? = runningExport.session, in window: PlatformWindow? = nil) -> Bool {
    if let session = session as? ExportSession, let modal = exportProgressScreen(session) {
        session.progress = modal
        LoomScreens.present(modal, for: window ?? session.context.hostWindow)
    }
    return session != nil
}

func beginFullExport(context: any AccountContextProtocol, settings: FullExportSettings) {
    if presentRunningExport() { return }
    let preparation = RunningExport.Preparation(), request = MetaDisposable()
    guard runningExport.claim(preparation, while: context.staysLoggedIn, end: request.dispose) else { return }
    let signal = requestTakeoutSession(context: context, settings: settings) |> take(1) |> deliverOnMainQueue
    request.set(pendingToast(signal, for: context.hostWindow, cancellable: false).start(next: { result in
        runningExport.release(preparation)
        switch result {
        case let .ready(takeoutId):
            startFullExport(context: context, settings: settings, takeoutId: takeoutId)
        case let .delay(seconds):
            exportNotice("delayed", [.int(Int(seconds)), .int(Int(Date().timeIntervalSince1970))], context: context)
        case .failed:
            startFullExport(context: context, settings: settings, takeoutId: nil)
        }
    }, completed: {
        runningExport.release(preparation)
    }))
}

public func asksBeforeStoppingExport(in window: PlatformWindow, then leave: @escaping () -> Void) -> Bool {
    let session = runningExport.session as? ExportSession
    session?.askToStop(in: window, then: leave)
    return session != nil
}

public func showFullExportModal(context: any AccountContextProtocol, chatList: Signal<[EnginePeer]?, NoError>) {
    guard !presentRunningExport() else { return }
    LoomScreens.open("export.account", context: context, state: ChatExportLoomScreens.initialState, presentation: .modal, onResult: { ChatExportLoomScreens.exportAccount(context, $0, chatList: chatList) })
}

private func exportProgressScreen(_ session: ExportSession) -> LoomScreenModal? {
    let state: () -> Value = { session.state.value(password: session.passwordBox?.password) }
    let subscription = MetaDisposable()
    guard let controller = LoomScreens.modal(session.state.kind == .account ? "export.account.progress" : "chat.export.progress", context: session.context, state: ["data": state()], onResult: { action in
        switch action.text {
        case "cancel": session.cancel()
        case "stop": session.askToStop(in: session.progress?.window ?? session.context.hostWindow)
        case "copyPassword": session.passwordBox?.copy()
        case "showInFinder": session.reveal()
        default: break
        }
    }, onClose: subscription.dispose) else { return nil }
    subscription.set((session.changes |> deliverOnMainQueue).start(next: { [weak controller] in
        controller?.screen.set("data", state())
        controller?.screen.handle("change", [.string("data")])
    }))
    return controller
}
