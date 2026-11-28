import Foundation

public final class TelegramBotReplyStream {
    public enum Phase: Equatable {
        case streaming
        case halted
        case done
    }

    struct Posted: Equatable {
        let id: Int64
        var source: String?
        var shown: TelegramBotFormatted

        var text: String {
            return shown.text
        }
    }

    public static let firstDelay: TimeInterval = 0.6
    public static let firstLength = 40
    public static let editInterval: TimeInterval = 1.2
    public static let tick: TimeInterval = 0.3
    public static let retries = 2
    public static let longestWait: TimeInterval = 30
    public static let draftRefresh: TimeInterval = 20
    public static let stoppedNote = CoreL10n.tr("telegramBotStream.stopped") //TODOLANG
    public static let emptyReply = CoreL10n.tr("telegramBotStream.no.reply") //TODOLANG

    private let api: TelegramBotAPI
    private let chat: Int64
    private let journal: Journal
    private let now: () -> Date
    private let sleep: (TimeInterval) -> Void
    private let limit: Int
    private let allowed: () -> Bool
    private let thinking: Bool
    private let rich: Bool
    private let draftId = Int64.random(in: 1 ... Int64(Int32.max))
    private var drafts = TelegramBotThinking.Draft.rich
    private var steps: [String] = []
    private var draftSteps: [String]?
    private var lastDraft: Date?
    public private(set) var phase = Phase.streaming
    private(set) var messages: [Posted] = []
    private var sealed = 0
    private var pending = ""
    private var firstText: Date?
    private var lastWrite: Date?
    private var holdUntil: Date?

    public init(api: TelegramBotAPI, chat: Int64, journal: Journal, now: @escaping () -> Date = Date.init, sleep: @escaping (TimeInterval) -> Void = Thread.sleep(forTimeInterval:), limit: Int = TelegramBotReply.limit, thinking: Bool = false, rich: Bool = false, allowed: @escaping () -> Bool = { true }) {
        self.api = api
        self.chat = chat
        self.journal = journal
        self.now = now
        self.sleep = sleep
        self.limit = limit
        self.allowed = allowed
        self.thinking = thinking
        self.rich = rich
    }

    private var live: Posted? {
        return sealed < messages.count ? messages[messages.count - 1] : nil
    }

    public func append(_ delta: String) {
        guard phase != .done, !delta.isEmpty else { return }
        pending += delta
        if firstText == nil, delta.contains(where: { !$0.isWhitespace }) {
            firstText = now()
        }
        pump()
    }

    public func note(_ step: String) {
        let line = step.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard phase == .streaming, !line.isEmpty, steps.last != line else { return }
        steps.append(String(line.prefix(120)))
        if steps.count > TelegramBotThinking.shownSteps {
            steps.removeFirst(steps.count - TelegramBotThinking.shownSteps)
        }
        pump()
    }

    private var isThinking: Bool {
        return thinking && (messages.isEmpty || (messages.count == 1 && messages[0].source == nil))
    }

    public func pump() {
        guard phase == .streaming else { return }
        let moment = now()
        if let holdUntil, moment < holdUntil {
            return
        }
        let body = pending.drop { $0.isWhitespace }
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let early = messages.allSatisfy { $0.source == nil } && text.count < TelegramBotReplyStream.firstLength && firstText.map { moment.timeIntervalSince($0) < TelegramBotReplyStream.firstDelay } ?? true
        if isThinking, text.isEmpty || early {
            think(moment)
            return
        }
        if let lastWrite, moment.timeIntervalSince(lastWrite) < TelegramBotReplyStream.editInterval {
            return
        }
        if let piece = TelegramBotMarkdown.cut(body, limit: limit) {
            let writes = live?.source != piece.head
            if writes, !show(piece.head) {
                return
            }
            sealed = messages.count
            pending = String(piece.rest)
            if !writes {
                pump()
            }
            return
        }
        guard !text.isEmpty, text != live?.source, !early else { return }
        show(text)
    }

    private func think(_ moment: Date) {
        if drafts != .off {
            if let lastDraft, moment.timeIntervalSince(lastDraft) < (draftSteps == steps ? TelegramBotReplyStream.draftRefresh : TelegramBotReplyStream.editInterval) {
                return
            }
            guard allowed() else {
                phase = .done
                return
            }
            lastDraft = moment
            while drafts != .off {
                let result = drafts == .rich ? api.sendRichMessageDraft(chat: chat, draft: draftId, blocks: TelegramBotThinking.blocks(steps)) : api.sendMessageDraft(chat: chat, draft: draftId, formatted: TelegramBotThinking.draft(steps))
                switch result {
                case .success:
                    draftSteps = steps
                    return
                case let .failure(error):
                    if let retryAfter = error.retryAfter {
                        lastDraft = moment.addingTimeInterval(retryAfter)
                        return
                    }
                    switch error {
                    case .network, .server, .conflict, .cancelled:
                        return
                    default:
                        break
                    }
                    let next: TelegramBotThinking.Draft = drafts == .rich ? .plain : .off
                    journal.log("telegram-bot", "couldn't show the thinking \(drafts == .rich ? "rich draft" : "draft"); it shows as \(next == .plain ? "a plain draft" : "a message") instead: \(error.description)")
                    drafts = next
                }
            }
        }
        if let lastWrite, moment.timeIntervalSince(lastWrite) < TelegramBotReplyStream.editInterval {
            return
        }
        let content = TelegramBotThinking.message(steps)
        guard live?.shown != content else { return }
        show(content, source: nil)
    }

