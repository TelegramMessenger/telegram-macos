import Foundation
import LoomAppKit; import FoundationUtils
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

final class ChatExportSession {
    let context: any AccountContextProtocol
    let peerTitle: String
    let downloadsMedia: Bool

    private let statePipe = ValuePipe<ChatExportUpdate>()
    private let lastState = Atomic<ChatExportUpdate?>(value: nil)
    private let disposable = MetaDisposable()
    fileprivate let banner = MetaDisposable()
    private let finishedFlag = Atomic<Bool>(value: false)

    let passwordBox: ExportPasswordBox?

    var onFinished: ((URL?) -> Void)?
    var onEncryptedExport: ((URL) -> Void)?

    init(context: any AccountContextProtocol, peerId: PeerId, peerTitle: String, settings: ChatExportSettings, password: String? = nil) {
        self.context = context
        self.peerTitle = peerTitle
        self.downloadsMedia = !settings.mediaTypes.isEmpty
        self.passwordBox = settings.encrypted ? password.map { ExportPasswordBox(password: $0) } : nil
        disposable.set((exportChatToHtml(context: context, peerId: peerId, peerTitle: peerTitle, settings: settings, password: settings.encrypted ? password : nil) |> deliverOnMainQueue).start(next: { [weak self] update in
            guard let self = self else {
                return
            }
            _ = self.lastState.swap(update)
            self.statePipe.putNext(update)
            switch update {
            case let .completed(url, encrypted):
                if encrypted {
                    self.onEncryptedExport?(url)
                }
                self.finish(url)
            case let .failed(reason):
                LoomAppUI.toast(reason, for: context.window)
                self.finish(nil)
            default:
                break
            }
        }))
    }

    var updates: Signal<ChatExportUpdate, NoError> {
        return statePipe.signal()
    }

    var current: ChatExportUpdate? {
        return lastState.with { $0 }
    }

    private func finish(_ url: URL?) {
        if finishedFlag.swap(true) {
            return
        }
        disposable.dispose()
        onFinished?(url)
        runningExport.release(self)
    }

    func cancel() {
        finish(nil)
    }

    deinit {
        banner.dispose()
        disposable.dispose()
    }
}

private func presentExportHeader(on navigation: LoomNavigationHost, context: any AccountContextProtocol, session: AnyObject, bannerUpdates: MetaDisposable, current: Value, updates: Signal<Value, NoError>) {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI,
          let screen = LoomEmbeddedScreen(.bundled(id: "export.banner", bundle: .module), environment: environment, account: context, frame: navigation.view.bounds, state: ["accountExport": .bool(session is FullExportSession), "data": current]),
          let banner = screen.view.element(id: "banner") else { return }
    screen.onEvent = { [weak session] event, _ in
        if event == "showProgress", let session { _ = presentRunningExport(session) }
    }
    bannerUpdates.set((updates |> deliverOnMainQueue).start(next: { [weak screen] in screen?.view.runtime.set("data", $0) }))
    let height = screen.view.rect(of: banner).height
    navigation.headerOwners[.additional] = screen
    navigation.showHeader(.additional, view: screen.view, height: height)
}


// MARK: - Start / banner presentation

public func startChatExport(context: any AccountContextProtocol, peerId: PeerId, peerTitle: String, settings: ChatExportSettings) {
    if presentRunningExport() {
        return
    }
    var password: String?
    if settings.encrypted {
        guard let generated = makeExportPassword() else {
            LoomAppUI.toast(encryptedExportMissingPasswordText(), for: context.window)
            return
        }
        password = generated
    }
    let navigation = context.bindings.rootNavigation()
    let session = ChatExportSession(context: context, peerId: peerId, peerTitle: peerTitle, settings: settings, password: password)
    _ = runningExport.claim(session)

    session.onFinished = { [weak navigation] url in
        navigation?.hideHeader(.additional)
        if let url = url, !settings.encrypted {
            Platform.current.workspace.activateFileViewerSelecting([url])
            LoomAppUI.toast(L.chatExport.completed, for: context.window)
        }
    }
    session.onEncryptedExport = { [weak session] url in
        if let box = session?.passwordBox, let ready = encryptedExportReady(context: context, box: box, folderURL: url) {
            LoomScreens.present(ready, for: context.window)
        }
    }

    presentExportHeader(on: navigation, context: context, session: session, bannerUpdates: session.banner, current: session.progress(session.current), updates: session.updates |> map { [weak session] in session?.progress($0) ?? .null })
    _ = presentRunningExport(session)
}

