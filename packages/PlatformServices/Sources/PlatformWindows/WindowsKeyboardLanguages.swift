import Foundation
import PlatformServices

public final class WindowsKeyboardLanguages {
    public struct Layout: Equatable {
        public let handle: UInt64
        public let languageTag: String?

        public init(handle: UInt64, languageTag: String? = nil) {
            self.handle = handle
            self.languageTag = languageTag
        }
    }

    private struct Entry {
        var handle: UInt64
        var language: String?
    }

    private static let primaryLanguages: [UInt16: String] = [
        0x01: "ar", 0x02: "bg", 0x03: "ca", 0x04: "zh", 0x05: "cs", 0x06: "da",
        0x07: "de", 0x08: "el", 0x09: "en", 0x0a: "es", 0x0b: "fi", 0x0c: "fr",
        0x0d: "he", 0x0e: "hu", 0x0f: "is", 0x10: "it", 0x11: "ja", 0x12: "ko",
        0x13: "nl", 0x15: "pl", 0x16: "pt", 0x17: "rm", 0x18: "ro", 0x19: "ru",
        0x1b: "sk", 0x1c: "sq", 0x1d: "sv", 0x1e: "th", 0x1f: "tr", 0x20: "ur",
        0x21: "id", 0x22: "uk", 0x23: "be", 0x24: "sl", 0x25: "et", 0x26: "lv",
        0x27: "lt", 0x28: "tg", 0x29: "fa", 0x2a: "vi", 0x2b: "hy", 0x2c: "az",
        0x2d: "eu", 0x2f: "mk", 0x32: "tn", 0x34: "xh", 0x35: "zu", 0x36: "af",
        0x37: "ka", 0x38: "fo", 0x39: "hi", 0x3a: "mt", 0x3b: "se", 0x3c: "ga",
        0x3d: "yi", 0x3e: "ms", 0x3f: "kk", 0x40: "ky", 0x41: "sw", 0x42: "tk",
        0x43: "uz", 0x44: "tt", 0x45: "bn", 0x46: "pa", 0x47: "gu", 0x48: "or",
        0x49: "ta", 0x4a: "te", 0x4b: "kn", 0x4c: "ml", 0x4d: "as", 0x4e: "mr",
        0x4f: "sa", 0x50: "mn", 0x51: "bo", 0x52: "cy", 0x53: "km", 0x54: "lo",
        0x56: "gl", 0x57: "kok", 0x5a: "syr", 0x5b: "si", 0x5d: "iu", 0x5e: "am",
        0x61: "ne", 0x62: "fy", 0x63: "ps", 0x64: "fil", 0x65: "dv",
    ]

    public private(set) var keyboardLanguages: [String] = []
    public private(set) var keyboardLanguage: String?

    private var entries: [Entry] = []
    private var pendingSelection: UInt64?
    private var observers: [UInt64: () -> Void] = [:]
    private var nextObserverID: UInt64 = 1

    public init(layouts: [Layout] = [], selection: UInt64? = nil) {
        updateLayouts(layouts)
        if let selection = selection {
            selectLayout(selection)
        }
    }

    public static func languageIdentifier(for handle: UInt64) -> (language: UInt16, isTemporary: Bool) {
        let low32 = UInt32(truncatingIfNeeded: handle)
        let lowWord = UInt16(truncatingIfNeeded: low32)
        return (lowWord, lowWord & 0xF000 == 0xF000)
    }

    public static func language(for layout: Layout) -> String? {
        let (identifier, temporary) = languageIdentifier(for: layout.handle)
        if !temporary {
            let primary = identifier & 0x03FF
            if let language = primaryLanguages[primary] {
                return language
            }
        }
        guard let tag = layout.languageTag else { return nil }
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }), trimmed.count <= 35 else { return nil }
        guard let code = Locale.Language(identifier: trimmed).languageCode?.identifier, code.count >= 2, code.count <= 3, code.allSatisfy({ $0.isLetter }) else { return nil }
        return code
    }

    public func updateLayouts(_ layouts: [Layout]) {
        entries = layouts.map { Entry(handle: $0.handle, language: WindowsKeyboardLanguages.language(for: $0)) }
        var seen: Set<String> = []
        var ordered: [String] = []
        for entry in entries {
            if let language = entry.language, seen.insert(language).inserted {
                ordered.append(language)
            }
        }
        let before = (keyboardLanguages, keyboardLanguage)
        keyboardLanguages = ordered
        refreshSelection()
        notifyIfNeeded(before)
    }

    public func selectLayout(_ handle: UInt64) {
        let before = (keyboardLanguages, keyboardLanguage)
        pendingSelection = handle
        refreshSelection()
        notifyIfNeeded(before)
    }

    public func observeSelectionChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = nextObserverID
        nextObserverID &+= 1
        if nextObserverID == 0 { nextObserverID = 1 }
        observers[id] = handler
        return PlatformBlockObservation { [weak self] in
            self?.observers[id] = nil
        }
    }

    private func refreshSelection() {
        guard let pending = pendingSelection else {
            keyboardLanguage = keyboardLanguages.first
            return
        }
        if let entry = entries.first(where: { $0.handle == pending }), let language = entry.language {
            keyboardLanguage = language
        } else {
            keyboardLanguage = keyboardLanguages.first
        }
    }

    private func notifyIfNeeded(_ before: ([String], String?)) {
        guard keyboardLanguages != before.0 || keyboardLanguage != before.1 else { return }
        for handler in observers.values {
            handler()
        }
    }
}
