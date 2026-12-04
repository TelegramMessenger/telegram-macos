import ImageDecodeXPC
import Foundation
import CommonCrypto
import CryptoKit
import ImageIO
import AVFoundation
import Localization

public struct AIAssistantRecord: Codable, Equatable {
    public struct Voice: Codable, Equatable {
        public var fileName: String
        public var duration: Int
        public var waveform: Data?
        public var size: Int64

        public init(fileName: String, duration: Int, waveform: Data?, size: Int64) {
            self.fileName = fileName
            self.duration = duration
            self.waveform = waveform
            self.size = size
        }
    }

    public struct Widget: Codable, Equatable {
        public var html: String
        public var width: Int32
        public var height: Int32
        public var name: String?
        public var data: String?
        public var io: [String: [String: String]]?
        public var web: String?
        public var pendingWeb: String?
        public var loom: String?
        public var loomVersion: Int?
        public var loomState: String?
        public var project: String?
        public var plugin: [String: String]?
        public var pluginEntry: String?

        public static let maxLoomBytes = 64 * 1024
        public static let maxLoomStateBytes = 16 * 1024
        public static let maxPluginBytes = 384 * 1024
        public static let maxPluginFiles = 64

        private enum CodingKeys: String, CodingKey {
            case html, width, height, name, data, io, web, loom, loomVersion, loomState, project, plugin, pluginEntry
        }

        public var isPlugin: Bool {
            return project != nil
        }

        public static func validProject(_ id: String) -> Bool {
            let parts = id.split(separator: ".", omittingEmptySubsequences: false)
            return id.utf8.count <= 100 && parts.count == 2 && parts[0] == "assistant" && !parts[1].isEmpty &&
                parts[1].utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
        }

        public mutating func attach(project: String, name: String, entry: String, files: [String: String]) -> Bool {
            guard Widget.validProject(project), files[entry] != nil, files.count <= Widget.maxPluginFiles,
                  files.reduce(0, { $0 + $1.key.utf8.count + $1.value.utf8.count }) <= Widget.maxPluginBytes else {
                return false
            }
            self.project = project
            self.plugin = files
            self.pluginEntry = entry
            self.loom = files[entry]
            self.loomVersion = 1
            self.name = nil
            return true
        }

        public init(html: String, width: Int32, height: Int32, name: String? = nil, data: String? = nil) {
            self.html = html
            self.width = width
            self.height = height
            self.name = name
            self.data = data
        }

        public var isWeb: Bool {
            return web != nil || pendingWeb != nil
        }