// MARK: - Settings modal



private func presentRunningExport(_ session: AnyObject? = runningExport.session) -> Bool {
    switch session {
    case let session as ChatExportSession:
        if let modal = chatExportProgressScreen(session: session) {
            LoomScreens.present(modal, for: session.context.window)
        }
        return true
    case let session as FullExportSession:
        if let modal = fullExportProgressScreen(session: session) {
            LoomScreens.present(modal, for: session.context.window)
        }
        return true
    default:
        return session != nil
    }
}

public func showChatExportModal(context: any AccountContextProtocol, peer: Peer) {
    if presentRunningExport() {
        return
    }
    var state = ChatExportLoomScreens.initialState
    state["peerId"] = .int(Int(peer.id.toInt64()))
    state["peerTitle"] = .string(peer.displayTitle)
    LoomScreens.open("chat.export", context: context, state: state, presentation: .modal)
}

public func chatExportMenuTitle() -> String {
    return L.chatExport.menuTitle
}

// MARK: - Session (single run, multicast progress)

final class FullExportSession {
    let context: any AccountContextProtocol
    let downloadsMedia: Bool

    private let statePipe = ValuePipe<FullExportUpdate>()
    private let lastState = Atomic<FullExportUpdate?>(value: nil)
    private let disposable = MetaDisposable()
    fileprivate let banner = MetaDisposable()
    private let finishedFlag = Atomic<Bool>(value: false)

    let passwordBox: ExportPasswordBox?

    var onFinished: ((URL?) -> Void)?
    var onEncryptedExport: ((URL) -> Void)?

    init(context: any AccountContextProtocol, settings: FullExportSettings, password: String? = nil) {
        self.context = context
        self.downloadsMedia = !settings.mediaTypes.isEmpty
        self.passwordBox = settings.encrypted ? password.map { ExportPasswordBox(password: $0) } : nil
        disposable.set((exportAllChatsToHtml(context: context, settings: settings, password: settings.encrypted ? password : nil) |> deliverOnMainQueue).start(next: { [weak self] update in
            guard let self = self else {
                return
            }
            _ = self.lastState.swap(update)
            self.statePipe.putNext(update)
            switch update {
            case let .completed(url, failedChats, encrypted):
                if encrypted {
                    self.onEncryptedExport?(url)
                }
                self.finish(failedChats.isEmpty ? url : nil)
            case .failed:
                self.finish(nil)
            default:
                break
            }
        }))
    }

    var updates: Signal<FullExportUpdate, NoError> {
        return statePipe.signal()
    }

    var current: FullExportUpdate? {
        return lastState.with { $0 }
    }

    private func finish(_ url: URL?) {
        if finishedFlag.swap(true) {
            return
        }
        disposable.dispose()
        onFinished?(url)
        runningExport.release(self)
    }

    func cancel() {
        finish(nil)
    }

    deinit {
        banner.dispose()
        disposable.dispose()
    }
}

func beginFullExport(context: any AccountContextProtocol, settings: FullExportSettings) {
    if runningExport.session != nil {
        _ = presentRunningExport()
        return
    }
    let preparation = NSObject()
    guard runningExport.claim(preparation) else { return }
    let signal = requestTakeoutSession(context: context, settings: settings) |> take(1) |> deliverOnMainQueue
    _ = pendingToast(signal, for: context.window, cancellable: false).startStandalone(next: { result in
        runningExport.release(preparation)
        switch result {
        case let .ready(takeoutId):
            startFullExport(context: context, settings: settings, takeoutId: takeoutId)
        case let .delay(seconds):
            showTakeoutDelayAlert(context: context, seconds: seconds)
        case .failed:
            startFullExport(context: context, settings: settings, takeoutId: nil)
        }
    }, completed: {
        runningExport.release(preparation)
    })
}

