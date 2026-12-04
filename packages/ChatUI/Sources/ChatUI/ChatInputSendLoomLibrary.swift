import Cocoa
import TGUIKit
import AppAnalytics
import LoomCore
import LoomTelegram

enum ChatInputSendLoomLibrary {
    typealias Part = ChatInputSendClusterLoomHost.Part

    static func make(_ provider: @escaping () -> ChatInputSendProvider?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputSend])
        func target(_ args: [Value]) -> (provider: ChatInputSendProvider, part: Part)? {
            guard let provider = provider(), let name = args.first?.asString, let part = ChatInputSendClusterLoomHost.part(named: name) else { return nil }
            return (provider, part)
        }
        libraries.implementAction("chatInputSend.tap") { args, _ in
            guard let hit = target(args), hit.part == hit.provider.active else { return }
            let provider = hit.provider
            let chatInteraction = provider.chatInteraction
            switch hit.part {
            case .send:
                guard provider.state.isSendEnabled else { return }
                ChatInputSendModel.activateSend(chatInteraction, dictating: provider.isDictating)
            case .paid:
                ChatInputSendModel.activateSend(chatInteraction, dictating: provider.isDictating)
            case .voice:
                provider.suppressDrag = false
                guard ChatInputSendModel.toggleRecordMode(chatInteraction) else { return }
                provider.updateVoiceIcon(animated: true)
                if let anchor = provider.actionAnchor(for: .voice) {
                    ChatInputSendModel.showRecordModeTooltip(anchor: anchor)
                }
            case .stop:
                ChatInputSendModel.stop(chatInteraction)
            case .cancel, .progress:
                ChatInputSendModel.cancelInline(chatInteraction)
            case .slow:
                if let anchor = provider.actionAnchor(for: .slow) {
                    ChatInputSendModel.slowModeTap(chatInteraction, anchor: anchor)
                }
            }
        }
        libraries.implementAction("chatInputSend.long") { args, _ in
            guard let hit = target(args) else { return }
            let provider = hit.provider
            switch hit.part {
            case .send:
                guard provider.active == .send else { return }
                showSendMenu(provider, event: nil, atPointer: true)
            case .voice:
                guard provider.active == .voice else { return }
                provider.suppressDrag = true
                provider.glassDrag.drag(0, 0, true)
                provider.chatInteraction.startRecordingObserved(false, provider.actionAnchor(for: .voice) ?? provider.view, via: .longPress)
            default:
                break
            }
        }
        libraries.implementAction("chatInputSend.menu") { args, _ in
            guard let hit = target(args), hit.part == hit.provider.active else { return }
            let provider = hit.provider
            switch hit.part {
            case .send:
                showSendMenu(provider, event: provider.screen.menuEvent, atPointer: false)
            case .voice:
                guard let menu = provider.chatInteraction.voiceTranscription?.languageMenu(), let anchor = provider.actionAnchor(for: .voice), let event = ChatInputSendModel.menuEvent(provider.screen.menuEvent, anchor: anchor, atPointer: false) else { return }
                AppMenu.show(menu: menu, event: event, for: anchor)
            default:
                break
            }
        }
        libraries.implementAction("chatInputSend.hover") { args, _ in
            guard let hit = target(args), args.count > 1, args[1].isTruthy, hit.part == hit.provider.active else { return }
            let provider = hit.provider
            let text: String?
            switch hit.part {
            case .voice:
                text = ChatInputSendModel.voiceTooltip(provider.chatInteraction)
            case .send:
                text = ChatInputSendModel.sendTooltip(dictating: provider.isDictating)
            default:
                text = nil
            }
            guard let text, !text.isEmpty, let anchor = provider.actionAnchor(for: hit.part) else { return }
            tooltip(for: anchor, text: text, alignment: .left)
        }
        libraries.implementAction("chatInputSend.drag") { args, _ in
            guard let hit = target(args), hit.part == .voice || hit.part == .stop else { return }
            let provider = hit.provider
            let dx = CGFloat(args.count > 1 ? args[1].asDouble ?? 0 : 0)
            let dy = CGFloat(args.count > 2 ? args[2].asDouble ?? 0 : 0)
            let ended = args.count > 3 && args[3].isTruthy
            if provider.suppressDrag {
                if ended {
                    provider.suppressDrag = false
                }
                return
            }
            if ended {
                provider.glassDrag.drag(dx, dy, true)
                return
            }
            guard hit.part == provider.active else { return }
            provider.glassDragPart = hit.part
            provider.glassDrag.drag(dx, dy, false)
        }
        libraries.implementAction("chatInputSend.record") { _, _ in
            provider()?.chatInteraction.startRecordingObserved(true, nil, via: nil)
        }
        return libraries
    }

    private static func showSendMenu(_ provider: ChatInputSendProvider, event: NSEvent?, atPointer: Bool) {
        guard let anchor = provider.actionAnchor(for: .send), let event = ChatInputSendModel.menuEvent(event, anchor: anchor, atPointer: atPointer) else { return }
        ChatInputSendModel.showSendMenu(provider.chatInteraction, dictating: provider.isDictating, event: event, anchor: anchor)
    }
}