        public init?(_ object: Any?) {
            guard let object = object as? [String: Any] else {
                return nil
            }
            let html = object["html"] as? String ?? ""
            let hasLoom = (object["loom"] as? String).map { !$0.isEmpty } ?? false
            let project = (object["project"] as? String).flatMap { Widget.validProject($0) ? $0 : nil }
            guard !html.isEmpty || hasLoom || project != nil else {
                return nil
            }
            let width = (object["width"] as? NSNumber)?.int32Value ?? 0
            let height = (object["height"] as? NSNumber)?.int32Value ?? 0
            let name = (object["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            self.init(html: html, width: min(max(width, 0), 600), height: min(max(height, 0), 16_384), name: name)
            if let project {
                self.project = project
                self.name = nil
                return
            }
            if let page = object["web"] as? String, !page.isEmpty, page.utf8.count <= LocalWebWidget.maxBytes {
                self.pendingWeb = page
                self.name = nil
                self.height = LocalWebWidget.height(Int(height == 0 ? LocalWebWidget.defaultHeight : height))
            } else if let loom = object["loom"] as? String, !loom.isEmpty {
                let carriesBytecode = object.keys.contains(where: { $0.lowercased().contains("loomb") || $0.lowercased().contains("bytecode") })
                self.loom = loom.utf8.count <= Widget.maxLoomBytes ? loom : String(decoding: Array(loom.utf8.prefix(Widget.maxLoomBytes + 1)), as: UTF8.self)
                self.loomVersion = carriesBytecode ? 0 : (object["loomVersion"] as? NSNumber)?.intValue ?? 1
                if let state = object["state"] as? [String: Any], JSONSerialization.isValidJSONObject(state),
                   let data = try? JSONSerialization.data(withJSONObject: state), data.count <= Widget.maxLoomStateBytes {
                    self.loomState = String(data: data, encoding: .utf8)
                }
            }
        }
    }

    public struct IncomingFile: Equatable {
        public var name: String
        public var mimeType: String
        public var data: Data
        public var voiceDuration: Int?
        public var waveform: Data?
        private var imageMetadataPrepared = false
        private var imageWidth: Int32?
        private var imageHeight: Int32?

        public var needsImageMetadata: Bool {
            return mimeType.hasPrefix("image/") && !mimeType.contains("svg") && !imageMetadataPrepared
        }

        public func prepareImageMetadata(client: ImageDecodeClient = .shared, completion: @escaping (IncomingFile) -> Void) {
            client.decode(data, options: ImageDecodeOptions(probeOnly: true)) { metadata in
                var result = self
                result.imageMetadataPrepared = true
                if let metadata {
                    result.imageWidth = Int32(exactly: metadata.originalSize.width)
                    result.imageHeight = Int32(exactly: metadata.originalSize.height)
                }
                completion(result)
            }
        }

        public init(name: String, mimeType: String, data: Data, voiceDuration: Int? = nil, waveform: Data? = nil) {
            self.name = name
            self.mimeType = mimeType
            self.data = data
            self.voiceDuration = voiceDuration
            self.waveform = waveform
        }

        public init?(_ value: Any?) {
            guard let object = value as? [String: Any], let data = LocalAgentFileTransfer.bytes(object["data"]), !data.isEmpty else {
                return nil
            }
            let name = ((object["name"] as? String) ?? "") as NSString
            let voice = object["voice"] as? [String: Any]
            let duration = voice.map { max(1, ($0["duration"] as? Int) ?? 1) }
            let waveform = (voice?["waveform"] as? String).flatMap { Data(base64Encoded: $0) }
            self.init(name: name.lastPathComponent.isEmpty ? "file" : name.lastPathComponent, mimeType: (object["mime"] as? String) ?? "application/octet-stream", data: data, voiceDuration: duration, waveform: waveform)
        }

        var pixelSize: (width: Int32, height: Int32)? {
            if imageMetadataPrepared {
                guard let imageWidth, let imageHeight else { return nil }
                return (imageWidth, imageHeight)
            }
            guard mimeType.hasPrefix("image/"), !mimeType.contains("svg"), let source = remoteImageSourceCreateWithData(data as CFData, nil), let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else {
                return nil
            }
            guard let imageWidth = Int32(exactly: width), let imageHeight = Int32(exactly: height) else { return nil }
            return (imageWidth, imageHeight)
        }
    }

    public struct Attachment: Codable, Equatable {
        public var fileName: String
        public var name: String
        public var mimeType: String
        public var size: Int64
        public var width: Int32?
        public var height: Int32?
        public var duration: Double?
        public var thumbnail: String?

        public init(fileName: String, name: String, mimeType: String, size: Int64, width: Int32? = nil, height: Int32? = nil, duration: Double? = nil, thumbnail: String? = nil) {
            self.fileName = fileName
            self.name = name
            self.mimeType = mimeType
            self.size = size
            self.width = width
            self.height = height
            self.duration = duration
            self.thumbnail = thumbnail
        }

        public var isImage: Bool {
            return width != nil && height != nil && duration == nil
        }

        public var isVideo: Bool {
            return width != nil && height != nil && duration != nil
        }

        public static func isVideoName(_ name: String, mimeType: String) -> Bool {
            return mimeType.hasPrefix("video/") || ["mp4", "mov", "m4v"].contains((name as NSString).pathExtension.lowercased())
        }
    }

    public enum Kind: String, Codable {
        case text
        case error
        case summary
    }

    public struct Sender: Codable, Equatable {
        public var agent: Int?
        public var name: String
        public var emoji: String?

        public static let nameLimit = 64

        public init(agent: Int?, name: String, emoji: String? = nil) {
            self.agent = agent
            self.name = name
            self.emoji = emoji
        }

        public init?(_ value: Any?) {
            guard let object = value as? [String: Any], let raw = object["name"] as? String else {
                return nil
            }
            let name = raw.split(whereSeparator: { $0.isNewline || $0 == "\t" }).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else {
                return nil
            }
            self.name = Sender.clipped(name)
            self.agent = Sender.agentId(object["agent"])
            let emoji = (object["emoji"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.emoji = emoji.isEmpty || emoji.count > 2 || emoji.unicodeScalars.count > Sender.emojiScalarLimit ? nil : emoji
        }

        public static let maximumAgentId = 999_999
        static let emojiScalarLimit = 24
        static let scalarsPerCharacter = 8

        public static func agentId(_ value: Any?) -> Int? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
                return nil
            }
            let double = number.doubleValue
            guard double >= 1, double <= Double(maximumAgentId), double == double.rounded() else {
                return nil
            }
            return Int(double)
        }

        public static func clipped(_ name: String) -> String {
            let limit = nameLimit * scalarsPerCharacter
            var kept = ""
            var scalars = 0
            for character in name.prefix(nameLimit) {
                let size = character.unicodeScalars.count
                if scalars + size > limit {
                    if kept.isEmpty {
                        var cut = String.UnicodeScalarView()
                        cut.append(contentsOf: character.unicodeScalars.prefix(limit))
                        kept = String(cut)
                    }
                    break
                }
                scalars += size
                kept.append(character)
            }
            return kept
        }

        public var label: String {
            return emoji.map { "\($0) \(name)" } ?? name
        }

        public var caption: String {
            return L.aiAssistant.historyMessageFrom(label)
        }

        public var context: String {
            return (agent == nil ? "[The user's main assistant asked you this]" : "[\(name), another agent, asked you this]") + "\n"
        }
    }

    public var id: Int32
    public var outgoing: Bool
    public var text: String
    public var date: Int32
    public var kind: Kind
    public var voice: Voice?
    public var widget: Widget?
    public var attachment: Attachment?
    public var replyTo: Int32?
    public var quote: Quote?
    public var speaker: String?
    public var draft: Draft?
    public var agent: Int?
    public var agentName: String?
    public var round: Int?
    public var summary: Bool?
    public var turn: String?
    public var service: Bool?
    public var location: Location?
    public var checklist: Checklist?
    public var sentTo: String?
    public var sender: Sender?
    public var approval: Approval?
    public var composerRevision: UUID?
    public var delivery: Delivery?

    public struct ComposerFile: Codable, Equatable {
        public let name: String
        public let size: Int64
        public let isImage: Bool
        public let duration: Double?
        public let stored: String?
        public let media: Data?

        public init(name: String, size: Int64, isImage: Bool, duration: Double?, stored: String?, media: Data?) {
            self.name = name
            self.size = size
            self.isImage = isImage
            self.duration = duration
            self.stored = stored
            self.media = media
        }
    }

    public struct Delivery: Codable, Equatable {
        public let token: String
        public let order: Int32
        public var typed: String?
        public let plan: Bool
        public let file: ComposerFile?
        public struct NativeQueue: Codable, Equatable {
            public let after: String
            public var turn: String?
            public var change: Change?

            public init(after: String) {
                self.after = after
            }
        }

        public struct Change: Codable, Equatable {
            public let revision: String
            public let text: String?

            public init(text: String?) {
                self.revision = UUID().uuidString.lowercased()
                self.text = text
            }
        }

        public var native: NativeQueue?
        public var attempted: Bool

        public init(token: String, order: Int32, typed: String?, plan: Bool, file: ComposerFile?) {
            self.token = token
            self.order = order
            self.typed = typed
            self.plan = plan
            self.file = file
            self.attempted = false
        }
    }

    public struct Location: Codable, Equatable {
        public var latitude: Double
        public var longitude: Double
        public var title: String?
        public var address: String?

        public init(latitude: Double, longitude: Double, title: String? = nil, address: String? = nil) {
            self.latitude = latitude
            self.longitude = longitude
            self.title = title.flatMap { $0.isEmpty ? nil : $0 }
            self.address = address.flatMap { $0.isEmpty ? nil : $0 }
        }

        public var coordinates: String {
            return String(format: "%.6f, %.6f", latitude, longitude)
        }

        public var context: String {
            var lines = ["[The user shared a location: \(coordinates)"]
            if let title {
                lines.append("Place: \(title)")
            }
            if let address {
                lines.append("Address: \(address)")
            }
            lines.append("Map: https://maps.apple.com/?ll=\(String(format: "%.6f,%.6f", latitude, longitude))]")
            return lines.joined(separator: "\n")
        }

        public var preview: String {
            return title ?? L.aiAssistant.historyLocation
        }
    }

    public struct Checklist: Codable, Equatable {
        public struct Item: Codable, Equatable {
            public var id: Int32
            public var text: String
            public var done: Bool

            public init(id: Int32, text: String, done: Bool) {
                self.id = id
                self.text = text
                self.done = done
            }
        }

        public var title: String
        public var items: [Item]

        public init(title: String, items: [Item]) {
            self.title = title
            self.items = items
        }

        public var markdown: String {
            let lines = items.map { "- [\($0.done ? "x" : " ")] \($0.text)" }
            return ([title.isEmpty ? L.aiAssistant.historyChecklist : L.aiAssistant.historyChecklistTitle(title)] + lines).joined(separator: "\n")
        }

        public var context: String {
            return "[The user shared a checklist:\n\(markdown)]"
        }
    }

    public struct Draft: Codable, Equatable {
        public enum State: String, Codable {
            case pending
            case sent
            case declined
            case expired
            case opened
        }

        public var chat: String
        public var action: String
        public var state: State
        public var peer: Int64?
        public var direct: Bool?
        public var tool: String?
        public var params: String?
        public var scheduled: Bool?

        public init(chat: String, action: String, state: State, peer: Int64? = nil, direct: Bool? = nil, tool: String? = nil, params: String? = nil) {
            self.chat = chat
            self.action = action
            self.state = state
            self.peer = peer
            self.direct = direct
            self.tool = tool
            self.params = params
        }
    }

    public struct Approval: Codable, Equatable {
        public var call: LocalAgentDeferredCall?
        public var fingerprint: LocalAgentApprovalFingerprint
        public var asked: Int32
        public var expires: Int32
        public var remote: String?

        public init(call: LocalAgentDeferredCall?, fingerprint: LocalAgentApprovalFingerprint, asked: Int32, expires: Int32, remote: String? = nil) {
            self.call = call
            self.fingerprint = fingerprint
            self.asked = asked
            self.expires = expires
            self.remote = remote
        }

        public func isLive(now: Date = Date()) -> Bool {
            return TimeInterval(expires) > now.timeIntervalSince1970
        }
    }

    public struct Quote: Codable, Equatable {
        public let peer: Int64
        public let namespace: Int32
        public let id: Int32
        public let chat: String
        public let author: String
        public let text: String
        public let messages: String?

        public init(peer: Int64, namespace: Int32, id: Int32, chat: String, author: String, text: String, messages: String? = nil) {
            self.peer = peer
            self.namespace = namespace
            self.id = id
            self.chat = chat
            self.author = author
            self.text = text
            self.messages = messages
        }

        public static let attachmentNamespace: Int32 = 1_000
        public static let selectionNamespace: Int32 = 1_001
        public static let assistantNamespace: Int32 = 1_002
        public static let selectionLimit = 12_000
        public static let selectionMessageLimit = 1_500

        public struct Selected {
            public let id: Int32
            public let date: Int32
            public let author: String
            public let text: String

            public init(id: Int32, date: Int32, author: String, text: String) {
                self.id = id
                self.date = date
                self.author = author
                self.text = text
            }
        }

        public var isSynthetic: Bool {
            return namespace == Quote.attachmentNamespace || namespace == Quote.selectionNamespace
        }

        public static func selectionTranscript(_ selected: [Selected], timeZone: TimeZone = .current) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            var lines: [String] = []
            var used = 0
            let sorted = selected.sorted { $0.id < $1.id }
            for (index, item) in sorted.enumerated() {
                let body = item.text.isEmpty ? "[message without text]" : item.text.count > selectionMessageLimit ? String(item.text.prefix(selectionMessageLimit)) + "…" : item.text
                let line = "[\(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(item.date)))), message id \(item.id)] \(item.author): \(body)"
                if used + line.count > selectionLimit, !lines.isEmpty {
                    lines.append("… and \(sorted.count - index) more selected messages that did not fit")
                    break
                }
                lines.append(line)
                used += line.count + 1
            }
            return lines.joined(separator: "\n")
        }

        public var context: String {
            if namespace == Quote.selectionNamespace {
                return "[The user selected these messages in the Telegram chat \(chat) (chat id \(peer)). Their question is about them:\n\(messages ?? text)\n]\n\n"
            }
            guard namespace != Quote.attachmentNamespace else {
                return ""
            }
            let body = text.isEmpty ? "a message without text" : "«\(text.count > 1500 ? String(text.prefix(1500)) + "…" : text)»"
            return "[The user is asking about a specific message in the Telegram chat \(chat) (chat id \(peer), message id \(id)) from \(author): \(body). Their question is about that message.]\n\n"
        }
    }

