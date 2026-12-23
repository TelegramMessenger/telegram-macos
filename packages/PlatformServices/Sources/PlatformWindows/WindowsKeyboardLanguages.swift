import Foundation

public final class WindowsKeyboardLanguages {
    public struct Layout: Equatable {
        public let handle: UInt64
        public let language: String?

        public init(handle: UInt64, languageTag: String? = nil) {
            self.handle = handle
            let id = UInt32(handle & 0xffff)
            if handle == 0 {
                language = nil
            } else if let tag = languageTag, let code = Self.languageCode(tag) {
                language = code
            } else if id & 0x3ff != 0, let locale = NSLocale.localeIdentifier(fromWindowsLocaleCode: id) {
                language = Self.languageCode(locale)
            } else {
                language = nil
            }
        }

        private static func languageCode(_ tag: String) -> String? {
            guard !tag.isEmpty, tag.utf8.count <= 85 else { return nil }
            let parts = tag.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "_" }
            guard let first = parts.first, (2...3).contains(first.count),
                  first.allSatisfy({ $0.isASCII && $0.isLetter }),
                  parts.dropFirst().allSatisfy({ part in
                      (1...8).contains(part.count) && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                  }), let code = Locale(identifier: tag).languageCode?.lowercased(),
                  !["und", "mul", "mis", "zxx"].contains(code) else { return nil }
            return code
        }
    }

    private struct State {
        let installed: [Layout]
        let active: Layout?

        init(installed: [Layout], active: Layout?) {
            self.active = active
            if let active {
                self.installed = installed.map { $0.handle == active.handle ? active : $0 }
            } else {
                self.installed = installed
            }
        }

        var languages: [String] {
            var seen = Set<String>()
            var result = installed.compactMap(\.language).filter { seen.insert($0).inserted }
            if let current = active?.language, seen.insert(current).inserted { result.append(current) }
            return result
        }
    }

    public let keyboardSelectionDidChange = Notification.Name("PlatformWindows.keyboardSelectionDidChange")
    private let center: NotificationCenter
    private let lock = NSLock()
    private var state = State(installed: [], active: nil)

    public init(center: NotificationCenter = .default) { self.center = center }

    private var snapshot: State {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public var keyboardLanguages: [String] { snapshot.languages }
    public var keyboardLanguage: String? { snapshot.active?.language }

    public func refresh(installed: [Layout], active: Layout?) {
        update { _ in State(installed: installed, active: active) }
    }

    public func inputLanguageChanged(to layout: Layout) {
        update { State(installed: $0.installed, active: layout) }
    }

    private func update(_ transform: (State) -> State) {
        lock.lock()
        let previous = state
        let next = transform(previous)
        state = next
        lock.unlock()
        if previous.active != next.active || previous.languages != next.languages {
            center.post(name: keyboardSelectionDidChange, object: self)
        }
    }
}
