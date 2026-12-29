import Foundation
import TelegramCore
import LoomCore
import MessageTypes
import FoundationUtils
import Strings

public struct ChatMessageAccessibility {
    public struct PollOption {
        public let text: String
        public let selected: Bool
        public let percent: Int?

        public init(text: String, selected: Bool, percent: Int?) {
            self.text = text
            self.selected = selected
            self.percent = percent
        }
    }

    public enum Kind {
        case text(String)
        case photo
        case video(duration: Int?)
        case voice(duration: Int?)
        case roundVideo(duration: Int?)
        case music(title: String?, performer: String?, duration: Int?)
        case file(name: String?, size: Int64?)
        case sticker(emoji: String?)
        case animatedSticker(emoji: String?)
        case contact(name: String, phones: [String], organization: String?)
        case poll(question: String, anonymous: Bool, quiz: Bool = false, options: [PollOption], votes: Int, closed: Bool)
        case linkPreview(text: String, title: String?, description: String?)
        case location(title: String?, address: String?)
        case checklist(title: String, group: Bool, tasks: [(text: String, done: Bool)])
    }

    public enum Status {
        case none
        case sending
        case failed
        case sent(read: Bool, played: Bool?)
    }

    public struct Reply {
        public let authorName: String?
        public let isIncoming: Bool
        public let text: String

        public init(authorName: String?, isIncoming: Bool, text: String) {
            self.authorName = authorName
            self.isIncoming = isIncoming
            self.text = text
        }
    }

    public enum Forward {
        case you
        case from(String)
    }

    public var kind: Kind
    public let isIncoming: Bool
    public let authorName: String?
    public let announceAuthor: Bool
    public let caption: String?
    public let timestamp: Int32?
    public let untilOnline: Bool
    public let status: Status
    public let reply: Reply?
    public let forward: Forward?
    public let isSelected: Bool?
    public let pluralRecipients: Bool
    public let fullDate: ChatMessageFullDate?

    public init(kind: Kind, isIncoming: Bool, authorName: String?, announceAuthor: Bool, caption: String?, timestamp: Int32?, untilOnline: Bool = false, status: Status, reply: Reply? = nil, forward: Forward? = nil, isSelected: Bool? = nil, pluralRecipients: Bool = false, fullDate: ChatMessageFullDate? = nil) {
        self.kind = kind
        self.isIncoming = isIncoming
        self.authorName = authorName
        self.announceAuthor = announceAuthor
        self.caption = caption
        self.timestamp = timestamp
        self.untilOnline = untilOnline
        self.status = status
        self.reply = reply
        self.forward = forward
        self.isSelected = isSelected
        self.pluralRecipients = pluralRecipients
        self.fullDate = fullDate
    }

    public var facts: Value {
        var record: [String: Value] = [
            "kind": .record(LoomRecord(kindFacts)),
            "incoming": .bool(isIncoming),
            "announceAuthor": .bool(announceAuthor),
            "untilOnline": .bool(untilOnline),
            "pluralRecipients": .bool(pluralRecipients)
        ]
        record["author"] = authorName.map(Value.string)
        record["caption"] = caption.map(Value.string)
        record["timestamp"] = timestamp.map { .int(Int($0)) }
        record["selected"] = isSelected.map(Value.bool)
        record["fullDate"] = fullDate?.facts
        switch status {
        case .none:
            break
        case .sending:
            record["status"] = .string("sending")
        case .failed:
            record["status"] = .string("failed")
        case let .sent(read, played):
            record["status"] = .string("sent")
            record["read"] = .bool(read)
            record["played"] = played.map(Value.bool)
        }
        if let reply {
            var facts: [String: Value] = ["incoming": .bool(reply.isIncoming), "text": .string(reply.text)]
            facts["author"] = reply.authorName.map(Value.string)
            record["reply"] = .record(LoomRecord(facts))
        }
        switch forward {
        case .you:
            record["forward"] = .record(["you": .bool(true)])
        case let .from(name):
            record["forward"] = .record(["name": .string(name)])
        case nil:
            break
        }
        return .record(LoomRecord(record))
    }

    private var kindFacts: [String: Value] {
        func optional(_ text: String?) -> Value { text.map(Value.string) ?? .null }
        func seconds(_ duration: Int?) -> Value { duration.map { .int($0) } ?? .null }
        switch kind {
        case let .text(text):
            return ["type": .string("text"), "text": .string(text)]
        case .photo:
            return ["type": .string("photo")]
        case let .video(duration):
            return ["type": .string("video"), "duration": seconds(duration)]
        case let .voice(duration):
            return ["type": .string("voice"), "duration": seconds(duration)]
        case let .roundVideo(duration):
            return ["type": .string("roundVideo"), "duration": seconds(duration)]
        case let .music(title, performer, duration):
            return ["type": .string("music"), "title": optional(title), "performer": optional(performer), "duration": seconds(duration)]
        case let .file(name, size):
            return ["type": .string("file"), "name": optional(name), "size": size.map { .int(Int($0)) } ?? .null]
        case let .sticker(emoji):
            return ["type": .string("sticker"), "emoji": optional(emoji)]
        case let .animatedSticker(emoji):
            return ["type": .string("animatedSticker"), "emoji": optional(emoji)]
        case let .contact(name, phones, organization):
            return ["type": .string("contact"), "name": .string(name), "phones": .list(phones.map(Value.string)), "organization": optional(organization)]
        case let .poll(question, anonymous, quiz, options, votes, closed):
            let options: [Value] = options.map { option in
                .record(["text": .string(option.text), "selected": .bool(option.selected), "percent": option.percent.map { .int($0) } ?? .null])
            }
            return ["type": .string("poll"), "question": .string(question), "anonymous": .bool(anonymous), "quiz": .bool(quiz), "options": .list(options),
                    "votes": .int(votes), "closed": .bool(closed)]
        case let .linkPreview(text, title, description):
            return ["type": .string("linkPreview"), "text": .string(text), "title": optional(title), "description": optional(description)]
        case let .location(title, address):
            return ["type": .string("location"), "title": optional(title), "address": optional(address)]
        case let .checklist(title, group, tasks):
            return ["type": .string("checklist"), "title": .string(title), "group": .bool(group), "tasks": .list(tasks.map { .record(["text": .string($0.text), "done": .bool($0.done)]) })]
        }
    }
}

