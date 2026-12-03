import Cocoa
import FilePanels
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

enum ExportProgressLoomLibrary {
    static func chatState(_ update: ChatExportUpdate?, peerTitle: String, downloadsMedia: Bool, password: Bool) -> Value {
        let info = chatExportProgressInfo(update)
        let media = chatExportMedia(update)
        let closed: Bool
        switch update {
        case .completed?, .failed?:
            closed = true
        default:
            closed = false
        }
        return .record([
            "ready": .bool(true),
            "password": .bool(password),
            "peerTitle": .string(peerTitle),
            "downloadsMedia": .bool(downloadsMedia),
            "progress": .double(barProgress(info.hasPercent ? Float(info.percent) / 100 : 0)),
            "line": .string(info.line),
            "mediaProgress": .double(barProgress(media?.progress ?? 0)),
            "mediaText": .string((media?.name).flatMap { $0.isEmpty ? nil : $0 } ?? exportString("WaitingMedia")),
            "closed": .bool(closed),
        ])
    }

    static func fullState(_ update: FullExportUpdate?, downloadsMedia: Bool, password: Bool) -> Value {
        let info = fullExportInfo(update)
        var currentPeer: String?
        var failedChats: [FullExportChatFailure] = []
        var result = false
        var failure: String?
        var chatStatus = ""
        var messageLine = exportString("WaitingMedia")
        var messagePercent = 0
        var prepareLine = fullExportString("Preparing")
        var prepPercent = info.overallPercent
        var closed = false
        var finished = false
        switch update {
        case let .progress(p)?:
            failedChats = p.failedChats
            currentPeer = p.currentPeer.map { String($0.peer.id.toInt64()) }
            if !p.stage.isEmpty {
                prepareLine = p.stage
            }
            if p.chatCount > 0 {
                chatStatus = "\(p.chatIndex) / \(p.chatCount)"
            }
            if p.total > 0 {
                messagePercent = max(0, min(100, Int((Double(p.processed) / Double(p.total)) * 100.0)))
                messageLine = exportString("MessagesProgress")
                    .replacingOccurrences(of: "{done}", with: "\(p.processed)")
                    .replacingOccurrences(of: "{total}", with: "\(p.total)")
            } else if p.processed > 0 {
                messageLine = exportString("MessagesProgressNoTotal").replacingOccurrences(of: "{done}", with: "\(p.processed)")
            }
        case let .encrypting(fraction)?:
            prepareLine = encryptingProgressText(fraction)
        case let .completed(_, failures, _)?:
            result = true
            failedChats = failures
            finished = true
            closed = failures.isEmpty
        case let .failed(reason)?:
            failure = reason
            finished = true
        case nil:
            break
        }
        var prepText = prepareLine
        if case let .progress(p)? = update, p.total > 0 {
            prepPercent = max(0, min(100, Int((Double(p.processed) / Double(p.total)) * 100.0)))
            prepText = "\(prepareLine) — \(p.processed) of \(p.total)"
        }
        let failed: [Value] = failedChats.map { .record(["peerId": .string(String($0.peer.peer.id.toInt64())), "reason": .string($0.reason)]) }
        return .record([
            "ready": .bool(true),
            "password": .bool(password),
            "downloadsMedia": .bool(downloadsMedia),
            "failure": failure.map(Value.string) ?? .null,
            "result": .bool(result),
            "peerId": currentPeer.map(Value.string) ?? .null,
            "peerIds": .list(([currentPeer].compactMap { $0 } + failedChats.map { String($0.peer.peer.id.toInt64()) }).map(Value.string)),
            "chatStatus": .string(chatStatus),
            "prepProgress": .double(barProgress(Float(prepPercent) / 100)),
            "prepText": .string(prepText),
            "messageProgress": .double(barProgress(Float(messagePercent) / 100)),
            "messageLine": .string(messageLine),
            "mediaProgress": .double(barProgress(info.mediaProgress)),
            "mediaText": .string(info.mediaText),
            "failed": .list(failed),
            "finished": .bool(finished),
            "closed": .bool(closed),
        ])
    }