private func showTakeoutDelayAlert(context: any AccountContextProtocol, seconds: Int32) {
    let clamped = max(1, Int(seconds))
    let hours = clamped / 3600
    let hoursText = hours <= 0 ? L.exportData.delayLessThanHour : L.exportData.delayHours.replacingOccurrences(of: "{count}", with: "\(hours)")
    let formatter = DateFormatter()
    formatter.dateStyle = .long
    formatter.timeStyle = .short
    let dateText = formatter.string(from: Date().addingTimeInterval(TimeInterval(clamped)))
    let text = L.exportData.delayText
        .replacingOccurrences(of: "{hours}", with: hoursText)
        .replacingOccurrences(of: "{date}", with: dateText)
    LoomAppUI.info(text, title: appName, for: context.window)
}

func startFullExport(context: any AccountContextProtocol, settings: FullExportSettings, takeoutId: Int64?) {
    if presentRunningExport() {
        if takeoutId != nil {
            finishTakeoutSession(context: context, success: false)
        }
        return
    }
    var password: String?
    if settings.encrypted {
        guard let generated = makeExportPassword() else {
            if takeoutId != nil {
                finishTakeoutSession(context: context, success: false)
            }
            LoomAppUI.toast(encryptedExportMissingPasswordText(), for: context.window)
            return
        }
        password = generated
    }
    let navigation = context.bindings.rootNavigation()
    let session = FullExportSession(context: context, settings: settings, password: password)
    _ = runningExport.claim(session)

    session.onFinished = { [weak navigation, weak session] url in
        if takeoutId != nil {
            finishTakeoutSession(context: context, success: url != nil)
        }
        if case let .completed(_, failedChats, _)? = session?.current, !failedChats.isEmpty {
            return
        }
        if case .failed? = session?.current {
            return
        }
        navigation?.hideHeader(.additional)
        if let url = url, !settings.encrypted {
            Platform.current.workspace.activateFileViewerSelecting([url])
            LoomAppUI.toast(L.chatExport.completed, for: context.window)
        }
    }
    session.onEncryptedExport = { [weak session] url in
        if let box = session?.passwordBox, let ready = encryptedExportReady(context: context, box: box, folderURL: url) {
            LoomScreens.present(ready, for: context.window)
        }
    }

    presentExportHeader(on: navigation, context: context, session: session, bannerUpdates: session.banner, current: session.progress(session.current), updates: session.updates |> map { [weak session] in session?.progress($0) ?? .null })
    _ = presentRunningExport(session)
}

// MARK: - Settings modal


public func showFullExportModal(context: any AccountContextProtocol) {
    if presentRunningExport() {
        return
    }
    LoomScreens.open("export.account", context: context, state: ChatExportLoomScreens.initialState, presentation: .modal)
}

enum ExportProgress {
    private static func mediaValue(_ media: ChatExportMediaProgress?) -> Value {
        guard let media else { return .null }
        return .record(["name": .string(media.name), "fraction": .double(Double(media.progress))])
    }

    private static func failedPeers(_ failures: [FullExportChatFailure]) -> Value {
        .list(failures.map { .record(["peerId": .string(String($0.peer.peer.id.toInt64())), "reason": .string($0.reason)]) })
    }

    static func chatState(_ update: ChatExportUpdate?, peerTitle: String, downloadsMedia: Bool, password: String?) -> Value {
        var state: [String: Value] = [
            "ready": true, "peerTitle": .string(peerTitle), "downloadsMedia": .bool(downloadsMedia), "password": .bool(password != nil), "secret": .string(password ?? ""),
        ]
        switch update {
        case let .progress(processed, total, _, media):
            state["phase"] = "progress"
            state["processed"] = .int(processed)
            state["total"] = .int(total)
            state["media"] = mediaValue(media)
        case let .encrypting(fraction):
            state["phase"] = "encrypting"
            state["fraction"] = .double(Double(fraction))
        case .completed:
            state["phase"] = "completed"
        case .failed:
            state["phase"] = "failed"
        case nil:
            state["phase"] = "preparing"
        }
        return .record(LoomRecord(state))
    }