    public init(id: Int32, outgoing: Bool, text: String, date: Int32, kind: Kind = .text, voice: Voice? = nil, widget: Widget? = nil, attachment: Attachment? = nil, replyTo: Int32? = nil, quote: Quote? = nil, speaker: String? = nil, agent: Int? = nil, agentName: String? = nil, round: Int? = nil, summary: Bool? = nil, sender: Sender? = nil) {
        self.sender = sender
        self.agent = agent
        self.agentName = agentName
        self.round = round
        self.summary = summary
        self.speaker = speaker
        self.replyTo = replyTo
        self.quote = quote
        self.attachment = attachment
        self.id = id
        self.outgoing = outgoing
        self.text = text
        self.date = date
        self.kind = kind
        self.voice = voice
        self.widget = widget
    }
}

public struct AIAssistantGroupTurn: Equatable {
    public let role: String
    public let text: String
    public let agent: Int?
    public let name: String?

    public init(role: String, text: String, agent: Int? = nil, name: String? = nil) {
        self.role = role
        self.text = text
        self.agent = agent
        self.name = name
    }

    public var json: [String: Any] {
        var json: [String: Any] = ["role": role, "text": text]
        if let agent {
            json["agent"] = agent
        }
        if let name {
            json["name"] = name
        }
        return json
    }
}

public struct AIAssistantThinkingRuns: Equatable {
    public var agents: [Int32: [Int]] = [:]
    public var hidden: Set<Int32> = []

    public init(agents: [Int32: [Int]] = [:], hidden: Set<Int32> = []) {
        self.agents = agents
        self.hidden = hidden
    }
}

public enum AIAssistantStatusCard: Equatable {
    case queued
    case offline
    case settled
}

public enum AIAssistantStatusCardSettlement: Equatable {
    case answered
    case superseded
}

public final class AIAssistantHistory {
    public static func settledStatusCards(_ records: [AIAssistantRecord], card: (AIAssistantRecord) -> AIAssistantStatusCard?) -> [Int32: AIAssistantStatusCardSettlement] {
        var result: [Int32: AIAssistantStatusCardSettlement] = [:]
        var queued: [Int32] = []
        var offline: [Int32] = []
        for record in records {
            if let kind = card(record) {
                switch kind {
                case .queued:
                    queued.append(record.id)
                case .offline:
                    offline.append(record.id)
                case .settled:
                    break
                }
                continue
            }
            if record.outgoing {
                for id in offline {
                    result[id] = .superseded
                }
                offline.removeAll()
            } else if record.kind == .text, !record.text.isEmpty || record.widget != nil || record.attachment != nil || record.voice != nil {
                for id in queued {
                    result[id] = .answered
                }
                queued.removeAll()
            }
        }
        return result
    }