    private static func barProgress(_ value: Float) -> Double {
        Double(max(0.05, min(1, value)))
    }

    static func chat(session: ChatExportSession) -> (libraries: LoomLibraries, media: LoomNativeControlFactory?) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let box = session.passwordBox
        libraries.implementSource("exportProgress.state") { _, _, update in
            let publish: (ChatExportUpdate?) -> Void = { value in
                update(chatState(value, peerTitle: session.peerTitle, downloadsMedia: session.downloadsMedia, password: box != nil))
            }
            publish(session.current)
            let disposable = (session.updates |> deliverOnMainQueue).start(next: { value in publish(value) })
            return { disposable.dispose() }
        }
        libraries.implementAction("exportProgress.cancel") { _, _ in
            session.cancel()
        }
        implementPassword(libraries, box: box, window: session.context.window)
        return (libraries, box.map(passwordMedia))
    }

    static func full(session: FullExportSession) -> (libraries: LoomLibraries, media: LoomNativeControlFactory?) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let box = session.passwordBox
        libraries.implementSource("exportProgress.state") { _, _, update in
            let publish: (FullExportUpdate?) -> Void = { value in
                update(fullState(value, downloadsMedia: session.downloadsMedia, password: box != nil))
            }
            publish(session.current)
            let disposable = (session.updates |> deliverOnMainQueue).start(next: { value in publish(value) })
            return { disposable.dispose() }
        }
        libraries.implementAction("exportProgress.cancel") { _, _ in
            switch session.current {
            case .completed?, .failed?:
                session.context.bindings.rootNavigation().additionalHeader?.hide(true)
            default:
                session.cancel()
            }
        }
        libraries.implementAction("exportProgress.showInFinder") { _, _ in
            if case let .completed(url, _, _)? = session.current {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        implementPassword(libraries, box: box, window: session.context.window)
        return (libraries, box.map(passwordMedia))
    }

    private static func implementPassword(_ libraries: LoomLibraries, box: ExportPasswordBox?, window: Window) {
        libraries.implementAction("exportProgress.copyPassword") { [weak window] _, _ in
            if let box, let window {
                copyExportPassword(box, window: window)
            }
        }
    }

    private static func passwordMedia(_ box: ExportPasswordBox) -> LoomNativeControlFactory {
        return { element, _ in
            guard element.style.image == "export:password" else { return nil }
            return EncryptedExportReadyLoomLibrary.PasswordTextControl(box: box)
        }
    }
}

func chatExportProgressScreen(session: ChatExportSession) -> ModalViewController? {
    guard let environment = (session.context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = ExportProgressLoomLibrary.chat(session: session)
    return LoomScreens.make(.bundled(id: "chat.export.progress", bundle: .module), environment: environment, account: session.context, libraries: screen.libraries, media: screen.media) as? ModalViewController
}

func fullExportProgressScreen(session: FullExportSession) -> ModalViewController? {
    guard let environment = (session.context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = ExportProgressLoomLibrary.full(session: session)
    return fullExportProgressScreen(environment: environment, account: session.context, libraries: screen.libraries, media: screen.media)
}

func fullExportProgressScreen(environment: LoomUIEnvironment, account: AnyObject?, libraries: LoomLibraries, media: LoomNativeControlFactory? = nil) -> ModalViewController? {
    return LoomScreens.make(
        .bundled(id: "export.account.progress", bundle: .module),
        environment: environment,
        account: account,
        libraries: libraries,
        media: media,
        modal: { screen, interactions, size in
            screen.decoratePrimaryButton = { [weak screen] button in
                let destructive: Bool
                if case let .record(state)? = screen?.loomView?.runtime.value(of: "button") {
                    destructive = state["destructive"]?.isTruthy == true
                } else {
                    destructive = true
                }
                let accent = destructive ? theme.colors.redUI : theme.colors.accent
                button.glassTintColor = accent
                button.set(background: .clear, for: .Normal)
                button.set(color: accent.lightness > 0.8 ? .black : .white, for: .Normal)
                button.apply(state: .Normal)
            }
            return LoomModalController(screen, modalInteractions: interactions, size: size)
        }
    ) as? ModalViewController
}
