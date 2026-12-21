import Cocoa
import ChatCore
import ChatInputPanel
import InputDataUI
import InputTextView
import InputView
import LoomUI
import TelegramContext
import TelegramTheme
import LoomAppKit

public enum ChatOpenWarmup {
    private static let launchDelay: TimeInterval = 1
    private static let stepInterval: TimeInterval = 0.016
    private static let decoding = DispatchQueue(label: "chat.open.warmup", qos: .utility)
    private static var started = false
    private static var pending: [() -> Void] = []
    private static var retained: AnyObject?

    private static let inputParts = ["chat.input", ChatInputDocumentKinds.recordingPanelID, "chat.input.fieldbuttons", "chat.input.sendcluster", "chat.input.iconbutton", "chat.input.accessory"]
    private static let iconGroups = 9

    private static var documents: [LoomScreenSource] {
        let input = ChatInputPanelBundle.bundle
        let core = ChatCoreBundle.bundle
        return inputParts.map { .bundled(id: $0, bundle: input) } + [
            .bundled(id: "chat.header.stack", bundle: core),
            .bundled(id: "chat.history.metrics", bundle: core),
            .bundled(id: "chat.history.list.drawn", bundle: .module),
            .bundled(id: "chat.history.separator.layout", bundle: .module),
            .bundled(id: "chat.screen", bundle: .module),
            .bundled(id: "chat.screen.chrome", bundle: .module),
        ]
    }

    public static func start(context: any AccountContextProtocol) {
        guard !started else { return }
        started = true
        let environment = (context as? LoomUIContextProviding)?.loomUI
        let sources = documents
        RunLoop.main.add(Timer(timeInterval: launchDelay, repeats: false) { _ in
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
        RunLoop.main.add(Timer(timeInterval: stepInterval, repeats: false) { _ in runNext() }, forMode: .default)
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
            {
                let storage = NSTextStorage(string: " ")
                let layout = NSLayoutManager()
                let container = NSTextContainer(size: NSMakeSize(100, 100))
                storage.addLayoutManager(layout)
                layout.addTextContainer(container)
                layout.ensureLayout(for: container)
            },
            { retained = NSTextView(frame: NSMakeRect(0, 0, 100, 40)) },
            { (retained as? NSTextView)?.isRichText = false },
            { retained = nil },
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
        for group in 0 ..< iconGroups {
            steps.append { warmIcons(group, theme: theme) }
        }
        return steps
    }

    private static func warmIcons(_ group: Int, theme: TelegramPresentationTheme) {
        let icons = theme.icons
        switch group {
        case 0:
            _ = icons[.chat_header_back]
            _ = icons[.chat_header_search]
        case 1:
            _ = icons[.chat_header_actions]
            _ = icons[.chat_header_done]
        case 2:
            _ = icons[.chat_header_call]
            _ = icons[.chat_header_voice_call]
        case 3:
            _ = icons[.chat_header_translate]
            _ = icons[.chat_header_translate_actions]
        case 4:
            _ = icons[.chat_header_bot_settings]
            _ = icons[.chat_header_dismiss]
        case 5:
            _ = icons[.chatEntertainment]
            _ = icons[.chat_input_attach]
        case 6:
            _ = icons[.chat_input_ai]
        case 7:
            _ = icons[.chatInlineDismiss]
        default:
            _ = icons[.send_message_large]
            _ = TelegramThemeHooks.shared.image(.iconMonoforumToggle)
        }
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