    public static func thinkingRuns(_ records: [AIAssistantRecord], thinking: (AIAssistantRecord) -> Bool) -> AIAssistantThinkingRuns {
        var runs = AIAssistantThinkingRuns()
        var run: [AIAssistantRecord] = []
        func close() {
            var agents: [Int] = []
            for record in run {
                if let agent = record.agent, !agents.contains(agent) {
                    agents.append(agent)
                }
            }
            if run.count > 1, agents.count > 1, let first = run.first {
                runs.agents[first.id] = agents
                for record in run.dropFirst() {
                    runs.hidden.insert(record.id)
                }
            }
            run = []
        }
        for record in records {
            if record.agent != nil, thinking(record) {
                run.append(record)
            } else {
                close()
            }
        }
        close()
        return runs
    }

    public static func thinkingTitle(_ names: [String]) -> String {
        switch names.count {
        case 0:
            return ""
        case 1:
            return names[0]
        case 2:
            return L.aiAssistant.historyTwoNames(names[0], names[1])
        case 3:
            return L.aiAssistant.historyThreeNames(names[0], names[1], names[2])
        default:
            return L.aiAssistant.historyMoreNames(names[0], names[1], names.count - 2)
        }
    }

    public static func firstShown(_ records: [AIAssistantRecord], page: Int, unread: Int) -> Int32? {
        return records.suffix(max(page, unread + 10)).first?.id
    }

    public static func earlierPage(_ records: [AIAssistantRecord], oldestShown: Int32?, page: Int) -> Int32? {
        guard let oldestShown, let index = records.firstIndex(where: { $0.id >= oldestShown }), index > 0 else {
            return nil
        }
        return records[max(0, index - page)].id
    }

    public static func concealPoint(_ records: [AIAssistantRecord], isCompact: (AIAssistantRecord) -> Bool, isDone: (AIAssistantRecord) -> Bool) -> Int? {
        guard let index = records.lastIndex(where: isCompact), index > 0, isDone(records[index]) else {
            return nil
        }
        return index
    }

    public static func shownStart(_ records: [AIAssistantRecord], oldestShown: Int32?, concealPoint: Int?, showsEarlier: Bool, concealing: Bool) -> Int {
        let start = oldestShown.flatMap { oldest in records.firstIndex(where: { $0.id >= oldest }) } ?? records.startIndex
        if !showsEarlier, !concealing, let concealPoint {
            return max(start, concealPoint)
        }
        return start
    }

    public static let widgetAskPrefix = "ask:"

    public static func replyContext(_ record: AIAssistantRecord) -> String {
        var parts: [String] = []
        let text = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            parts.append(text.count > 800 ? String(text.prefix(800)) + "…" : text)
        }
        if let attachment = record.attachment {
            parts.append("attached file \(attachment.name)")
        }
        if let location = record.location {
            parts.append("shared location \(location.title.map { "\($0) " } ?? "")(\(location.coordinates))")
        }
        if let checklist = record.checklist {
            parts.append("shared checklist:\n\(checklist.markdown)")
        }
        if let widget = record.widget {
            parts.append("widget \(widget.name ?? "card")")
            if let content = widgetContent(widget) {
                parts.append("its content: \(content)")
            }
        }
        if record.voice != nil, text.isEmpty {
            parts.append("a voice message")
        }
        let who = record.outgoing ? "their own earlier message" : "your earlier reply"
        return "[The user is replying to \(who): «\(parts.isEmpty ? "empty message" : parts.joined(separator: "; "))». Read their message in that context.]\n\n"
    }

    static let widgetContentLimit = 4000