    static func fullState(_ update: FullExportUpdate?, downloadsMedia: Bool, password: String?) -> Value {
        var state: [String: Value] = [
            "ready": true, "downloadsMedia": .bool(downloadsMedia), "password": .bool(password != nil), "secret": .string(password ?? ""),
        ]
        switch update {
        case let .progress(progress):
            state["phase"] = "progress"
            state["stage"] = .string(progress.stage)
            state["chatIndex"] = .int(progress.chatIndex)
            state["chatCount"] = .int(progress.chatCount)
            state["peerId"] = progress.currentPeer.map { .string(String($0.peer.id.toInt64())) } ?? .null
            state["processed"] = .int(progress.processed)
            state["total"] = .int(progress.total)
            state["media"] = mediaValue(progress.media)
            state["failed"] = failedPeers(progress.failedChats)
        case let .encrypting(fraction):
            state["phase"] = "encrypting"
            state["fraction"] = .double(Double(fraction))
        case let .completed(_, failures, _):
            state["phase"] = "completed"
            state["failed"] = failedPeers(failures)
        case let .failed(reason):
            state["phase"] = "failed"
            state["failure"] = .string(reason)
        case nil:
            state["phase"] = "preparing"
        }
        return .record(LoomRecord(state))
    }

}

private extension ChatExportSession {
    func progress(_ update: ChatExportUpdate?, password: String? = nil) -> Value {
        ExportProgress.chatState(update, peerTitle: peerTitle, downloadsMedia: downloadsMedia, password: password)
    }
}

private extension FullExportSession {
    func progress(_ update: FullExportUpdate?, password: String? = nil) -> Value {
        ExportProgress.fullState(update, downloadsMedia: downloadsMedia, password: password)
    }
}

private func progressScreen(_ id: String, context: any AccountContextProtocol, current: Value, updates: Signal<Value, NoError>, result: @escaping (Value) -> Void) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let subscription = MetaDisposable()
    guard let controller = LoomScreens.make(.bundled(id: id, bundle: .module), environment: environment, account: context, state: ["data": current], onResult: result, onClose: { subscription.dispose() }) as? LoomScreenModal else { return nil }
    subscription.set((updates |> deliverOnMainQueue).start(next: { [weak controller] data in
        controller?.screen.set("data", data)
        controller?.screen.handle("change", [.string("data")])
    }))
    return controller
}

private func chatExportProgressScreen(session: ChatExportSession) -> LoomScreenModal? {
    let state: (ChatExportUpdate?) -> Value = { session.progress($0, password: session.passwordBox?.password) }
    return progressScreen("chat.export.progress", context: session.context, current: state(session.current), updates: session.updates |> map { state($0) }) { action in
        switch action.text {
        case "cancel": session.cancel()
        case "copyPassword": session.passwordBox?.copy()
        default: break
        }
    }
}

private func fullExportProgressScreen(session: FullExportSession) -> LoomScreenModal? {
    let state: (FullExportUpdate?) -> Value = { session.progress($0, password: session.passwordBox?.password) }
    return progressScreen("export.account.progress", context: session.context, current: state(session.current), updates: session.updates |> map { state($0) }) { action in
        switch action.text {
        case "cancel":
            switch session.current {
            case .completed?, .failed?: session.context.bindings.rootNavigation().hideHeader(.additional)
            default: session.cancel()
            }
        case "copyPassword": session.passwordBox?.copy()
        case "showInFinder":
            if case let .completed(url, _, _)? = session.current {
                Platform.current.workspace.activateFileViewerSelecting([url])
            }
        default: break
        }
    }
}
