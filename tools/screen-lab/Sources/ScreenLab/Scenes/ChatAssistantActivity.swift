import AppKit
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import InputDataUI
import InputView
import LoomCompiler
import LoomUI
import LoomWidgets
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit

private final class AssistantActivityContents: ChatCustomContentsProtocol {
    let kind: ChatCustomContentsKind = .aiAssistant(title: "Комментаторская", status: "online")
    let messageLimit: Int? = nil
    var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in }
    let messages: [Message]
    let activities: [MessageId: ChatCustomActivity]
    let thinking: Set<MessageId>
    let streaming: Set<MessageId>
    var loomWidgets: [MessageId: ChatCustomLoomWidget] = [:]

    func loomWidget(_ message: Message) -> ChatCustomLoomWidget? {
        loomWidgets[message.id]
    }

    init(messages: [Message], activities: [MessageId: ChatCustomActivity], thinking: Set<MessageId>, streaming: Set<MessageId>) {
        self.messages = messages
        self.activities = activities
        self.thinking = thinking
        self.streaming = streaming
    }

    var thinkingStatus: String? { "Pondering" }

    func isThinking(_ message: Message) -> Bool {
        thinking.contains(message.id)
    }

    func isStreaming(_ message: Message) -> Bool {
        thinking.contains(message.id) || streaming.contains(message.id)
    }

    var historyView: Signal<(MessageHistoryView, ViewUpdateType), NoError> {
        let entries = messages.map {
            MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false))
        }
        return .single((MessageHistoryView(tag: nil, namespaces: .just(Set([Namespaces.Message.Local])), entries: entries, holeEarlier: false, holeLater: false, isLoading: false), .Initial))
    }

    func activity(_ message: Message) -> ChatCustomActivity? {
        activities[message.id]
    }

    func showsAuthor(_ message: Message) -> Bool {
        message.author?.id == ChatAssistantActivityScene.agent.id
    }

    func widgetRequest(messageId: MessageId, data: String, completion: @escaping (Result<String?, ChatCustomWidgetRequestError>) -> Void) -> Bool {
        print("assistantactivity request id=\(messageId.id) data=\(data)")
        completion(.success(nil))
        return true
    }

    func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> { .single([]) }
    func deleteMessages(ids: [EngineMessage.Id]) {}
    func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool) {}
    func messagesAtIds(_ ids: [MessageId], album: Bool) -> Signal<[Message], NoError> {
        let set = Set(ids)
        return .single(messages.filter { set.contains($0.id) })
    }
    func loadMore() {}
}