    static func widgetContent(_ widget: AIAssistantRecord.Widget) -> String? {
        let data = (widget.data ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var text = ["", "null", "{}", "[]"].contains(data) ? "" : data
        if text.isEmpty {
            var html = widget.html
            for pattern in ["<script[^>]*>[\\s\\S]*?</script>", "<style[^>]*>[\\s\\S]*?</style>", "<[^>]+>"] {
                html = html.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
            }
            for (entity, character) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
                html = html.replacingOccurrences(of: entity, with: character)
            }
            text = html.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else {
            return nil
        }
        return text.count > widgetContentLimit ? String(text.prefix(widgetContentLimit)) + "…" : text
    }

    public static func widgetAsk(_ data: String) -> String?? {
        guard data.hasPrefix(widgetAskPrefix) else {
            return nil
        }
        let text = data.dropFirst(widgetAskPrefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("/"), !["retry", "/retry"].contains(text.lowercased()) else {
            return .some(nil)
        }
        return .some(text)
    }

    public let directory: URL
    public let persistent: Bool
    public let webStates: LocalWebWidgetStateStore
    public private(set) var records: [AIAssistantRecord] = []
    public static let limit = 500

    public static let compactAfterMessages = 80
    public static let compactAfterCharacters = 60_000

    public var summary: AIAssistantRecord? {
        return records.last { $0.kind == .summary && !$0.text.isEmpty }
    }

    public var sinceSummary: [AIAssistantRecord] {
        guard let summary else {
            return records
        }
        return records.filter { $0.id > summary.id }
    }

    public func needsCompaction(skip: (AIAssistantRecord) -> Bool = { _ in false }) -> Bool {
        let recent = sinceSummary.filter { $0.delivery == nil && $0.kind == .text && $0.speaker == nil && $0.draft == nil && !skip($0) }
        return recent.count >= AIAssistantHistory.compactAfterMessages || recent.reduce(0) { $0 + $1.text.count } >= AIAssistantHistory.compactAfterCharacters
    }

    public func turns(before id: Int32? = nil, limit: Int = 60, skip: (AIAssistantRecord) -> Bool = { _ in false }) -> [(role: String, text: String)] {
        return groupTurns(before: id, limit: limit, skip: skip).map { ($0.role, $0.text) }
    }

    public func groupTurns(before id: Int32? = nil, limit: Int = 60, skip: (AIAssistantRecord) -> Bool = { _ in false }) -> [AIAssistantGroupTurn] {
        let summary = records.last { record in record.kind == .summary && !record.text.isEmpty && (id.map { record.id < $0 } ?? true) }
        let past = records.filter { record in record.delivery == nil && record.kind == .text && record.speaker == nil && record.draft == nil && !skip(record) && (id.map { record.id < $0 } ?? true) && (summary.map { record.id > $0.id } ?? true) }
        let lead: [AIAssistantGroupTurn] = summary.map { [AIAssistantGroupTurn(role: "summary", text: $0.text)] } ?? []
        return lead + past.suffix(limit).compactMap { record in
            var parts: [String] = []
            if record.voice != nil {
                parts.append("[voice message]")
            }
            if let attachment = record.attachment {
                parts.append("[file: \(attachment.name)]")
            }
            if let location = record.location {
                parts.append(location.context)
            }
            if let checklist = record.checklist {
                parts.append(checklist.context)
            }
            if let widget = record.widget {
                parts.append("[widget\(widget.name.map { ": \($0)" } ?? "")]")
            }
            let text = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                parts.append(text)
            }
            guard !parts.isEmpty else {
                return nil
            }
            if record.outgoing {
                return AIAssistantGroupTurn(role: "user", text: parts.joined(separator: " "))
            }
            if let sender = record.sender {
                return AIAssistantGroupTurn(role: "user", text: sender.context + parts.joined(separator: " "))
            }
            return AIAssistantGroupTurn(role: "assistant", text: parts.joined(separator: " "), agent: record.agent, name: record.agentName)
        }
    }

    private var file: URL {
        return directory.appendingPathComponent("history.json")
    }

    public init(directory: URL, persistent: Bool = true) {
        self.directory = directory
        self.persistent = persistent
        self.webStates = LocalWebWidgetStateStore(directory: persistent ? directory : nil)
        self.saver = AIAssistantHistorySaver.saver(for: directory.appendingPathComponent("history.json"))
        saver.flush()
        saver.forgetKeptPages()
        guard persistent else {
            return
        }
        AIAssistantEncryptedStorage.migrate(directory: directory)
        let loaded = AIAssistantDamagedFile.load(AIAssistantLossyArray<AIAssistantRecord>.self, from: file, dropped: { $0.dropped })
        storageUnavailable = loaded.unavailable
        uncopied = loaded.damaged && !loaded.keptAside
        if let stored = loaded.value {
            var pages = AIAssistantWidgetPages(directory: directory)
            self.records = AIAssistantHistory.numbered(stored.elements.map { pages.expanded($0) })
        }
        highestId = records.last?.id ?? 0
    }

    @discardableResult
    public func reloadIfUnavailable() -> Bool {
        guard storageUnavailable else { return isStorageAvailable }
        guard AIAssistantEncryptedStorage.isAvailable(for: file) else { return false }
        saver.flush()
        let loaded = AIAssistantDamagedFile.load(AIAssistantLossyArray<AIAssistantRecord>.self, from: file, dropped: { $0.dropped })
        guard !loaded.unavailable else { return false }
        var pages = AIAssistantWidgetPages(directory: directory)
        records = AIAssistantHistory.numbered((loaded.value?.elements ?? []).map { pages.expanded($0) })
        highestId = records.last?.id ?? 0
        uncopied = loaded.damaged && !loaded.keptAside
        storageUnavailable = false
        skippedSave = false
        keptAside = nil
        return true
    }

    public static let idCeiling: Int32 = 1 << 20

    static func numbered(_ records: [AIAssistantRecord]) -> [AIAssistantRecord] {
        var last: Int32 = 0
        var ordered = true
        for record in records {
            if record.id <= last || record.id >= idCeiling {
                ordered = false
                break
            }
            last = record.id
        }
        if ordered {
            return records
        }
        var numbers: [Int32: Int32] = [:]
        for (index, record) in records.enumerated() where numbers[record.id] == nil {
            numbers[record.id] = Int32(index + 1)
        }
        var result = records
        for index in result.indices {
            result[index].id = Int32(index + 1)
            result[index].replyTo = result[index].replyTo.flatMap { numbers[$0] }
        }
        return result
    }

    static var copyRetryInterval: TimeInterval = 2
    private var uncopied = false
    private var storageUnavailable = false

    public var isStorageAvailable: Bool {
        return !storageUnavailable && AIAssistantEncryptedStorage.isAvailable(for: file)
    }
    private var copyTried: Date?
    private var highestId: Int32 = 0

    private let saver: AIAssistantHistorySaver
    private var keptAside: Bool?

    public var hasCopyKeptAside: Bool {
        if let keptAside {
            return keptAside
        }
        let value = persistent && !AIAssistantDamagedFile.copies(of: file).isEmpty
        keptAside = value
        return value
    }

    public var isBlank: Bool {
        return !records.contains { $0.outgoing || $0.speaker != nil } && !hasCopyKeptAside && !uncopied && !storageUnavailable
    }

    private var skippedSave = false

    public var hasUnsavedRecords: Bool {
        return skippedSave || saver.hasPending
    }

    public var releaseHolds: AIAssistantChatHolds {
        guard persistent else {
            return .temporary
        }
        var holds: AIAssistantChatHolds = []
        if hasUnsavedRecords {
            holds.insert(.unsaved)
        }
        if AIAssistantEncryptedStorage.isLocked || !isStorageAvailable {
            holds.insert(.storage)
        }
        return holds
    }

    public static func flushAll() {
        AIAssistantHistorySaver.flushAll()
    }

    public static func removeDirectory(_ directory: URL) {
        AIAssistantHistorySaver.saver(for: directory.appendingPathComponent("history.json")).discard()
        AIAssistantEncryptedStorage.removeItem(at: directory)
    }

    public var nextId: Int32 {
        let highest = max(highestId, records.map(\.id).max() ?? 0)
        return highest < Int32.max ? highest + 1 : highest
    }

    public var nextDate: Int32 {
        return max(Int32(Date().timeIntervalSince1970), (records.last?.date ?? 0) + 1)
    }

    @discardableResult
    public func append(outgoing: Bool, text: String, kind: AIAssistantRecord.Kind = .text, voice: AIAssistantRecord.Voice? = nil, widget: AIAssistantRecord.Widget? = nil, attachment: AIAssistantRecord.Attachment? = nil, replyTo: Int32? = nil, quote: AIAssistantRecord.Quote? = nil, speaker: String? = nil, agent: Int? = nil, agentName: String? = nil, round: Int? = nil, summary: Bool? = nil, sender: AIAssistantRecord.Sender? = nil, composerRevision: UUID? = nil, delivery: AIAssistantRecord.Delivery? = nil) -> AIAssistantRecord {
        var widget = widget
        if let page = widget?.pendingWeb {
            widget?.pendingWeb = nil
            widget?.web = storeWebPage(page)
        }
        var record = AIAssistantRecord(id: nextId, outgoing: outgoing, text: text, date: nextDate, kind: kind, voice: voice, widget: widget, attachment: attachment, replyTo: replyTo, quote: quote, speaker: speaker, agent: agent, agentName: agentName, round: round, summary: summary, sender: sender)
        record.composerRevision = composerRevision
        record.delivery = delivery
        highestId = max(highestId, record.id)
        records.append(record)
        if records.count > AIAssistantHistory.limit {
            let dropped = records.lazy.filter { $0.delivery == nil && $0.id != record.id }.prefix(records.count - AIAssistantHistory.limit)
            let ids = Set(dropped.map(\.id))
            dropped.forEach(removeFiles)
            records.removeAll { ids.contains($0.id) }
        }
        save()
        return record
    }

    public func flush() {
        saver.flush()
    }

    public func beginDelivery(_ token: String) -> [AIAssistantRecord] {
        var batch = records.filter { $0.delivery?.token == token }
        guard !batch.isEmpty else { return [] }
        if records.suffix(batch.count).allSatisfy({ $0.delivery?.token == token }) {
            for index in records.indices.suffix(batch.count) { records[index].delivery?.attempted = true }
            save()
            flush()
            return Array(records.suffix(batch.count))
        }
        let previous = batch.map(\.id)
        records.removeAll { $0.delivery?.token == token }
        for index in batch.indices {
            batch[index].id = nextId
            batch[index].date = nextDate
            batch[index].delivery?.attempted = true
            highestId = batch[index].id
            records.append(batch[index])
        }
        let moved = Dictionary(uniqueKeysWithValues: zip(previous, batch.map(\.id)))
        for index in records.indices {
            if let reply = records[index].replyTo, let updated = moved[reply] {
                records[index].replyTo = updated
            }
        }
        save()
        flush()
        return batch
    }

    public func update(id: Int32, _ f: (inout AIAssistantRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            return
        }
        f(&records[index])
        save()
    }

    public func remove(ids: Set<Int32>) {
        records.filter { ids.contains($0.id) }.forEach(removeFiles)
        records.removeAll { ids.contains($0.id) }
        save()
    }

    public func clear() {
        guard !storageUnavailable else { return }
        for copy in AIAssistantDamagedFile.copies(of: file) {
            AIAssistantEncryptedStorage.removeItem(at: copy)
        }
        keptAside = false
        uncopied = false
        saver.forgetKeptPages()
        remove(ids: Set(records.map(\.id)))
    }

    public static func mediaDigest(_ data: Data) -> String {
        if #available(macOS 10.15, *) {
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        for offset in stride(from: 0, to: data.count, by: 65536) {
            let start = data.startIndex + offset
            let chunk = Array(data[start ..< min(start + 65536, data.endIndex)])
            CC_SHA256_Update(&context, chunk, CC_LONG(chunk.count))
        }
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func mediaName(_ data: Data) -> String {
        mediaDigest(Data((UUID().uuidString + mediaDigest(data)).utf8))
    }

    public func storedMediaData(_ name: String) -> Data? {
        guard name.hasPrefix("voice-") || name.hasPrefix("file-"), !name.contains("/") else { return nil }
        return try? AIAssistantEncryptedStorage.read(from: directory.appendingPathComponent(name))
    }

    public func storeVoice(_ data: Data) -> String? {
        let name = "voice-\(Self.mediaName(data)).ogg"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try AIAssistantEncryptedStorage.write(data, to: directory.appendingPathComponent(name))
            return name
        } catch {
            return nil
        }
    }

    public func storeWebPage(_ page: String) -> String? {
        let name = "web-\(UUID().uuidString.lowercased()).html"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try AIAssistantEncryptedStorage.write(Data(page.utf8), to: directory.appendingPathComponent(name))
            return name
        } catch {
            return nil
        }
    }