    public func finish(_ reply: String) {
        if rich, phase != .done, TelegramBotMarkdown.wantsRich(reply, limit: limit), let markdown = TelegramBotMarkdown.richMarkdown(reply), sendRich(markdown) {
            return
        }
        let parts = TelegramBotReplyStream.parts(reply, limit: limit)
        settle(parts.isEmpty ? [TelegramBotFormatted(TelegramBotReplyStream.emptyReply)] : parts)
    }

    public func stop(_ note: String) {
        let text = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = messages.prefix(sealed).filter { $0.source != nil }.map(\.shown)
        var ending = TelegramBotTextBuilder()
        if !text.isEmpty {
            ending.append(TelegramBotMarkdown.render(text))
            ending.append("\n\n")
        }
        ending.append(note)
        settle(kept + ending.formatted.split(limit: limit))
    }

    public static func parts(_ reply: String, limit: Int = TelegramBotReply.limit) -> [TelegramBotFormatted] {
        return TelegramBotMarkdown.render(reply.trimmingCharacters(in: .whitespacesAndNewlines)).split(limit: limit)
    }

    private func sendRich(_ markdown: String) -> Bool {
        guard allowed() else { return false }
        if let holdUntil, holdUntil > now() {
            sleep(min(holdUntil.timeIntervalSince(now()), TelegramBotReplyStream.longestWait))
            self.holdUntil = nil
        }
        if case let .failure(error) = retrying({ api.sendRichMessage(chat: chat, markdown: markdown) }) {
            journal.log("telegram-bot", "couldn't send the answer as a rich message; it goes as plain messages: \(error.description)")
            return false
        }
        phase = .done
        for stale in messages {
            guard allowed() else { return true }
            if case let .failure(error) = retrying({ api.deleteMessage(chat: chat, message: stale.id) }) {
                journal.log("telegram-bot", "couldn't remove a streamed message the rich answer replaced: \(error.description)")
            }
        }
        return true
    }

    public func drop() {
        phase = .done
    }

    @discardableResult
    private func show(_ text: String) -> Bool {
        return show(TelegramBotMarkdown.render(text), source: text)
    }

    @discardableResult
    private func show(_ content: TelegramBotFormatted, source: String?) -> Bool {
        guard allowed() else {
            phase = .done
            return false
        }
        let moment = now()
        lastWrite = moment
        let result: Result<Int64?, TelegramBotAPIError>
        let shown = content.text.utf16.count > limit ? content.split(limit: limit).first ?? content : content
        if let live {
            result = api.editMessageText(chat: chat, message: live.id, formatted: shown).map { nil }
        } else {
            result = api.sendMessage(chat: chat, formatted: shown).map { $0 }
        }
        switch result {
        case let .success(id):
            if let id {
                messages.append(Posted(id: id, source: source, shown: shown))
            } else {
                messages[messages.count - 1].source = source
                messages[messages.count - 1].shown = shown
            }
            return true
        case let .failure(error):
            if let retryAfter = error.retryAfter {
                holdUntil = moment.addingTimeInterval(retryAfter)
            } else if case .refused = error {
                phase = .halted
            } else if case .unauthorized = error {
                phase = .halted
            }
            journal.log("telegram-bot", "couldn't update the streamed answer\(phase == .halted ? "; the rest comes with the final answer" : ""): \(error.description)")
            return false
        }
    }

    private func settle(_ parts: [TelegramBotFormatted]) {
        guard phase != .done else { return }
        phase = .done
        guard allowed() else { return }
        if let holdUntil, holdUntil > now() {
            sleep(min(holdUntil.timeIntervalSince(now()), TelegramBotReplyStream.longestWait))
        }
        let shared = min(parts.count, messages.count)
        var index = 0
        while index < shared {
            if messages[index].shown != parts[index] {
                guard allowed() else { return }
                guard case .success = retrying({ api.editMessageText(chat: chat, message: messages[index].id, formatted: parts[index]) }) else { break }
                messages[index].shown = parts[index]
            }
            index += 1
        }
        for stale in messages[min(messages.count, index < shared ? index + 1 : index)...] {
            guard allowed() else { return }
            if case let .failure(error) = retrying({ api.deleteMessage(chat: chat, message: stale.id) }) {
                journal.log("telegram-bot", "couldn't remove a streamed message the final answer replaced: \(error.description)")
            }
        }
        for part in parts[index...] {
            guard allowed() else { return }
            if case let .failure(error) = retrying({ api.sendMessage(chat: chat, formatted: part) }) {
                journal.log("telegram-bot", "couldn't send a message: \(error.description)")
                return
            }
        }
    }

    private func retrying<Value>(_ call: () -> Result<Value, TelegramBotAPIError>) -> Result<Value, TelegramBotAPIError> {
        var attempt = 0
        while true {
            let result = call()
            if case let .failure(error) = result, let wait = error.retryAfter, attempt < TelegramBotReplyStream.retries {
                attempt += 1
                sleep(min(wait, TelegramBotReplyStream.longestWait))
                continue
            }
            return result
        }
    }
}
