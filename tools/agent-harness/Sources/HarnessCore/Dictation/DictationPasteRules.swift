import Foundation

public enum DictationChromium {
    public static let clipboardRace: ClosedRange<UInt32> = 155 ... 156

    public static func majorVersion(_ version: String) -> UInt32? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else {
            return nil
        }
        let numbers = parts.compactMap { part -> UInt32? in
            part.allSatisfy(\.isASCII) ? UInt32(part) : nil
        }
        return numbers.count == 4 ? numbers[0] : nil
    }

    public static func majorVersions(bundle: URL, fileManager: FileManager = .default) -> [UInt32] {
        let frameworks = bundle.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        let names = (try? fileManager.contentsOfDirectory(atPath: frameworks.path)) ?? []
        return names.filter { $0.hasSuffix("Framework.framework") }.flatMap { name -> [UInt32] in
            let versions = frameworks.appendingPathComponent(name, isDirectory: true).appendingPathComponent("Versions", isDirectory: true)
            return ((try? fileManager.contentsOfDirectory(atPath: versions.path)) ?? []).compactMap(majorVersion)
        }
    }

    public static func hasClipboardRace(bundle: URL, fileManager: FileManager = .default) -> Bool {
        majorVersions(bundle: bundle, fileManager: fileManager).contains { clipboardRace.contains($0) }
    }
}

public struct DictationPasteApp: Equatable, Sendable {
    public var pid: Int32
    public var bundleIdentifier: String?
    public var bundleURL: URL?
    public var isTeleharness: Bool

    public init(pid: Int32, bundleIdentifier: String? = nil, bundleURL: URL? = nil, isTeleharness: Bool = false) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.bundleURL = bundleURL
        self.isTeleharness = isTeleharness
    }
}

public enum DictationPasteMode: Equatable, Sendable {
    case `continue`
    case standalone
    case copyOnly
}

public struct DictationKeyboardMove: Equatable, Sendable {
    public var pid: pid_t
    public var app: String?

    public init(pid: pid_t, app: String?) {
        self.pid = pid
        self.app = app
    }
}

public enum DictationPasteRoute: Equatable, Sendable {
    case paste
    case reactivate(DictationPasteApp)
    case copy(String)
    case secureField
}

public enum DictationPasteOutcome: Equatable, Sendable {
    case pasted
    case typed
    case copied(String)
    case secureField
    case cancelled
    case failed(String)

    public var message: String? {
        switch self {
        case .pasted, .typed, .cancelled:
            return nil
        case .copied(let message), .failed(let message):
            return message
        case .secureField:
            return DictationPasteRules.secureFieldMessage
        }
    }
}

public enum DictationPasteRules {
    public static let copiedMessage = CoreL10n.tr("dictationPasteRules.copied.press.v")//TODOLANG
    public static let secureFieldMessage = CoreL10n.tr("dictationPasteRules.password.field.not.pasted")//TODOLANG
    public static let agentDesktopMessage = CoreL10n.tr("dictationPasteRules.the.agent.s.desktop.doesn.t.share.this")//TODOLANG
    public static let keyboardMovedMessage = CoreL10n.tr("dictationPasteRules.another.app.took.the.keyboard.copied.press.v")//TODOLANG
    public static let activationPoll = 10 * DictationClock.millisecond
    public static let activationLimit = 220 * DictationClock.millisecond
    public static let activationSettle = 25 * DictationClock.millisecond
    public static let modifierPoll = 10 * DictationClock.millisecond
    public static let modifierLimit = 350 * DictationClock.millisecond
    public static let secureSubrole = "AXSecureTextField"

    public static func route(mode: DictationPasteMode, press: DictationPasteApp?, front: DictationPasteApp?, secureAtPress: Bool, secureNow: Bool, trusted: Bool, agentDesktopKey: Bool, secureInput: Bool = false, keyboardMoved: DictationKeyboardMove? = nil) -> DictationPasteRoute {
        if secureAtPress || secureNow {
            return .secureField
        }
        if mode == .copyOnly || !trusted || secureInput {
            return .copy(copiedMessage)
        }
        if front?.isTeleharness == true {
            if let press, !press.isTeleharness {
                return .reactivate(press)
            }
            if agentDesktopKey {
                return .copy(agentDesktopMessage)
            }
        }
        if let keyboardMoved {
            return .copy(keyboardMovedMessage(to: keyboardMoved.app))
        }
        return .paste
    }

    public static func keyboardMovedMessage(to app: String?) -> String {
        guard let app, !app.isEmpty else {
            return keyboardMovedMessage
        }
        return CoreL10n.tr("dictationPasteRules.took.the.keyboard.copied.press.v", CoreL10n.argument(app))//TODOLANG
    }