    public func webPage(_ widget: AIAssistantRecord.Widget) -> String? {
        guard let name = widget.web, AIAssistantHistory.isWebPageName(name) else {
            return nil
        }
        return (try? AIAssistantEncryptedStorage.read(from: directory.appendingPathComponent(name))).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func isWebPageName(_ name: String) -> Bool {
        return name.hasPrefix("web-") && name.hasSuffix(".html") && !name.contains("/") && !name.contains("..")
    }

    public func voiceURL(_ voice: AIAssistantRecord.Voice) -> URL {
        return storedURL(voice.fileName)
    }

    public func storeAttachment(_ data: Data, name: String) -> String? {
        let ext = (name as NSString).pathExtension.filter { $0.isLetter || $0.isNumber }.prefix(12)
        let stored = "file-\(Self.mediaName(data))" + (ext.isEmpty ? "" : ".\(ext)")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try AIAssistantEncryptedStorage.write(data, to: directory.appendingPathComponent(stored))
            return stored
        } catch {
            return nil
        }
    }

    @discardableResult
    public func appendIncoming(file: AIAssistantRecord.IncomingFile, caption: String) -> AIAssistantRecord? {
        if let duration = file.voiceDuration {
            guard let stored = storeVoice(file.data) else {
                return nil
            }
            return append(outgoing: false, text: caption, voice: AIAssistantRecord.Voice(fileName: stored, duration: duration, waveform: file.waveform, size: Int64(file.data.count)))
        }
        guard let stored = storeAttachment(file.data, name: file.name) else {
            return nil
        }
        if AIAssistantRecord.Attachment.isVideoName(file.name, mimeType: file.mimeType), let video = videoInfo(storedURL(stored)) {
            let thumbnail = video.thumbnail.flatMap { storeAttachment($0, name: "thumb.jpg") }
            let mimeType = file.mimeType.hasPrefix("video/") ? file.mimeType : "video/mp4"
            return append(outgoing: false, text: caption, attachment: AIAssistantRecord.Attachment(fileName: stored, name: file.name, mimeType: mimeType, size: Int64(file.data.count), width: video.width, height: video.height, duration: video.duration, thumbnail: thumbnail))
        }
        let size = file.pixelSize
        return append(outgoing: false, text: caption, attachment: AIAssistantRecord.Attachment(fileName: stored, name: file.name, mimeType: file.mimeType, size: Int64(file.data.count), width: size?.width, height: size?.height))
    }

    @discardableResult
    public func upgradeVideos() -> Bool {
        let candidates = records.filter { record in
            guard let attachment = record.attachment, !attachment.fileName.isEmpty, attachment.duration == nil, attachment.width == nil else {
                return false
            }
            return AIAssistantRecord.Attachment.isVideoName(attachment.name, mimeType: attachment.mimeType)
        }
        var changed = false
        for record in candidates {
            guard let attachment = record.attachment, let video = videoInfo(attachmentURL(attachment)) else {
                continue
            }
            let thumbnail = video.thumbnail.flatMap { storeAttachment($0, name: "thumb.jpg") }
            update(id: record.id) {
                $0.attachment?.width = video.width
                $0.attachment?.height = video.height
                $0.attachment?.duration = video.duration
                $0.attachment?.thumbnail = thumbnail
                if $0.attachment?.mimeType.hasPrefix("video/") != true {
                    $0.attachment?.mimeType = "video/mp4"
                }
            }
            changed = true
        }
        return changed
    }