enum ChatAssistantActivityScene {
    private static let size = NSSize(width: 640, height: 900)
    static let agent = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(9_990_777_100)), accessHash: nil,
                                    firstName: "Codex", lastName: "Agent", username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil),
                                    restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                    profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    private struct Line {
        let outgoing: Bool
        let text: String
        var activity: ChatCustomActivity? = nil
        var byAgent = false
        var thinking = false
        var streaming = false
        var loom: String? = nil
    }

    static let countdown = """
    state left = 10

    VStack(spacing: 6, alignment: .leading) {
        Text("Timer").font(size: 13, weight: .semibold).color(.secondary)
        Text("\\(left) s").font(size: 32, weight: .bold)
        HStack(spacing: 8) {
            Button("−1") { left = max(0, left - 1) }.id("minus")
            Button("Reset") { left = 10 }.id("reset")
        }
    }.padding(14).fillWidth().background(.surface).cornerRadius(12)
    """

    private static func contents(me: Peer) -> AssistantActivityContents {
        let assistant = ChatListModeScene.assistant
        let now = Int32(Date().timeIntervalSince1970)
        let running = ChatCustomActivity(state: .running, headline: "Sleeping for 10 seconds…", title: "Timer", start: now - 4, end: nil, total: 1,
                                         steps: [.init(icon: "⏱", title: "sleep 10", detail: nil, start: now - 4, end: nil, finished: false)],
                                         canStop: true, canRetry: false, hasDetails: true)
        let done = ChatCustomActivity(state: .done, headline: "Timer finished", title: "Timer", start: now - 70, end: now - 60, total: 1,
                                      steps: [.init(icon: "⏱", title: "sleep 10", detail: nil, start: now - 70, end: now - 60, finished: true, input: "sleep 10", output: "done")],
                                      canStop: false, canRetry: false, hasDetails: true)
        let compaction = ChatCustomActivity(state: .done, headline: "Conversation compacted", title: nil, start: now - 200, end: nil, total: 0, steps: [], canStop: false, canRetry: false,
                                            hasDetails: false, compaction: .init(count: 12, summary: "The user asked for timers.", error: nil, earlier: 12, showsEarlier: false))
        let lines = [
            Line(outgoing: false, text: "", activity: compaction),
            Line(outgoing: true, text: "Привет поставь таймер на 10 сек"),
            Line(outgoing: false, text: "Готово: таймер на 10 секунд сработал."),
            Line(outgoing: false, text: "", activity: done),
            Line(outgoing: true, text: "Поставь таймер на 10 сек"),
            Line(outgoing: false, text: "Ставлю таймер на 10 секунд.", byAgent: true),
            Line(outgoing: false, text: "", activity: running, byAgent: true),
            Line(outgoing: true, text: "А сейчас?"),
            Line(outgoing: false, text: "Thinking…", thinking: true),
            Line(outgoing: true, text: "И ещё раз"),
            Line(outgoing: false, text: "Таймер идёт, осталось пять секунд, потом напишу результат сюда.", streaming: true),
            Line(outgoing: true, text: "Сделай виджет таймера"),
            Line(outgoing: false, text: "", loom: countdown)
        ]
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[assistant.id] = assistant
        peers[me.id] = me
        peers[agent.id] = agent
        var activities: [MessageId: ChatCustomActivity] = [:]
        var thinking = Set<MessageId>()
        var streaming = Set<MessageId>()
        var loomWidgets: [MessageId: ChatCustomLoomWidget] = [:]
        let messages = lines.enumerated().map { index, line -> Message in
            let id = MessageId(peerId: assistant.id, namespace: Namespaces.Message.Local, id: Int32(index + 1))
            var media: [Media] = []
            if let activity = line.activity {
                media.append(TelegramMediaWidget(width: 0, height: 0, payload: Data()))
                activities[id] = activity
            }
            if let source = line.loom {
                media.append(TelegramMediaWidget(width: 0, height: 0, payload: Data()))
                loomWidgets[id] = ChatCustomLoomWidget(source: source, version: 1, state: nil, width: 0, height: 0, canRequest: false)
            }
            if line.thinking { thinking.insert(id) }
            if line.streaming { streaming.insert(id) }
            return Message(stableId: UInt32(5_100_000 + index), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                           timestamp: now - 300 + Int32(index * 20), flags: line.outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [],
                           forwardInfo: nil, author: line.outgoing ? me : line.byAgent ? agent : assistant, text: line.text, attributes: [], media: media, peers: peers,
                           associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let contents = AssistantActivityContents(messages: messages, activities: activities, thinking: thinking, streaming: streaming)
        contents.loomWidgets = loomWidgets
        return contents
    }

    private static func widgetRows(_ rows: [String], _ label: String) {
        for row in rows where row.contains("WidgetItem") {
            print("assistantactivity \(label) \(row.prefix(200))")
        }
    }

    static func run(shots: String?) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        LabAccount.seed([ChatListModeScene.assistant])
        LabAccount.open()
        LabChatHooks.install()
        ChatBubbleCorpus.applyTheme(dark: ProcessInfo.processInfo.environment["SCREENLAB_DARK"] != nil, wallpaper: "gradient", bubbled: false)
        ChatInputUIHooks.install(.placeholder)
        if !ChatHistoryModelHooks.isInstalled { ChatHistoryModelHooks.install(.placeholder) }
        guard let context = LabAccount.context else { return false }
        if let shots { try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true) }
        do {
            let document = try LoomCompiler.compile(countdown, trust: .user, sourceID: LoomWidgetCompiler.sourceID)
            try LoomWidgetCompiler.validate(document)
            LoomWidgetCompiler.shared.seed(countdown, document: document)
            print("assistantactivity loom widget compiled")
        } catch {
            print("assistantactivity loom widget failed: \(error)")
        }

        let window = PerfSide.window(size, index: 0)
        defer { window.close() }
        guard let root = window.contentView else { return false }
        InputDataUIHooks.install(.init(checkSendingAbility: { _ in false }, mainWindow: { [weak window] in window! },
                                       detectExternalURL: { _ in nil }, loomEnvironment: { _ in LabLoom.environment }))
        let rootController = ViewController()
        let navigation = MajorNavigationController(ViewController.self, rootController, window)
        navigation.loadViewIfNeeded(root.bounds)
        navigation.view.frame = root.bounds
        root.addSubview(navigation.view)
        navigation.viewWillAppear(false)
        navigation.viewDidAppear(false)
        Measure.pump(0.5)

        var rows: [String] = []
        let opened = ChatOpenLoomBench.withDrawnChat { () -> Bool in
            let controller = ChatController(context: context, chatLocation: .peer(context.peerId), mode: .customChatContents(contents: contents(me: LabAccount.me)))
            navigation.push(controller, false)
            guard Measure.spin(until: {
                window.displayIfNeeded()
                return navigation.controller === controller && controller.benchmarkFirstHistoryFrameReady
            }, timeout: 30) else {
                print("assistantactivity did not open")
                return false
            }
            widgetRows(controller.benchmarkHistoryRows(), "widget-first")
            Measure.pump(1.5)
            window.displayIfNeeded()
            if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/assistant-activity.png") }
            rows = controller.benchmarkHistoryRows()
            for phase in ["expand", "collapse"] {
                print("assistantactivity motion click \(phase) \(controller.benchmarkActivityClick(4, region: "toggle"))")
                let start = CACurrentMediaTime()
                var shotsLeft: [Double] = [0, 0.1, 0.2, 0.3]
                var heights: [CGFloat] = []
                var tops: [CGFloat] = []
                var worst: CGFloat = 0
                while CACurrentMediaTime() - start < 0.36 {
                    let elapsed = CACurrentMediaTime() - start
                    if let sample = controller.benchmarkActivityMotion(4) {
                        heights.append(sample.height)
                        tops.append(sample.top)
                        worst = max(worst, sample.overlap)
                        print("assistantactivity motion \(phase) t=\(String(format: "%.3f", elapsed)) height=\(Int(sample.height)) overlap=\(Int(sample.overlap)) \(sample.sample)")
                    }
                    if let next = shotsLeft.first, elapsed >= next {
                        shotsLeft.removeFirst()
                        if let shots, let image = Shot.captureOnScreen(window) {
                            let rep = NSBitmapImageRep(cgImage: image)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(shots)/\(phase)-\(Int(next * 1000)).png"))
                        }
                    }
                    Measure.pump(1.0 / 120.0)
                }
                func monotonic(_ values: [CGFloat]) -> Bool {
                    let steps = zip(values, values.dropFirst()).map { $1 - $0 }
                    return steps.allSatisfy { $0 >= -0.5 } || steps.allSatisfy { $0 <= 0.5 }
                }
                let distinct = Set(heights.map { Int($0) }).count
                print("assistantactivity motion \(phase) frames=\(heights.count) distinctHeights=\(distinct) heightMonotonic=\(monotonic(heights)) topMonotonic=\(monotonic(tops)) worstOverlap=\(Int(worst))")
                Measure.pump(0.3)
            }
            let steps: [(id: Int32, region: String, shot: String?)] = [
                (4, "toggle", "done-expanded"), (4, "step.0", "done-step-io"), (7, "header", "running-expanded"),
                (7, "details", nil), (7, "action", nil), (4, "toggle", "done-collapsed")
            ]
            for step in steps {
                print("assistantactivity click id=\(step.id) \(controller.benchmarkActivityClick(step.id, region: step.region))")
                Measure.pump(1.0)
                window.displayIfNeeded()
                if let shots, let shot = step.shot { ChatHistoryScene.render(controller.view, to: "\(shots)/\(shot).png") }
                for row in controller.benchmarkHistoryRows() where row.contains("ChatCompactActivityItem") {
                    print("assistantactivity after-\(step.region) \(row.prefix(260))")
                }
            }
            return true
        }
        for row in rows { print("assistantactivity row \(row)") }
        return opened
    }
}
