import Foundation
import ChatCore
import ChatInputPanel
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomUI
import TelegramTheme
import PlatformServices

public enum ChatOpenWarmup {
    private static let decoding = DispatchQueue(label: "chat.open.warmup", qos: .utility)
    private static var started = false
    private static var retained: AnyObject?

    private static let inputParts = [ChatInputDocumentKinds.recordingPanelID, "chat.input.iconbutton", "chat.input.accessory"]
    private static let icons: [[TelegramIconsTheme.Key]] = [
        [.chat_header_back, .chat_header_search], [.chat_header_actions, .chat_header_done], [.chat_header_call, .chat_header_voice_call],
        [.chat_header_translate, .chat_header_translate_actions], [.chat_header_bot_settings, .chat_header_dismiss],
        [.chatEntertainment, .chat_input_attach], [.chat_input_ai], [.chatInlineDismiss], [.send_message_large]
    ]

    public static func start(environment: LoomUIEnvironment, isMoving: @escaping () -> Bool) {
        guard !started else { return }
        started = true
        decoding.async {
            let chat = ["chat.screen", "chat.history.list.drawn", "chat.actions.menu", "chat.avatar.menu", "chat.read.menu"]
            let tools = ["chat.message.menu", "chat.message.menu.presentation", "chat.input.keyboard", "chat.header.search", "chat.header.search-field", "chat.history.separator.layout"]
            let destinations = ["peerinfo.root", "peer.info.page", "settings.root", "settings.general"]
            let panels = ["chatlist.search", "chatlist.search-field", "chatlist.search-tabs", "gallery.controls", "gallery.chrome", "gallery.navigation",
                          "gallery.image.progress", "entertainment.panel", "entertainment.emojies", "entertainment.stickers"]
            func local(_ id: String) -> LoomScreenSource { .bundled(id: id, bundle: .module) }
            let parts = (inputParts + ["chat.history.metrics"]).map { LoomScreenSource.bundled(id: $0, bundle: ChatCoreBundle.bundle) }
            var images: [[String]] = []
            LoomModals.readOpening(chat.map(local) + destinations.compactMap(LoomScreenRegistry.bundledSource),
                                   additional: parts + tools.map(local) + panels.compactMap(LoomScreenRegistry.bundledSource)) { document in
                _ = LoomRustSession(document: document, trust: .app)
                let names = LoomThemeImages.names(in: document)
                if !names.isEmpty { images.append(names) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [images] in
                schedule(steps(images: images, environment: environment)[...], isMoving)
            }
        }
    }

    private static func schedule(_ pending: ArraySlice<() -> Void>, _ isMoving: @escaping () -> Bool) {
        guard let step = pending.first else { return }
        RunLoop.main.add(PlatformTimer.runLoop(after: 0.016, repeats: false) { _ in
            guard !isMoving(), Platform.current.input.pressedMouseButtons == 0 else { return schedule(pending, isMoving) }
            autoreleasepool(invoking: step)
            schedule(pending.dropFirst(), isMoving)
        }, forMode: .default)
    }

    private static func steps(images: [[String]], environment: LoomUIEnvironment) -> [() -> Void] {
        var steps: [() -> Void] = [
            { _ = LoomTypesetter.Text(" ").layoutSize },
            { retained = ChatInputTextView(frame: NSMakeRect(0, 0, 100, 40)) },
            { retained = nil },
            { retained = InputEditingSession(size: NSMakeSize(100, 40)) },
            { retained = nil },
            { _ = ChatHistoryMetrics.current },
        ]
        for id in inputParts { steps.append { _ = ChatInputDocumentKinds.document(id) } }
        steps += images.map { names in {
            let context = environment.tracksTheme ? environment.refreshTheme() : environment.context
            context.theme.prefetchImages?(names)
        } }
        for keys in icons { steps.append { keys.forEach { _ = theme.icons[$0] } } }
        return steps + [{ _ = themeImage(.iconMonoforumToggle) }]
    }
}
