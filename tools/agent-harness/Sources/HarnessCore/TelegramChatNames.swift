import Foundation

public final class TelegramChatNames {
    public typealias Call = (_ action: String, _ params: [String: Any], _ account: String) -> ActionOutcome

    public struct Name: Equatable {
        public let title: String
        public let person: Bool

        public init(title: String, person: Bool) {
            self.title = title
            self.person = person
        }
    }

    public static let lifetime: TimeInterval = 1800
    public static let slowPause: TimeInterval = 24 * 3600
    public static let wait: TimeInterval = 0.6
    public static let slowCall: TimeInterval = 1.5
    static let maximumMentions = 5
    static let minimumSkeleton = 3

    private let call: Call
    private let connected: () -> Bool
    private let journal: Journal?
    private let now: () -> Date
    private let lock = NSLock()
    private var loaded: [String: (names: [Name], date: Date)] = [:]
    private var loading: Set<String> = []
    private var pausedUntil: [String: Date] = [:]

    public init(journal: Journal?, now: @escaping () -> Date = Date.init, connected: @escaping () -> Bool = { true }, call: @escaping Call) {
        self.call = call
        self.connected = connected
        self.journal = journal
        self.now = now
    }

    public func mentioned(in text: String, account: String) -> [String] {
        guard let names = names(account: account) else {
            return []
        }
        return TelegramChatNames.mentions(of: names, in: text)
    }

