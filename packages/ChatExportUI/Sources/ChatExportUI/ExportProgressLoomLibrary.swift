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
    private static func mediaValue(_ media: ChatExportMediaProgress?) -> Value {
        guard let media else { return .null }
        return .record(["name": .string(media.name), "fraction": .double(Double(media.progress))])
    }

    private static func failedPeers(_ failures: [FullExportChatFailure]) -> Value {
        .list(failures.map { .record(["peerId": .string(String($0.peer.peer.id.toInt64())), "reason": .string($0.reason)]) })
    }

    static func chatState(_ update: ChatExportUpdate?, peerTitle: String, downloadsMedia: Bool, password: Bool) -> Value {
        var state: [String: Value] = [
            "ready": true, "peerTitle": .string(peerTitle), "downloadsMedia": .bool(downloadsMedia), "password": .bool(password),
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

    static func fullState(_ update: FullExportUpdate?, downloadsMedia: Bool, password: Bool) -> Value {
        var state: [String: Value] = [
            "ready": true, "downloadsMedia": .bool(downloadsMedia), "password": .bool(password),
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