    public static func keyboardMoved(atPress: pid_t?, pressApp: pid_t?, now: pid_t?) -> Bool {
        guard let atPress, let now else {
            return false
        }
        return now != atPress && now != pressApp
    }

    public static func resetsContinuation(press: DictationPasteApp?, front: DictationPasteApp?) -> Bool {
        guard let press, let front else {
            return true
        }
        return press.pid != front.pid
    }

    public static func text(_ text: String, continuing previous: String?) -> String {
        guard let previous else {
            return text
        }
        return DictationText.join(previous: previous, next: text)
    }
}

public struct DictationContinuation: Equatable, Sendable {
    public var revision: UInt64
    public var inserted: String

    public init(revision: UInt64, inserted: String) {
        self.revision = revision
        self.inserted = inserted
    }

    public static func previous(_ continuation: DictationContinuation?, mode: DictationPasteMode, revision: UInt64) -> String? {
        guard mode == .continue, let continuation, continuation.revision == revision else {
            return nil
        }
        return continuation.inserted
    }
}

public struct DictationLiveTyping: Equatable, Sendable {
    public static let pasteThreshold = 240

    public private(set) var source = ""
    public private(set) var typed = ""
    public private(set) var halted = false
    public var previous: String?
    public var started = false

    public init(previous: String? = nil) {
        self.previous = previous
    }

    public init(previous: String?, consumed: String, typed: String) {
        self.previous = previous
        self.source = consumed
        self.typed = typed
        self.started = true
    }

    public static func allows(route: DictationPasteRoute, press: DictationPasteApp?, front: DictationPasteApp?, sameElement: Bool) -> Bool {
        guard route == .paste, let press, let front, press.pid == front.pid else {
            return false
        }
        return sameElement
    }

    public static func enabled(settings: DictationSettings, update: DictationTranscriptUpdate) -> Bool {
        settings.typesLive && !settings.copyOnly && update.decided && !DictationText.clean(update.committed).isEmpty
    }

    public mutating func chunk(committed: String) -> String? {
        guard !halted else {
            return nil
        }
        let committed = DictationText.clean(committed)
        guard !committed.isEmpty else {
            return nil
        }
        let addition: String
        if source.isEmpty {
            addition = committed
        } else if committed.hasPrefix(source) {
            addition = String(committed.dropFirst(source.count))
        } else {
            halted = true
            return nil
        }
        guard !DictationText.clean(addition).isEmpty else {
            return nil
        }
        let text = typed.isEmpty ? DictationPasteRules.text(DictationText.clean(addition), continuing: previous) : Self.spaced(after: typed, addition)
        source = committed
        typed += text
        return text
    }

    public mutating func remainder(final: String) -> String {
        let final = DictationText.clean(final)
        guard !typed.isEmpty else {
            return DictationPasteRules.text(final, continuing: previous)
        }
        let rest = DictationLanguageText.remainder(final, after: source)
        guard !DictationText.clean(rest).isEmpty else {
            return ""
        }
        let text = Self.spaced(after: typed, rest)
        typed += text
        source = final
        return text
    }

    static func spaced(after head: String, _ tail: String) -> String {
        String(DictationLanguageText.join(head, tail).dropFirst(head.count))
    }

    public mutating func halt() {
        halted = true
    }

    public func adds(_ committed: String) -> Bool {
        !halted && DictationText.clean(committed) != source
    }

    public static func pastes(_ text: String) -> Bool {
        text.count > pasteThreshold
    }
}

public enum DictationKeyRouting {
    public static func canReachText(pid: Int32, own: Int32, onMain: Bool) -> Bool {
        return pid != own || onMain
    }

    public static func misrouted<Window>(focusedWindow: Window?, elementWindow: Window?, equal: (Window, Window) -> Bool) -> Bool {
        guard let focusedWindow, let elementWindow else {
            return false
        }
        return !equal(focusedWindow, elementWindow)
    }

    public static func inserted(before: Int?, after: Int?, text: String) -> Bool {
        guard let before, let after else {
            return false
        }
        return after - before >= (text as NSString).length
    }
}

public struct DictationTypistQueue<Item> {
    private var items: [(due: UInt64, item: Item)] = []

    public init() {
    }

    public var isEmpty: Bool {
        items.isEmpty
    }

    public mutating func add(_ item: Item, due: UInt64) {
        items.append((due, item))
    }

    public mutating func next(now: UInt64) -> Item? {
        guard let first = items.first, first.due <= now else {
            return nil
        }
        items.removeFirst()
        return first.item
    }
}