    func names(account: String) -> [Name]? {
        lock.lock()
        let current = loaded[account]
        let paused = pausedUntil[account].map { $0 > now() } ?? false
        let fresh = current.map { now().timeIntervalSince($0.date) < TelegramChatNames.lifetime } ?? false
        let starting = !paused && !fresh && !loading.contains(account) && connected()
        if starting {
            loading.insert(account)
        }
        lock.unlock()
        guard starting else {
            return current?.names
        }
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.load(account: account)
            done.signal()
        }
        if current == nil {
            _ = done.wait(timeout: .now() + TelegramChatNames.wait)
        }
        lock.lock()
        defer { lock.unlock() }
        return loaded[account]?.names ?? current?.names
    }

    private func load(account: String) {
        var names: [Name] = []
        var failure: String?
        var slowest: TimeInterval = 0
        for (action, params, key) in [("list_chats", ["limit": 100] as [String: Any], ""), ("list_contacts", ["limit": 500] as [String: Any], "contacts")] {
            let started = now()
            let outcome = call(action, params, account)
            slowest = max(slowest, now().timeIntervalSince(started))
            switch outcome {
            case let .failure(message):
                failure = failure ?? message
            case let .success(data):
                let object = try? JSONSerialization.jsonObject(with: data)
                let items = key.isEmpty ? object as? [[String: Any]] : (object as? [String: Any])?[key] as? [[String: Any]]
                names += (items ?? []).compactMap { item in
                    (item["title"] as? String).map { Name(title: $0, person: !key.isEmpty || item["type"] as? String == "user") }
                }
            }
        }
        var unique: [Name] = []
        var index: [String: Int] = [:]
        for name in names where TelegramChatNames.indexable(name.title) {
            if let existing = index[name.title] {
                unique[existing] = Name(title: name.title, person: unique[existing].person || name.person)
            } else {
                index[name.title] = unique.count
                unique.append(name)
            }
        }
        let declined = failure?.hasPrefix("The user declined") == true
        let slow = slowest > TelegramChatNames.slowCall
        lock.lock()
        loading.remove(account)
        if declined {
            pausedUntil[account] = .distantFuture
        } else if slow {
            pausedUntil[account] = now().addingTimeInterval(TelegramChatNames.slowPause)
        }
        if failure == nil || !unique.isEmpty {
            loaded[account] = (unique, now())
        }
        lock.unlock()
        if declined {
            journal?.log("client", "chat names for account \(account): Telegram declined the chat list; not asking again until Dictator restarts")
        } else if slow {
            journal?.log("client", "chat names for account \(account): a list took \(String(format: "%.1f", slowest)) s (a confirmation or a slow Telegram); not loading them again for \(Int(TelegramChatNames.slowPause / 3600)) hours")
        }
    }

    public static func mentions(of titles: [String], in text: String) -> [String] {
        return mentions(of: titles.map { Name(title: $0, person: true) }, in: text)
    }

    public static func mentions(of names: [Name], in text: String) -> [String] {
        let words = tokens(text)
        guard !words.isEmpty else {
            return []
        }
        var full: [(position: Int, name: String)] = []
        var partial: [Int: [String]] = [:]
        for name in names where indexable(name.title) {
            let title = tokens(name.title)
            guard !title.isEmpty else {
                continue
            }
            if isIdeographic(name.title) {
                let wanted = TelegramFastPath.skeleton(name.title)
                if let index = words.firstIndex(where: { $0.script == .ideographic && $0.skeleton.contains(wanted) }) {
                    full.append((index, name.title))
                }
                continue
            }
            if title.count <= words.count, let start = (0 ... (words.count - title.count)).first(where: { start in zip(title, words[start ..< start + title.count]).allSatisfy { sameWord($0, $1) } }) {
                full.append((start, name.title))
                continue
            }
            guard name.person, title.count >= 2 else {
                continue
            }
            if let position = words.indices.first(where: { index in title.contains { $0.capitalized && $0.skeleton.count >= 3 && sameWord($0, words[index]) } }) {
                partial[position, default: []].append(name.title)
            }
        }
        let taken = Set(full.map(\.position))
        let unique = partial.filter { !taken.contains($0.key) && $0.value.count == 1 }.map { (position: $0.key, name: $0.value[0]) }
        return Array((full + unique).sorted { $0.position != $1.position ? $0.position < $1.position : $0.name.count > $1.name.count }.map(\.name).prefix(maximumMentions))
    }

    enum Script {
        case latin
        case cyrillic
        case ideographic
        case digit
        case other
    }

    struct Word: Equatable {
        let skeleton: String
        let folded: String
        let script: Script
        let capitalized: Bool
    }

    static func script(_ character: Character) -> Script? {
        guard let scalar = character.unicodeScalars.first?.value else {
            return nil
        }
        if character == "'" || character == "’" {
            return nil
        }
        if character.isNumber {
            return .digit
        }
        switch scalar {
        case 0 ..< 0x250, 0x1E00 ... 0x1EFF:
            return .latin
        case 0x400 ... 0x52F:
            return .cyrillic
        case 0x3040 ... 0x30FF, 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF, 0xAC00 ... 0xD7AF:
            return .ideographic
        default:
            return .other
        }
    }

    static func tokens(_ text: String) -> [Word] {
        var pieces: [(text: String, script: Script)] = []
        var current = ""
        var currentScript: Script?
        func flush() {
            if !current.isEmpty, let currentScript {
                pieces.append((current, currentScript))
            }
            current = ""
            currentScript = nil
        }
        for character in text {
            guard character.isLetter || character.isNumber || character == "'" || character == "’" else {
                flush()
                continue
            }
            let kind = script(character)
            if let kind, let existing = currentScript, kind != existing {
                flush()
            }
            if let kind {
                currentScript = kind
            }
            current.append(character)
        }
        flush()
        return pieces.map { piece in
            Word(skeleton: TelegramFastPath.skeleton(piece.text), folded: fold(piece.text), script: piece.script, capitalized: piece.text.first?.isUppercase == true)
        }.filter { !$0.skeleton.isEmpty }
    }

    static func fold(_ text: String) -> String {
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static let latinEndings: Set<String> = Set(["s", "es", "'s", "ista", "sta", "ssa", "lla", "lta", "lle", "ksi", "na", "ille", "ilta", "illa", "ssa", "in", "un", "den", "dan", "ten", "tan", "de", "da", "te", "ta", "ye", "ya", "le", "la", "ban", "ben", "bol", "rol", "tol", "nak", "nek", "nal", "nel", "hoz", "hez", "ra", "re", "val", "vel", "ig", "om", "em", "ovi", "ova", "owi", "em"].map(fold))

    static let cyrillicEndings: Set<String> = Set(["", "а", "я", "ы", "и", "е", "у", "ю", "ой", "ей", "ою", "ею", "ом", "ем", "ам", "ям", "ах", "ях", "ами", "ями", "ь", "й"].map(fold))

    static func sameWord(_ titleWord: Word, _ textWord: Word) -> Bool {
        guard titleWord.script == textWord.script else {
            return false
        }
        if titleWord.folded == textWord.folded {
            return true
        }
        switch titleWord.script {
        case .latin:
            let title = titleWord.folded
            let word = textWord.folded
            guard title.count >= 3, word.hasPrefix(title) else {
                return false
            }
            let ending = String(word.dropFirst(title.count))
            return latinEndings.contains(ending) || (title.count >= 4 && ["a", "e", "i", "n", "y"].contains(ending))
        case .cyrillic:
            let common = zip(titleWord.folded, textWord.folded).prefix(while: { $0 == $1 }).count
            guard common >= 3 else {
                return false
            }
            return cyrillicEndings.contains(String(titleWord.folded.dropFirst(common))) && cyrillicEndings.contains(String(textWord.folded.dropFirst(common)))
        case .ideographic, .digit, .other:
            return false
        }
    }

    static func indexable(_ name: String) -> Bool {
        return TelegramFastPath.skeleton(name).count >= (isIdeographic(name) ? 2 : minimumSkeleton)
    }

    static func isIdeographic(_ name: String) -> Bool {
        let letters = name.filter { $0.isLetter }
        return !letters.isEmpty && letters.allSatisfy { script($0) == .ideographic }
    }
}