public extension ChatMessageAccessibility {
    static func kind(for message: EngineRawMessage, revealed: Bool = false) -> Kind {
        for media in message.media {
            if media is TelegramMediaImage {
                return .photo
            }
            if let file = media as? TelegramMediaFile {
                if file.isAnimatedSticker {
                    return .animatedSticker(emoji: file.stickerDisplayText)
                }
                if file.isSticker {
                    return .sticker(emoji: file.stickerDisplayText)
                }
                for case let .Audio(isVoice, duration, title, performer, _) in file.attributes {
                    return isVoice ? .voice(duration: duration) : .music(title: title, performer: performer, duration: duration)
                }
                if file.isInstantVideo {
                    return .roundVideo(duration: file.accessibilityDuration)
                }
                if file.isVideo {
                    return .video(duration: file.accessibilityDuration)
                }
                return .file(name: file.fileName, size: file.size)
            }
            if let map = media as? TelegramMediaMap {
                return .location(title: map.venue?.title, address: map.venue?.address)
            }
            if let todo = media as? TelegramMediaTodo {
                return .checklist(title: spokenText((todo.text, todo.textEntities)), group: todo.flags.contains(.othersCanComplete), tasks: todo.items.map { item in
                    (spokenText((item.text, item.entities)), todo.completions.contains { $0.id == item.id })
                })
            }
            if let contact = media as? TelegramMediaContact {
                let name = [contact.firstName, contact.lastName].filter { !$0.isEmpty }.joined(separator: " ")
                return .contact(name: name, phones: contact.phoneNumber.isEmpty ? [] : [contact.phoneNumber], organization: nil)
            }
            if let poll = media as? TelegramMediaPoll {
                let voters = poll.results.voters ?? []
                let total = Int(poll.results.totalVoters ?? 0)
                let voted = voters.contains(where: { $0.selected })
                let entries = poll.options.map { option in voters.first(where: { $0.opaqueIdentifier == option.opaqueIdentifier }) }
                let percents = countNicePercent(votes: entries.map { Int($0?.count ?? 0) }, total: total)
                let shown = (voted || poll.isClosed) && !(poll.hideResultsUntilClose && !poll.isClosed) && total > 0
                let options = zip(poll.options, entries).enumerated().map { index, pair -> PollOption in
                    let percent = shown && pair.1?.count != nil ? percents[index] : nil
                    return PollOption(text: pair.0.text, selected: pair.1?.selected ?? false, percent: percent)
                }
                return .poll(question: poll.text, anonymous: poll.publicity == .anonymous, quiz: { if case .quiz = poll.kind { true } else { false } }(), options: options, votes: total, closed: poll.isClosed)
            }
            if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
                return .linkPreview(text: spokenText(message.shownText, revealed: revealed), title: content.title ?? content.websiteName, description: content.text)
            }
        }
        return .text(spokenText(message.shownText, revealed: revealed))
    }

    static func caption(for message: EngineRawMessage, kind: Kind, revealed: Bool = false) -> String? {
        switch kind {
        case .text, .linkPreview, .poll, .contact:
            return nil
        default:
            return message.text.isEmpty ? nil : spokenText(message.shownText, revealed: revealed)
        }
    }

    private static func spokenText(_ shown: (text: String, entities: [MessageTextEntity]), revealed: Bool = false) -> String {
        let text = NSMutableString(string: shown.text)
        let covered = revealed ? [] : shown.entities.filter { $0.type == .Spoiler }.flatMap { $0.range.clamped(to: 0 ..< text.length) }
        for range in IndexSet(covered).rangeView.reversed() {
            text.replaceCharacters(in: NSRange(location: range.lowerBound, length: range.count), with: "\u{FFFC}")
        }
        return text as String
    }

    static func isConsumable(_ kind: Kind) -> Bool {
        switch kind {
        case .voice, .roundVideo:
            return true
        default:
            return false
        }
    }
}

private extension TelegramMediaFile {
    var accessibilityDuration: Int? {
        for case let .Video(duration, _, _, _, _, _, _) in attributes {
            return duration.wholeSeconds
        }
        return nil
    }

    var stickerDisplayText: String? {
        for case let .Sticker(displayText, _, _) in attributes {
            return displayText
        }
        return nil
    }
}