    func videoInfo(_ url: URL) -> (width: Int32, height: Int32, duration: Double, thumbnail: Data?)? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else {
            return nil
        }
        let size = track.naturalSize.applying(track.preferredTransform)
        guard size.width.isFinite, size.height.isFinite else {
            return nil
        }
        let width = Int32(clamping: Int(min(abs(size.width), 1e6).rounded()))
        let height = Int32(clamping: Int(min(abs(size.height), 1e6).rounded()))
        let duration = CMTimeGetSeconds(asset.duration)
        guard width > 0, height > 0, duration.isFinite, duration > 0 else {
            return nil
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        var thumbnail: Data?
        if let image = try? generator.copyCGImage(at: CMTime(seconds: min(0.5, duration / 2), preferredTimescale: 600), actualTime: nil) {
            let data = NSMutableData()
            if let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
                if CGImageDestinationFinalize(destination) {
                    thumbnail = data as Data
                }
            }
        }
        return (width, height, duration, thumbnail)
    }

    public func attachmentURL(_ attachment: AIAssistantRecord.Attachment) -> URL {
        return storedURL(attachment.fileName)
    }

    private func storedURL(_ name: String, shownName: String? = nil) -> URL {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
            return directory.appendingPathComponent("unavailable-" + UUID().uuidString)
        }
        return AIAssistantEncryptedStorage.materializedURL(for: directory.appendingPathComponent(name), name: shownName)
    }

    public func namedAttachmentURL(_ attachment: AIAssistantRecord.Attachment) -> URL {
        let name = AIAssistantHistory.shownFileName(attachment.name)
        return storedURL(attachment.fileName, shownName: name.isEmpty ? nil : name)
    }

    public static func shownFileName(_ name: String) -> String {
        let last = (name as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        guard last != ".", last != "..", last.utf8.count <= 255 else {
            return ""
        }
        return last
    }

    public func discardStoredFile(_ name: String) {
        guard name.hasPrefix("file-") else { return }
        removeStoredFile(name)
    }

    private func removeStoredFile(_ name: String) {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { return }
        AIAssistantEncryptedStorage.remove(directory.appendingPathComponent(name))
    }

    private func removeFiles(_ record: AIAssistantRecord) {
        if let name = record.widget?.web, AIAssistantHistory.isWebPageName(name) {
            AIAssistantEncryptedStorage.removeItem(at: directory.appendingPathComponent(name))
            AIAssistantEncryptedStorage.removeItem(at: directory.appendingPathComponent(String(name.dropLast(".html".count)) + ".snapshot"))
            webStates.remove(page: name)
        }
        if let voice = record.voice, !voice.fileName.isEmpty {
            removeStoredFile(voice.fileName)
        }
        if let attachment = record.attachment, !attachment.fileName.isEmpty {
            removeStoredFile(attachment.fileName)
            if let thumbnail = attachment.thumbnail {
                removeStoredFile(thumbnail)
            }
        }
    }

    private var directoryReady = false

    private func save() {
        guard persistent else {
            return
        }
        guard !storageUnavailable else {
            skippedSave = true
            return
        }
        if uncopied {
            let now = Date()
            if let copyTried, now.timeIntervalSince(copyTried) < AIAssistantHistory.copyRetryInterval {
                skippedSave = true
                return
            }
            copyTried = now
            guard AIAssistantDamagedFile.copied(beforeWritingOver: file) else {
                skippedSave = true
                return
            }
            uncopied = false
            keptAside = nil
        }
        if !directoryReady {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            directoryReady = true
        }
        saver.schedule(records)
        skippedSave = false
    }
}

struct AIAssistantWidgetPages {
    static let prefix = "page:"
    static let folder = "widget-pages"
    static let minimumBytes = 1024

    let directory: URL
    private var cache: [String: String] = [:]

    init(directory: URL) {
        self.directory = directory.appendingPathComponent(AIAssistantWidgetPages.folder, isDirectory: true)
    }

    static func name(_ html: String) -> String {
        AIAssistantHistory.mediaDigest(Data(html.utf8))
    }

    static func isName(_ name: String) -> Bool {
        return name.count == 64 && name.allSatisfy { $0.isHexDigit }
    }

    func compacted(_ record: AIAssistantRecord, written: inout Set<String>) -> AIAssistantRecord {
        guard let html = record.widget?.html, html.utf8.count >= AIAssistantWidgetPages.minimumBytes else {
            return record
        }
        let name = AIAssistantWidgetPages.name(html)
        if !written.contains(name) {
            let url = directory.appendingPathComponent(name + ".html")
            if !FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                guard (try? AIAssistantEncryptedStorage.write(Data(html.utf8), to: url)) != nil else {
                    return record
                }
            }
            written.insert(name)
        }
        var record = record
        record.widget?.html = AIAssistantWidgetPages.prefix + name
        return record
    }

    mutating func expanded(_ record: AIAssistantRecord) -> AIAssistantRecord {
        guard let html = record.widget?.html, html.hasPrefix(AIAssistantWidgetPages.prefix) else {
            return record
        }
        let name = String(html.dropFirst(AIAssistantWidgetPages.prefix.count))
        guard AIAssistantWidgetPages.isName(name) else {
            return record
        }
        let page: String
        if let cached = cache[name] {
            page = cached
        } else if let data = try? AIAssistantEncryptedStorage.read(from: directory.appendingPathComponent(name + ".html")), let stored = String(data: data, encoding: .utf8) {
            cache[name] = stored
            page = stored
        } else {
            return record
        }
        var record = record
        record.widget?.html = page
        return record
    }

    static func names(in data: Data) -> Set<String> {
        let marker = Data(prefix.utf8)
        let length = 64
        var found = Set<String>()
        var from = data.startIndex
        while let match = data.range(of: marker, in: from ..< data.endIndex) {
            from = match.upperBound
            guard data.endIndex - match.upperBound >= length else {
                break
            }
            let name = String(decoding: data[match.upperBound ..< match.upperBound + length], as: UTF8.self)
            if isName(name) {
                found.insert(name)
                from = match.upperBound + length
            }
        }
        return found
    }

    func removeUnused(keeping names: Set<String>) {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return
        }
        for file in files where file.hasSuffix(".html") && !names.contains(String(file.dropLast(".html".count))) {
            AIAssistantEncryptedStorage.removeItem(at: directory.appendingPathComponent(file))
        }
    }
}

final class AIAssistantHistorySaver {
    private static let queue = DispatchQueue(label: "ai-assistant-history-save", qos: .utility)
    private static let registryLock = NSLock()
    private static var savers: [URL: AIAssistantHistorySaver] = [:]
    static let delay: TimeInterval = 0.3

    private let file: URL
    private let lock = NSLock()
    private var pending: [AIAssistantRecord]?
    private var writing = false
    private var writeScheduled = false
    private var keptPages: Set<String>?
    private var keptPagesAge = 0

    private init(file: URL) {
        self.file = file
    }

    func forgetKeptPages() {
        lock.lock()
        keptPages = nil
        keptPagesAge += 1
        lock.unlock()
    }

