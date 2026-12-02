#if DEBUG
import Cocoa
import CommonCrypto
import Postbox
import TelegramCore
import SwiftSignalKit

public enum MessageTextGoldenLab {
    private static var didStart = false

    @discardableResult
    public static func startIfRequested(account: Account, outputDirectory: URL) -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard !didStart, let index = arguments.firstIndex(of: "-MessageTextGolden"), index + 1 < arguments.count else {
            return false
        }
        didStart = true
        let label = arguments[index + 1]
        let reps = arguments.firstIndex(of: "-MessageTextGoldenReps").flatMap { $0 + 1 < arguments.count ? Int(arguments[$0 + 1]) : nil } ?? 5
        _ = (account.postbox.transaction { transaction -> [(RenderedPeer, [Message])] in
            let peers = transaction.getTopChatListEntries(groupId: .root, count: 160) + transaction.getTopChatListEntries(groupId: Namespaces.PeerGroup.archive, count: 40)
            return peers.map { peer in
                var messages: [Message] = []
                transaction.scanTopMessages(peerId: peer.peerId, namespace: Namespaces.Message.Cloud, limit: 60) { message in
                    messages.append(message)
                    return true
                }
                return (peer, messages)
            }
        } |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { chats in
            let result = MessageTextGolden.run(account: account, chats: chats, reps: reps)
            try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            try? result.texts.joined(separator: "\n").appending("\n").write(to: outputDirectory.appendingPathComponent("message-text-texts-\(label).txt"), atomically: true, encoding: .utf8)
            try? result.timings.joined(separator: "\n").appending("\n").write(to: outputDirectory.appendingPathComponent("message-text-perf-\(label).txt"), atomically: true, encoding: .utf8)
            try? result.lines.joined(separator: "\n").appending("\n").write(to: outputDirectory.appendingPathComponent("message-text-golden-\(label).txt"), atomically: true, encoding: .utf8)
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        })
        return true
    }
}

public enum MessageTextGolden {
    private static func describe(_ value: Any, depth: Int = 0) -> String {
        switch value {
        case let font as NSFont:
            return "font(\(font.fontName),\(font.pointSize))"
        case let color as NSColor:
            if let rgb = color.usingColorSpace(.sRGB) {
                return String(format: "rgba(%.4f,%.4f,%.4f,%.4f)", rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent)
            }
            return "color(\(color.colorSpace.localizedName ?? "?"))"
        case let string as String:
            return "\"\(string)\""
        case let number as NSNumber:
            return "n\(number)"
        case let url as URL:
            return "url(\(url.absoluteString))"
        case let data as Data:
            return "data(\(data.count))"
        default:
            let mirror = Mirror(reflecting: value)
            let name = String(describing: type(of: value))
            if depth >= 4 || mirror.children.isEmpty {
                if mirror.displayStyle == .enum || mirror.displayStyle == nil {
                    return "\(name).\(String(describing: value).replacingOccurrences(of: #"0x[0-9a-f]+"#, with: "0x", options: .regularExpression))"
                }
                return name
            }
            let children = mirror.children.map { "\($0.label ?? "_")=\(describe($0.value, depth: depth + 1))" }
            return "\(name){\(children.joined(separator: ","))}"
        }
    }

