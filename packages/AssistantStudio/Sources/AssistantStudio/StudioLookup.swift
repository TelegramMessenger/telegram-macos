import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomPlugins
import LoomTelegramAPI

enum StudioLookup {
    enum Bucket: Int, CaseIterable {
        case unavailable, data, image, point, starter, other

        var limit: Int {
            switch self {
            case .unavailable: return 2
            case .data: return 5
            case .image: return 1
            case .point: return 2
            case .starter: return 1
            case .other: return 2
            }
        }
    }

    struct Entry {
        let bucket: Bucket
        let id: String
        let kind: String
        let source: TelegramReadSource?
        let card: () -> [String: Any]
        let covers: [[String]]
        let strong: String
        let normal: String
        let weak: String
        var needs: Set<String> = []
        var provides: Set<String> = []
        var prior = 1.0

        init(_ bucket: Bucket, id: String, kind: String, strong: String, normal: String = "", choices: [String] = [], weak: [String] = [],
             source: TelegramReadSource? = nil, covers: [String] = [], card: @escaping () -> [String: Any]) {
            self.bucket = bucket
            self.id = id
            self.kind = kind
            self.source = source
            self.card = card
            self.covers = covers.map { LoomDocText.words($0) }
            self.strong = strong
            self.normal = ([normal] + choices).joined(separator: " ")
            self.weak = weak.joined(separator: " ")
        }

        var section: LoomDocSection {
            var shown = card()
            if let source, let sample = TelegramAPICatalog.sampleResult(source) {
                var records = RecordNames()
                shown["returns"] = records.shape(sample, depth: 0)
                let definitions = records.definitions()
                if !definitions.isEmpty { shown["records"] = definitions }
            }
            let title = shown["name"] as? String ?? id
            let text = StudioLookup.cardText(shown) + (weak.isEmpty ? "" : "\nFields: " + weak)
            return LoomDocSection(id: id, title: title, kind: kind, names: strong, keywords: normal, text: text, prior: prior)
        }
    }

    static let cardOrder = ["kind", "name", "summary", "where", "context", "permission", "delivery", "use", "returns", "records", "points", "needs", "background", "admin", "status"]

