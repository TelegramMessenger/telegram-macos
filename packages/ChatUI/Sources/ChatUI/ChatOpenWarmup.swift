import Foundation
import ChatCore
import ChatInputPanel
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import PlatformServices

public enum ChatOpenWarmup {
    private static let launchDelay: TimeInterval = 1
    private static let stepInterval: TimeInterval = 0.016
    private static let decoding = DispatchQueue(label: "chat.open.warmup", qos: .utility)
    private static var started = false
    private static var pending: [() -> Void] = []
    private static var retained: AnyObject?

    private static let inputParts = [ChatInputDocumentKinds.recordingPanelID, "chat.input.iconbutton", "chat.input.accessory"]
    private static let icons: [[TelegramIconsTheme.Key]] = [
        [.chat_header_back, .chat_header_search], [.chat_header_actions, .chat_header_done], [.chat_header_call, .chat_header_voice_call],
        [.chat_header_translate, .chat_header_translate_actions], [.chat_header_bot_settings, .chat_header_dismiss],
        [.chatEntertainment, .chat_input_attach], [.chat_input_ai], [.chatInlineDismiss], [.send_message_large]
    ]

    private static var documents: [LoomScreenSource] {
        let input = ChatInputPanelBundle.bundle
        let core = ChatCoreBundle.bundle
        return inputParts.map { .bundled(id: $0, bundle: input) } + [
            .bundled(id: "chat.history.metrics", bundle: core),
            .bundled(id: "chat.history.list.drawn", bundle: .module),
            .bundled(id: "chat.history.separator.layout", bundle: .module),
            .bundled(id: "chat.screen", bundle: .module),
        ]
    }

    public static func start(context: any AccountContextProtocol) {
        guard !started else { return }
        started = true
        let environment = (context as? LoomUIContextProviding)?.loomUI
        let sources = documents
        RunLoop.main.add(Timer(fire: Date(timeIntervalSinceNow: launchDelay), interval: launchDelay, repeats: false) { _ in
            decoding.async {
                for source in sources {
                    _ = try? source.bundledDocument()
                }
                DispatchQueue.main.async {
                    pending = steps(sources: sources, environment: environment)
                    runNext()
                }
            }
        }, forMode: .default)
    }

    private static func schedule() {
        RunLoop.main.add(Timer(fire: Date(timeIntervalSinceNow: stepInterval), interval: stepInterval, repeats: false) { _ in runNext() }, forMode: .default)
    }

    private static func runNext() {
        guard !pending.isEmpty else { return }
        guard Platform.current.input.pressedMouseButtons == 0 else { return schedule() }
        let step = pending.removeFirst()
        autoreleasepool(invoking: step)
        if !pending.isEmpty { schedule() }
    }

    private static func steps(sources: [LoomScreenSource], environment: LoomUIEnvironment?) -> [() -> Void] {
        var steps: [() -> Void] = [
            { _ = LoomTypesetter.Text(" ").layoutSize },
            { retained = ScrollView(frame: NSMakeRect(0, 0, 100, 40)) },
            { retained = nil },
            { retained = ChatInputTextView(frame: NSMakeRect(0, 0, 100, 40)) },
            { retained = nil },
            { retained = InputEditingSession(size: NSMakeSize(100, 40)) },
            { retained = nil },
            {
                ChatLoomHistoryList.warmDocument()
                _ = ChatHistoryMetrics.current
            },
        ]
        for id in inputParts {
            steps.append { _ = ChatInputDocumentKinds.document(id) }
        }
        for source in sources {
            steps.append { prefetchImages(source, environment: environment) }
        }
        for keys in icons {
            steps.append { keys.forEach { _ = theme.icons[$0] } }
        }
        return steps + [{ _ = TelegramThemeHooks.shared.image(.iconMonoforumToggle) }]
    }

    private static func prefetchImages(_ source: LoomScreenSource, environment: LoomUIEnvironment?) {
        guard let environment, let document = try? source.bundledDocument() else { return }
        let context = environment.tracksTheme ? environment.refreshTheme() : environment.context
        let names = LoomThemeImages.names(in: document)
        if let prefetch = context.theme.prefetchImages, !names.isEmpty {
            prefetch(names)
        }
    }
}
