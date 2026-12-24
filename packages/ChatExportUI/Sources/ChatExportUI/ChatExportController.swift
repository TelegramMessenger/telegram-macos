@_exported import ChatExport
import Foundation
import PlatformServices; import FoundationUtils
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import TelegramUtils

private let unlimitedSizeLimit: Int32 = -1

func sizeLimitBytes(_ mb: Int32) -> Int64 {
    if mb == unlimitedSizeLimit {
        return Int64.max
    }
    return Int64(mb) * 1024 * 1024
}


// MARK: - Export session (single run, multicast progress)

final class ExportSession {
    let context: any AccountContextProtocol
    let passwordBox: ExportPasswordBox?

    private(set) var state: ExportState
    private let takeoutId: Int64?
    private weak var navigation: LoomNavigationHost?
    private let statePipe = ValuePipe<Void>()
    private let disposable = MetaDisposable()
    fileprivate let banner = MetaDisposable()

    init(context: any AccountContextProtocol, state: ExportState, navigation: LoomNavigationHost, password: String?, takeoutId: Int64?, updates: Signal<ExportUpdate, NoError>) {
        self.context = context
        self.state = state
        self.navigation = navigation
        self.passwordBox = password.map { ExportPasswordBox(password: $0) }
        self.takeoutId = takeoutId
        disposable.set((updates |> deliverOnMainQueue).start(next: { [weak self] update in
            guard let self = self else {
                return
            }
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
                finishTakeoutSession(context: context, success: success)
            }
            runningExport.release(self)
        case let .showPassword(url):
            if let box = passwordBox, let ready = encryptedExportReady(context: context, box: box, folderURL: url) {
                LoomScreens.present(ready, for: context.hostWindow)
            }
        case .hideBanner:
            navigation?.hideHeader(.additional)
        case let .reveal(url):
            Platform.current.workspace.activateFileViewerSelecting([url])
        case .reportCompleted:
            exportNotice("completed", context: context)
        case let .reportFailure(failure):
            exportNotice("failed", [failure.value], context: context)
        }
    }

    deinit {
        banner.dispose()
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

func exportBannerAction(_ session: AnyObject, present: @escaping (AnyObject) -> Void) -> (String, [Value]) -> Void {
    return { event, _ in
        if event == "showProgress" { present(session) }
    }
}

private func presentExportHeader(on navigation: LoomNavigationHost, session: ExportSession) {
    let context = session.context
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let screen = LoomEmbeddedScreen(.bundled(id: "export.banner", bundle: .module), environment: environment, account: context, frame: navigation.view.bounds, state: ["accountExport": .bool(session.state.kind == .account), "data": session.state.value()]),
          let banner = screen.view.element(id: "banner") else { return }
    screen.onEvent = exportBannerAction(session) { _ = presentRunningExport($0) }
    session.banner.set((session.changes |> deliverOnMainQueue).start(next: { [weak screen, weak session] in
        guard let session else { return }
        screen?.view.runtime.set("data", session.state.value())
    }))
    let height = screen.view.rect(of: banner).height
    navigation.headerOwners[.additional] = screen
    navigation.showHeader(.additional, view: screen.view, height: height)
}

// MARK: - Start / banner presentation

private func startExport(context: any AccountContextProtocol, state: ExportState, encrypted: Bool, takeoutId: Int64? = nil, updates: (String?) -> Signal<ExportUpdate, NoError>) {
    let isRunning = presentRunningExport()
    let password = encrypted && !isRunning ? makeExportPassword() : nil
    if isRunning || (encrypted && password == nil) {
        if takeoutId != nil {
            finishTakeoutSession(context: context, success: false)
        }
        if !isRunning {
            exportNotice("failed", [ExportFailure(.password).value], context: context)
        }
        return
    }
    let navigation = context.bindings.rootNavigation()
    let session = ExportSession(context: context, state: state, navigation: navigation, password: password, takeoutId: takeoutId, updates: updates(password))
    _ = runningExport.claim(session)
    presentExportHeader(on: navigation, session: session)
    _ = presentRunningExport(session)
}

public func startChatExport(context: any AccountContextProtocol, peerId: PeerId, peerTitle: String, settings: ChatExportSettings) {
    startExport(context: context, state: ExportState(kind: .chat(title: peerTitle), downloadsMedia: !settings.mediaTypes.isEmpty), encrypted: settings.encrypted) {
        exportChatToHtml(context: ChatExportContext(context), peerId: peerId, peerTitle: peerTitle, settings: settings, password: $0)
    }
}

private func startFullExport(context: any AccountContextProtocol, settings: FullExportSettings, takeoutId: Int64?) {
    startExport(context: context, state: ExportState(kind: .account, downloadsMedia: !settings.mediaTypes.isEmpty), encrypted: settings.encrypted, takeoutId: takeoutId) {
        exportAllChatsToHtml(context: context, settings: settings, password: $0)
    }
}

private func presentRunningExport(_ session: AnyObject? = runningExport.session) -> Bool {
    if let session = session as? ExportSession, let modal = exportProgressScreen(session) {
        LoomScreens.present(modal, for: session.context.hostWindow)
    }
    return session != nil
}

public func showChatExportModal(context: any AccountContextProtocol, peer: Peer) {
    if presentRunningExport() {
        return
    }
    LoomScreens.open("chat.export", context: context, state: ChatExportLoomScreens.initialState, presentation: .modal, onResult: { ChatExportLoomScreens.exportChat(context, peer: peer, $0) })
}

public func chatExportMenuTitle() -> String {
    return L.chatExport.menuTitle
}

func beginFullExport(context: any AccountContextProtocol, settings: FullExportSettings) {
    if runningExport.session != nil {
        _ = presentRunningExport()
        return
    }
    let preparation = RunningExport.Preparation()
    guard runningExport.claim(preparation) else { return }
    let signal = requestTakeoutSession(context: context, settings: settings) |> take(1) |> deliverOnMainQueue
    _ = pendingToast(signal, for: context.hostWindow, cancellable: false).startStandalone(next: { result in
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
    })
}

public func showFullExportModal(context: any AccountContextProtocol) {
    if presentRunningExport() {
        return
    }
    LoomScreens.open("export.account", context: context, state: ChatExportLoomScreens.initialState, presentation: .modal, onResult: { ChatExportLoomScreens.exportAccount(context, $0) })
}

private func exportProgressScreen(_ session: ExportSession) -> LoomScreenModal? {
    let state: () -> Value = { session.state.value(password: session.passwordBox?.password) }
    let subscription = MetaDisposable()
    guard let controller = LoomScreens.modal(session.state.kind == .account ? "export.account.progress" : "chat.export.progress", context: session.context, state: ["data": state()], onResult: { action in
        switch action.text {
        case "cancel": session.cancel()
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