    static func cardText(_ card: [String: Any]) -> String {
        var lines: [String] = []
        let keys = cardOrder.filter { card[$0] != nil } + card.keys.filter { !cardOrder.contains($0) }.sorted()
        for key in keys {
            guard let value = card[key] else { continue }
            if let text = value as? String {
                lines.append("\(key): \(text)")
            } else if let list = value as? [String] {
                lines.append("\(key): " + list.joined(separator: ", "))
            } else if let record = value as? [String: String] {
                for name in record.keys.sorted() { lines.append("\(key) \(name): {\(record[name] ?? "")}") }
            } else {
                lines.append("\(key): \(value)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static let entries: [Entry] = buildEntries()

    static let entriesByID: [String: Entry] = {
        var out: [String: Entry] = [:]
        for entry in entries where out[entry.id] == nil { out[entry.id] = entry }
        return out
    }()

    static let providers: [String: Int] = {
        var counts: [String: Int] = [:]
        for entry in entries where entry.bucket == .point {
            for id in entry.provides { counts[id, default: 0] += 1 }
        }
        return counts
    }()

    static func boosted(_ candidate: (entry: Entry, parts: [Double], total: Double), _ needed: [String]) -> (entry: Entry, parts: [Double], total: Double) {
        var bonus = 0.0
        for id in Set(needed) where candidate.entry.provides.contains(id) {
            bonus += candidate.total * 1.5 / Double(max(1, providers[id] ?? 1))
        }
        return (candidate.entry, candidate.parts, candidate.total + bonus)
    }

    static func neededIds(_ parameters: [TelegramReadParameter]) -> Set<String> {
        var ids: Set<String> = []
        for parameter in parameters where !parameter.omittable && !parameter.nullable {
            if parameter.kind == .messageId { ids.insert("messageId") }
            if parameter.kind == .peerId { ids.insert("peerId") }
        }
        return ids
    }

    static func covered(_ entry: Entry, _ terms: Set<String>) -> Bool {
        entry.covers.contains { phrase in !phrase.isEmpty && phrase.allSatisfy(terms.contains) }
    }

    static let replyBudget = 6000

    static func reply(_ query: String) -> [String: Any] {
        let terms = LoomDocText.queryTerms(query)
        let hits = StudioDocs.index.rank(query, limit: 400)
        let termSet = Set(terms.filter(\.phrase).map(\.text))
        var candidates: [(entry: Entry, parts: [Double], total: Double)] = []
        var documents: [LoomDocIndex.Hit] = []
        var chosen: [(Entry, Double)] = []
        for entry in entries where entry.bucket == .unavailable && covered(entry, termSet) {
            chosen.append((entry, 1e9))
        }
        for hit in hits {
            if let entry = entriesByID[hit.section.id] {
                if entry.bucket != .unavailable { candidates.append((entry, hit.parts, hit.score)) }
            } else {
                documents.append(hit)
            }
        }
        chosen = Array(chosen.prefix(Bucket.unavailable.limit))
        let best = candidates.map(\.total).max() ?? 0
        var needed: [String] = []
        for bucket in Bucket.allCases where bucket != .unavailable {
            var inBucket = candidates.filter { $0.entry.bucket == bucket }
            if bucket == .point { inBucket = inBucket.map { boosted($0, needed) } }
            let bucketBest = inBucket.map(\.total).max() ?? 0
            var pool = inBucket.filter { $0.total >= bucketBest * 0.35 && $0.total >= best * 0.15 }
            var strongest = [Double](repeating: 0, count: terms.count)
            for candidate in pool {
                for (index, part) in candidate.parts.enumerated() { strongest[index] = max(strongest[index], part) }
            }
            var seen = [Int](repeating: 0, count: terms.count)
            var picked = 0
            while picked < bucket.limit, !pool.isEmpty {
                var bestIndex = 0
                var bestValue = -Double.infinity
                for (index, candidate) in pool.enumerated() {
                    var value = candidate.total - candidate.parts.reduce(0, +)
                    for (term, part) in candidate.parts.enumerated() { value += part * pow(0.5, Double(seen[term])) }
                    if value > bestValue {
                        bestValue = value
                        bestIndex = index
                    }
                }
                let pick = pool[bestIndex]
                for (term, part) in pick.parts.enumerated() where part >= strongest[term] * 0.5 && part > 0 { seen[term] += 1 }
                chosen.append((pick.entry, pick.total))
                if bucket == .data && picked < 2 { needed.append(contentsOf: pick.entry.needs) }
                pool.remove(at: bestIndex)
                picked += 1
            }
        }
        let ranked = chosen.enumerated().sorted { lhs, rhs in
            lhs.element.1 == rhs.element.1 ? lhs.offset < rhs.offset : lhs.element.1 > rhs.element.1
        }.map { $0.element.0 }
        var records = RecordNames()
        var matchesOut: [[String: Any]] = []
        for entry in ranked {
            var card = entry.card()
            if let source = entry.source, let sample = TelegramAPICatalog.sampleResult(source) {
                card["returns"] = records.shape(sample, depth: 0)
            }
            card["id"] = entry.id
            matchesOut.append(card)
        }
        var out: [String: Any] = [:]
        if matchesOut.isEmpty {
            out["matches"] = [["kind": "none", "summary": "Nothing in the add-on API matches \"\(query)\". Tell the user plainly what isn't available and offer the closest thing from addon_capabilities topic telegram or points."]]
        } else {
            out["matches"] = matchesOut
        }
        let definitions = records.definitions()
        if !definitions.isEmpty {
            out["records"] = definitions
            if !ranked.contains(where: { $0.bucket == .image }) { out["images"] = imagesLine }
        }
        out["topics"] = StudioCapabilities.topics
        let topScore = max(best, documents.first?.score ?? 0)
        let relevant = documents.filter { $0.score >= topScore * 0.3 }.prefix(4)
        if !relevant.isEmpty {
            var docs: [[String: Any]] = relevant.map { hit in
                ["id": hit.section.id, "title": hit.section.title, "bytes": hit.section.text.utf8.count,
                 "excerpt": LoomDocText.excerpt(hit.section.text, matching: hit.matched)]
            }
            out["docs"] = docs
            out["read"] = StudioDocs.readLine
            let used = StudioDocs.size(out)
            if let first = relevant.first, used + first.section.text.utf8.count + 200 <= replyBudget {
                docs[0]["text"] = first.section.text
                out["docs"] = docs
            }
        }
        return out
    }

    static var imagesLine: String {
        let forms = LoomPluginImageHandle.forms.map { form in
            "Image(\(form.handle)) \(form.shows) [\(form.anyOf.joined(separator: "|"))]"
        }
        return forms.joined(separator: "; ") + "; at most \(LoomPluginImageHandle.maxPixelSize) px."
    }

    static func signature(_ name: String, _ parameters: [TelegramReadParameter]) -> String {
        let parts = parameters.map { parameter -> String in
            var type = parameter.kind.typeName
            let choices = parameter.kind.choices
            if !choices.isEmpty && choices.count <= 14 {
                type = choices.map { "\"\($0)\"" }.joined(separator: "|")
            }
            var text = parameter.name + ": " + type
            if parameter.nullable { text += "?" }
            if parameter.omittable { text = "[" + text + "]" }
            return text
        }
        return name + "(" + parts.joined(separator: ", ") + ")"
    }

    static func contextual(_ example: String) -> String {
        example
            .replacingOccurrences(of: "\"peer:2:42\"", with: "context.peerId")
            .replacingOccurrences(of: "\"message:2:42:0:7\"", with: "context.messageId")
    }

    static func readUse(_ source: TelegramReadSource) -> String {
        let leaf = source.rawValue.split(separator: ".").last.map(String.init) ?? "data"
        let example = TelegramAPICatalog.function(named: source.rawValue)?.examples.first ?? ""
        return contextual(example.replacingOccurrences(of: "state data = ", with: "state \(leaf) = "))
    }

    static func buildEntries() -> [Entry] {
        var list: [Entry] = []
        for area in TelegramAPICatalog.unavailableAreas {
            list.append(Entry(.unavailable, id: "unavailable/\(area.name)", kind: "unavailable", strong: area.name, covers: area.covers) {
                ["kind": "unavailable", "name": area.name, "summary": area.summary]
            })
        }
        for rule in StudioCapabilities.platformRules {
            list.append(Entry(.unavailable, id: "unavailable/\(rule.name)", kind: "unavailable", strong: rule.name, covers: rule.covers) {
                ["kind": "unavailable", "name": rule.name, "summary": rule.summary]
            })
        }
        for source in TelegramReadSource.allCases {
            list.append(readEntry(source))
        }
        let resultFields = TelegramAPICatalog.record(named: "WriteResult")?.fields.map(\.name) ?? []
        for operation in TelegramWriteOperation.allCases {
            let name = operation.rawValue.replacingOccurrences(of: "telegram.write.", with: "")
            let permission = StudioCapabilities.writePermissions(operation)
            let example = TelegramAPICatalog.function(named: operation.rawValue)?.examples.first ?? ""
            var write = Entry(.data, id: operation.rawValue, kind: "write", strong: name, normal: operation.title + " " + operation.summary) {
                var card: [String: Any] = ["kind": "write", "name": signature(operation.rawValue, operation.parameters),
                                           "permission": permission, "summary": operation.summary,
                                           "use": "foreground handler only: try { \(contextual(example)) } catch err { … }",
                                           "returns": "WriteResult {" + resultFields.joined(separator: ", ") + "}"]
                if operation == .forward { card["status"] = "Telegram currently declines forwarding because it cannot verify the exact preview." }
                if operation.requiresAdmin { card["admin"] = true }
                return card
            }
            write.needs = neededIds(operation.parameters)
            list.append(write)
        }
        list.append(imageEntry())
        for point in StudioCapabilities.describedPoints {
            let raw = point.point.rawValue
            var place = Entry(.point, id: "place/\(raw)", kind: "place", strong: raw, normal: point.place + " " + point.context + " " + point.asks) {
                var card: [String: Any] = ["kind": "extension point", "name": raw, "where": point.place, "context": point.context]
                if point.point.background { card["background"] = true }
                if let needs = point.point.requiredEventPermission ?? point.point.surfacePermission { card["needs"] = needs }
                return card
            }
            place.provides = Set(["peerId", "messageId"].filter { point.context.contains($0) })
            list.append(place)
        }
        for template in StudioTemplates.kinds {
            let places = template.entries.compactMap { $0["point"] as? String }
            list.append(Entry(.starter, id: "starter/\(template.kind)", kind: "starter", strong: template.kind, normal: template.summary + " " + places.joined(separator: " ")) {
                let permissions = template.permissions.map(\.0).joined(separator: ", ")
                let summary = permissions.isEmpty ? template.summary : template.summary + " Permissions: " + permissions + "."
                return ["kind": "starter", "name": template.kind, "summary": summary, "points": places]
            })
        }
        for spec in AssistantStudio.specs where spec.name != "addon_capabilities" {
            let summary = firstSentences(spec.description, 2)
            list.append(Entry(.other, id: "tool/\(spec.name)", kind: "tool", strong: spec.name + " " + spec.title, normal: spec.subtitle + " " + spec.description) {
                ["kind": "tool", "name": spec.name, "summary": summary]
            })
        }
        for (id, reason) in StudioCapabilities.permissionRows {
            list.append(Entry(.other, id: "permission/\(id)", kind: "permission", strong: id, normal: reason) {
                ["kind": "permission", "name": id, "summary": reason]
            })
        }
        for library in LoomPluginLibraries.declarations().libraries.values where library.name != "telegram" {
            for function in library.functions {
                let full = function.signature.hasPrefix(library.name + ".") ? function.signature : library.name + "." + function.signature
                let qualified = LoomDocs.qualifiedName(library.name, function.name)
                list.append(Entry(.other, id: "library/\(qualified)", kind: "function", strong: qualified, normal: function.summary) {
                    var card: [String: Any] = ["kind": "function", "name": full, "summary": function.summary]
                    if let permission = function.permission { card["permission"] = permission }
                    return card
                })
            }
        }
        return list
    }

    static func readEntry(_ source: TelegramReadSource) -> Entry {
        let name = source.rawValue.replacingOccurrences(of: "telegram.", with: "")
        let returnType = TelegramAPICatalog.function(named: source.rawValue)?.returnType ?? ""
        var weak: [String] = []
        if let sample = TelegramAPICatalog.sampleResult(source) { collectKeys(sample, depth: 0, into: &weak) }
        let choices = source.parameters.flatMap { $0.kind.choices }
        let delivery = source.isEventStream ? "event stream" : source.delivery.rawValue
        let parameterNames = source.parameters.map(\.name).joined(separator: " ")
        var entry = Entry(.data, id: source.rawValue, kind: "read", strong: name, normal: returnType + " " + parameterNames, choices: choices, weak: weak, source: source) {
            ["kind": "read", "name": signature(source.rawValue, source.parameters), "permission": source.permission.rawValue,
             "delivery": delivery, "use": readUse(source)]
        }
        entry.needs = neededIds(source.parameters)
        if source.isLive { entry.prior = 1.05 }
        return entry
    }

    static func collectKeys(_ value: Value, depth: Int, into keys: inout [String]) {
        guard depth < 3 else { return }
        switch value {
        case let .list(items):
            if let first = items.first { collectKeys(first, depth: depth, into: &keys) }
        case let .record(record):
            for key in record.keys {
                keys.append(key)
                if let inner = record[key] { collectKeys(inner, depth: depth + 1, into: &keys) }
            }
        default:
            break
        }
    }

    static func imageEntry() -> Entry {
        var normal = "image picture icon thumbnail avatar photo sticker gift asset png jpg"
        for form in LoomPluginImageHandle.forms { normal += " " + form.name + " " + form.shows }
        return Entry(.image, id: "images/Image", kind: "image", strong: "Image avatar photo", normal: normal) {
            ["kind": "view", "name": "Image(handle)", "summary": StudioCapabilities.imagesSummary]
        }
    }

    static func firstSentences(_ text: String, _ count: Int) -> String {
        var sentences: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == " ", let previous = current.dropLast().last, previous == "." || previous == "!" || previous == "?" {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                if sentences.count == count { break }
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if sentences.count < count, !rest.isEmpty { sentences.append(rest) }
        return sentences.joined(separator: " ")
    }
}

struct RecordNames {
    static let known: [(String, Set<String>)] = {
        let samples: [(String, Value)] = [
            ("Peer", TelegramReadRecords.peer(id: .null, kind: "", title: "")),
            ("Message", TelegramReadRecords.message(id: .null, peerId: .null, text: "", timestamp: 0, isIncoming: false)),
            ("Chat", TelegramReadRecords.chat(id: .null, peerId: .null, peer: .null, title: nil, lastMessageTimestamp: nil, unreadCount: 0, isUnread: false, isMuted: false)),
            ("Media", TelegramReadRecords.media(kind: "", id: .null, resourceId: nil, image: nil)),
            ("Presence", TelegramReadRecords.presence(status: "", isOnline: false)),
            ("Member", TelegramReadRecords.member(peer: .null, role: "")),
            ("Gift", TelegramReadRecords.gift(kind: "", id: "", title: .null, media: .null)),
            ("ProfileGift", TelegramReadRecords.profileGift(gift: .null, fromPeer: .null, date: 0, text: nil, isSavedToProfile: false, isPinned: false, number: nil, canUpgrade: false)),
            ("Call", TelegramReadRecords.callItem(id: .null, peerId: .null, peer: .null, timestamp: 0, isIncoming: false, isVideo: false, duration: nil, discardReason: nil, count: 0, messageIds: .null)),
            ("SavedTag", TelegramReadRecords.savedTag(reaction: .null, title: nil, count: 0)),
            ("StarsTransaction", TelegramReadRecords.starsTransaction(id: "", amount: 0, timestamp: 0)),
            ("ReactionCount", TelegramReadRecords.reactionCount(reaction: .null, count: 0, isSelected: false)),
            ("Reaction", TelegramReadRecords.reaction(kind: "")),
            ("Pack", TelegramReadRecords.pack(id: "", title: "", name: "", count: 0)),
            ("MessageEntity", TelegramReadRecords.messageEntity(kind: "", offset: 0, length: 0)),
            ("WebPage", TelegramReadRecords.webPage(url: ""))
        ]
        return samples.compactMap { name, value in
            guard case let .record(record) = value else { return nil }
            return (name, Set(record.keys))
        }
    }()

    var order: [String] = []
    var examples: [String: LoomRecord] = [:]

    static func name(_ record: LoomRecord) -> String? {
        let keys = Set(record.keys)
        return known.first { $0.1 == keys }?.0
    }

    mutating func shape(_ value: Value, depth: Int) -> String {
        switch value {
        case .null: return "nil"
        case .bool: return "Bool"
        case .int: return "Int"
        case .double: return "Double"
        case let .string(text): return Self.stringType(text)
        case .spans: return "Text"
        case let .list(items):
            guard let first = items.first else { return "[]" }
            return "[" + shape(first, depth: depth) + "]"
        case let .record(record):
            if let name = Self.name(record) {
                if examples[name] == nil {
                    order.append(name)
                    examples[name] = record
                }
                return name
            }
            guard depth < 2 else { return "{…}" }
            return "{" + fields(record, depth: depth + 1) + "}"
        }
    }

    mutating func fields(_ record: LoomRecord, depth: Int) -> String {
        var parts: [String] = []
        for key in record.keys {
            let value = record[key] ?? .null
            if value == .null {
                parts.append(key + "?")
            } else {
                parts.append(key + ": " + shape(value, depth: depth))
            }
        }
        return parts.joined(separator: ", ")
    }

    static func stringType(_ text: String) -> String {
        if text.hasPrefix("peer:") { return "PeerID" }
        if text.hasPrefix("message:") { return "MessageID" }
        if text.hasPrefix("media:") { return "MediaID" }
        return "String"
    }

    mutating func definitions() -> [String: String] {
        var out: [String: String] = [:]
        var index = 0
        while index < order.count {
            let name = order[index]
            if let record = examples[name] { out[name] = fields(record, depth: 1) }
            index += 1
        }
        return out
    }
}