    public static func describe(_ string: NSAttributedString) -> String {
        var parts: [String] = ["\"\(string.string)\""]
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: []) { attributes, range, _ in
            let sorted = attributes.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue)=\(describe($0.value))" }
            parts.append("[\(range.location),\(range.length)]{\(sorted.joined(separator: ";"))}")
        }
        return parts.joined(separator: " ")
    }

    public static func digest(_ text: String) -> String {
        let data = Array(text.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(data, CC_LONG(data.count), &digest)
        return digest.prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    struct Result {
        var lines: [String] = []
        var texts: [String] = []
        var timings: [String] = []
    }

    static func run(account: Account, chats: [(RenderedPeer, [Message])], reps: Int) -> Result {
        var result = Result()
        func record(_ key: String, _ text: String) {
            let text = text.replacingOccurrences(of: #"fileId=n-?[0-9]+,file=Optional<TelegramMediaFile>\{some"#, with: "fileId=local,file=Optional<TelegramMediaFile>{some", options: .regularExpression)
            result.lines.append("\(key) \(digest(text))")
            result.texts.append("\(key) \(text)")
        }
        let chatListVariants: [(String, Bool, Bool, Bool, Bool)] = [
            ("plain", false, false, false, false),
            ("folder", true, true, false, false),
            ("names", false, true, true, false),
            ("notifications", false, true, false, true)
        ]
        for (peer, messages) in chats {
            let rendered = EngineRenderedPeer(peer)
            for (name, folder, applyUserName, isPremium, notifications) in chatListVariants {
                let text = chatListText(account: account, for: messages.first, renderedPeer: rendered, folder: folder, applyUserName: applyUserName, isPremium: isPremium, notifications: notifications)
                record("chatListText \(peer.peerId.toInt64()) \(messages.first?.id.id ?? 0) \(name)", describe(text))
            }
            for message in messages {
                for (name, type) in [("emoji", MessageTextMediaViewType.emoji), ("text", .text), ("none", .none)] {
                    let (string, spoiled) = pullText(from: message, mediaViewType: type)
                    record("pullText \(message.id.peerId.toInt64()) \(message.id.id) \(name)", "\(string) \(String(describing: spoiled))")
                }
                if message.media.contains(where: { $0 is TelegramMediaAction }) {
                    let (string, entities, media) = serviceMessageText(message, account: account)
                    let entityText = entities.map { "\($0.range)=\(describe($0.type))" }.joined(separator: ",")
                    record("serviceMessageText \(message.id.peerId.toInt64()) \(message.id.id)", "\(string) [\(entityText)] media=\(media.keys.map { "\($0.namespace):\($0.id)" }.sorted())")
                }
            }
        }
        let fixture = ServiceMessageFixture.messages(accountPeerId: account.peerId)
        for (key, message) in fixture {
            for isReplied in [false, true] {
                let (string, entities, media) = serviceMessageText(message, account: account, isReplied: isReplied)
                let entityText = entities.map { "\($0.range)=\(describe($0.type))" }.joined(separator: ",")
                record("fixture.service \(key) \(isReplied ? "replied" : "plain")", "\(string) [\(entityText)] media=\(media.count)")
            }
            if let peer = message.peers[message.id.peerId] {
                let rendered = EngineRenderedPeer(peer: EnginePeer(peer))
                for (name, folder, applyUserName, isPremium, notifications) in chatListVariants {
                    let text = chatListText(account: account, for: message, renderedPeer: rendered, folder: folder, applyUserName: applyUserName, isPremium: isPremium, notifications: notifications)
                    record("fixture.chatList \(key) \(name)", describe(text))
                }
            }
        }
        result.lines.append("counts chats=\(chats.count) messages=\(chats.reduce(0) { $0 + $1.1.count }) service=\(chats.reduce(0) { $0 + $1.1.filter { $0.media.contains { $0 is TelegramMediaAction } }.count })")

        let arguments = ProcessInfo.processInfo.arguments
        let only = arguments.firstIndex(of: "-MessageTextGoldenOnly").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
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
        time("chatListText") {
            for (peer, messages) in chats {
                _ = chatListText(account: account, for: messages.first, renderedPeer: EngineRenderedPeer(peer), applyUserName: true)
            }
        }
        time("pullText") {
            for (_, messages) in chats {
                for message in messages {
                    _ = pullText(from: message)
                }
            }
        }
        time("serviceMessageText") {
            for (_, messages) in chats {
                for message in messages where message.media.contains(where: { $0 is TelegramMediaAction }) {
                    _ = serviceMessageText(message, account: account)
                }
            }
        }
        time("serviceFixture") {
            for (_, message) in fixture {
                _ = serviceMessageText(message, account: account)
            }
        }
        return result
    }
}
#endif