    private func pagesOfCopiesKeptAside() -> Set<String> {
        lock.lock()
        let known = keptPages
        let age = keptPagesAge
        lock.unlock()
        if let known {
            return known
        }
        var names = Set<String>()
        for copy in AIAssistantDamagedFile.copies(of: file) {
            if let data = try? AIAssistantEncryptedStorage.read(from: copy) {
                names.formUnion(AIAssistantWidgetPages.names(in: data))
            }
        }
        lock.lock()
        if keptPagesAge == age {
            keptPages = names
        }
        lock.unlock()
        return names
    }

    static func saver(for file: URL) -> AIAssistantHistorySaver {
        registryLock.lock()
        defer { registryLock.unlock() }
        if let saver = savers[file] {
            return saver
        }
        let saver = AIAssistantHistorySaver(file: file)
        savers[file] = saver
        return saver
    }

    static func registered(_ file: URL) -> AIAssistantHistorySaver? {
        registryLock.lock()
        defer { registryLock.unlock() }
        return savers[file]
    }

    static func flushAll() {
        registryLock.lock()
        let all = Array(savers.values)
        registryLock.unlock()
        all.forEach { $0.flush() }
    }

    func schedule(_ records: [AIAssistantRecord]) {
        lock.lock()
        let scheduled = writeScheduled
        writeScheduled = true
        pending = records
        lock.unlock()
        guard !scheduled else {
            return
        }
        AIAssistantHistorySaver.queue.asyncAfter(deadline: .now() + AIAssistantHistorySaver.delay) { [self] in
            self.write()
        }
    }

    var isWriting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return writing
    }

    var hasPending: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending != nil || writing || writeScheduled
    }

    func discard() {
        lock.lock()
        pending = nil
        lock.unlock()
        AIAssistantHistorySaver.queue.sync {}
    }

    func flush() {
        lock.lock()
        let unsaved = pending != nil || writing
        lock.unlock()
        guard unsaved else {
            return
        }
        AIAssistantHistorySaver.queue.sync {
            self.write()
        }
    }

    private func write() {
        lock.lock()
        let records = pending
        writeScheduled = false
        pending = nil
        writing = records != nil
        lock.unlock()
        guard let records else {
            return
        }
        defer {
            lock.lock()
            writing = false
            lock.unlock()
        }
        let directory = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let pages = AIAssistantWidgetPages(directory: directory)
            var written = Set<String>()
            let stored = records.map { pages.compacted($0, written: &written) }
            try AIAssistantEncryptedStorage.write(JSONEncoder().encode(stored), to: file)
            pages.removeUnused(keeping: written.union(pagesOfCopiesKeptAside()))
        } catch {
            lock.lock()
            if pending == nil { pending = records }
            lock.unlock()
            AIAssistantStorageLog.write("storage: \(file.lastPathComponent) in \(directory.lastPathComponent) not saved, \(records.count) record(s) (\(error.localizedDescription))")
        }
    }
}

public struct AIAssistantPreview: Equatable {
    public let text: String
    public let timestamp: Int32

    public init(records: [AIAssistantRecord], parsedText: String? = nil) {
        guard let last = records.last else {
            self.text = ""
            self.timestamp = Int32(Date().timeIntervalSince1970)
            return
        }
        if last.kind == .summary {
            self.text = L.aiAssistant.historyConversationCompacted
        } else if let widget = last.widget, last.text.isEmpty {
            self.text = AIAssistantPreview.text(widget) ?? L.aiAssistant.historyWidget
        } else if last.voice != nil && last.text.isEmpty {
            self.text = L.aiAssistant.historyVoiceMessage
        } else if let attachment = last.attachment, last.text.isEmpty {
            self.text = attachment.isImage ? L.aiAssistant.historyPhoto : (attachment.isVideo ? L.aiAssistant.historyVideo : attachment.name)
        } else if let location = last.location, last.text.isEmpty {
            self.text = location.preview
        } else if let checklist = last.checklist, last.text.isEmpty {
            self.text = checklist.title.isEmpty ? L.aiAssistant.historyChecklist : checklist.title
        } else if let speaker = last.speaker ?? last.sender?.name {
            self.text = speaker + ": " + last.text.replacingOccurrences(of: "\n", with: " ")
        } else {
            self.text = String(decoding: (parsedText ?? last.text).utf16.prefix(400_000), as: UTF16.self).replacingOccurrences(of: "\n", with: " ")
        }
        self.timestamp = last.date
    }

    static func text(_ widget: AIAssistantRecord.Widget) -> String? {
        let object = widget.data.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] } ?? [:]
        let title = (object["ti"] as? String ?? object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let state = object["state"] as? String, object["steps"] != nil || object["total"] != nil {
            let total = (object["total"] as? NSNumber)?.intValue ?? 0
            let steps = total > 0 ? L.aiAssistant.historyStepsCount(total) : ""
            switch state {
            case "running":
                return "⏳ " + (title.isEmpty ? L.aiAssistant.historyWorking : title) + steps
            case "done":
                return "✅ " + (title.isEmpty ? L.aiAssistant.historyDone : title) + steps
            case "failed":
                return "⚠️ " + (title.isEmpty ? L.aiAssistant.historyStoppedWithError : title)
            default:
                return "⏹ " + (title.isEmpty ? L.aiAssistant.historyStopped : title)
            }
        }
        if let state = object["state"] as? String, object["action"] != nil, !title.isEmpty {
            switch state {
            case "pending":
                return "❓ " + title
            case "approved":
                return "✅ " + title
            default:
                return "✖️ " + title
            }
        }
        for key in ["summary", "caption", "text", "message", "subtitle"] {
            if let value = object[key] as? String, let line = AIAssistantPreview.line(value) {
                return title.isEmpty ? line : title + ": " + line
            }
        }
        if !title.isEmpty {
            return title
        }
        for pattern in ["<title[^>]*>([^<]+)</title>", "<h[1-3][^>]*>([^<]+)</h[1-3]>"] {
            if let range = widget.html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                let tag = String(widget.html[range])
                let inner = tag.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                if let line = AIAssistantPreview.line(inner) {
                    return line
                }
            }
        }
        return widget.name.flatMap { AIAssistantPreview.line($0.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")) }
    }

    private static func line(_ value: String) -> String? {
        let text = value.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(120))
    }
}

public enum AIAssistantServiceNote {
    private static let pattern = try! NSRegularExpression(pattern: "\\n*[ \\t]*_(✓[^_\\n]{1,120})_\\s*\\z")

    public static func split(_ text: String) -> (body: String, note: String?) {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = pattern.firstMatch(in: text, range: range), let noteRange = Range(match.range(at: 1), in: text), let whole = Range(match.range, in: text) else {
            return (text, nil)
        }
        let body = String(text[..<whole.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            return (text, nil)
        }
        return (body, String(text[noteRange]).trimmingCharacters(in: .whitespaces))
    }
}
