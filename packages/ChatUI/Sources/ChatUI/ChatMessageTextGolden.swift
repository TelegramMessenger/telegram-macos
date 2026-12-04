#if DEBUG
import Cocoa
import Postbox
import TelegramCore
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme
import MessageTextUtils
import InlineStickerLayer
import TelegramMediaUtils

public enum ChatMessageTextGoldenLab {
    private static var didStart = false

    @discardableResult
    public static func startIfRequested(context: any AccountContextProtocol, outputDirectory: URL) -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard !didStart, let index = arguments.firstIndex(of: "-ChatMessageTextGolden"), index + 1 < arguments.count else {
            return false
        }
        didStart = true
        let label = arguments[index + 1]
        let reps = arguments.firstIndex(of: "-ChatMessageTextGoldenReps").flatMap { $0 + 1 < arguments.count ? Int(arguments[$0 + 1]) : nil } ?? 5
        _ = (context.account.postbox.transaction { transaction -> [Message] in
            let peers = transaction.getTopChatListEntries(groupId: .root, count: 160) + transaction.getTopChatListEntries(groupId: Namespaces.PeerGroup.archive, count: 40)
            var messages: [Message] = []
            for peer in peers {
                transaction.scanTopMessages(peerId: peer.peerId, namespace: Namespaces.Message.Cloud, limit: 60) { message in
                    if !message.text.isEmpty {
                        messages.append(message)
                    }
                    return true
                }
            }
            return messages
        } |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { messages in
            let result = ChatMessageTextGolden.run(context: context, messages: messages, reps: reps)
            try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            try? result.texts.joined(separator: "\n").appending("\n").write(to: outputDirectory.appendingPathComponent("chat-message-text-texts-\(label).txt"), atomically: true, encoding: .utf8)
            try? result.timings.joined(separator: "\n").appending("\n").write(to: outputDirectory.appendingPathComponent("chat-message-text-perf-\(label).txt"), atomically: true, encoding: .utf8)
            try? result.lines.joined(separator: "\n").appending("\n").write(to: outputDirectory.appendingPathComponent("chat-message-text-golden-\(label).txt"), atomically: true, encoding: .utf8)
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        })
        return true
    }
}

enum ChatMessageTextGolden {
    struct Result {
        var lines: [String] = []
        var texts: [String] = []
        var timings: [String] = []
    }

    private static let masks: [(String, String)] = [
        (#"TextViewBlockQuoteData\{id=n-?[0-9]+"#, "TextViewBlockQuoteData{id=*"),
        (#"fileId=n-?[0-9]+,file=Optional<TelegramMediaFile>\{some"#, "fileId=local,file=Optional<TelegramMediaFile>{some")
    ]

    static func entities(_ message: Message, context: any AccountContextProtocol, bubbled: Bool) -> NSAttributedString {
        let isIncoming = message.isIncoming(context.account, bubbled)
        return ChatMessageEntities.applyMessageEntities(with: message.attributes, for: message.text, message: message, context: context, fontSize: 13, openInfo: { _, _, _, _ in }, textColor: theme.chat.textColor(isIncoming, bubbled), linkColor: theme.chat.linkColor(isIncoming, bubbled), monospacedPre: theme.chat.monospacedPreColor(isIncoming, bubbled), monospacedCode: theme.chat.monospacedCodeColor(isIncoming, bubbled), mediaDuration: ChatMessageTimecode.mediaDuration(for: message), blockColor: theme.chat.blockColor(context.peerNameColors, message: message, isIncoming: isIncoming, bubbled: bubbled), isDark: theme.colors.isDark, bubbled: bubbled, codeSyntaxData: [:], loadCodeSyntax: { _, _, _, _, _ in }, openPhoneNumber: { _ in }, openTonAddress: { _ in })
    }

    static func finish(_ string: NSAttributedString, message: Message) -> NSMutableAttributedString {
        let copy = string.mutableCopy() as! NSMutableAttributedString
        if LockdownContentPolicy.restricts(message) {
            copy.removeAttribute(TextInputAttributes.customEmoji, range: copy.range)
        } else {
            InlineStickerItem.apply(to: copy, associatedMedia: message.associatedMedia)
        }
        copy.removeWhitespaceFromQuoteAttribute()
        return copy
    }

    static func run(context: any AccountContextProtocol, messages: [Message], reps: Int) -> Result {
        var result = Result()
        func record(_ key: String, _ text: String) {
            var text = text
            for (pattern, replacement) in masks {
                text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
            }
            result.lines.append("\(key) \(MessageTextGolden.digest(text))")
            result.texts.append("\(key) \(text)")
        }
        for message in messages {
            for bubbled in [true, false] {
                let key = "\(message.id.peerId.toInt64()) \(message.id.id) \(bubbled ? "bubble" : "list")"
                let entities = entities(message, context: context, bubbled: bubbled)
                record("entities \(key)", MessageTextGolden.describe(entities))
                record("finished \(key)", MessageTextGolden.describe(finish(entities, message: message)))
            }
        }
        result.lines.append("counts messages=\(messages.count) entities=\(messages.reduce(0) { $0 + ($1.textEntitiesAttribute?.entities.count ?? 0) })")

        let arguments = ProcessInfo.processInfo.arguments
        let only = arguments.firstIndex(of: "-ChatMessageTextGoldenOnly").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        func time(_ name: String, _ body: () -> Void) {
            if let only, only != name {
                return
            }
            var best = Double.infinity
            for _ in 0 ..< reps {
                let start = CACurrentMediaTime()
                body()
                best = min(best, CACurrentMediaTime() - start)
            }
            result.timings.append(String(format: "%@ %.3f", name, best * 1000))
        }
        time("entities") {
            for message in messages {
                _ = entities(message, context: context, bubbled: true)
            }
        }
        let prepared = messages.map { (entities($0, context: context, bubbled: true), $0) }
        time("finish") {
            for (string, message) in prepared {
                _ = finish(string, message: message)
            }
        }
        time("lockdown") {
            for message in messages {
                _ = LockdownContentPolicy.restricts(message)
            }
        }
        return result
    }
}
#endif
