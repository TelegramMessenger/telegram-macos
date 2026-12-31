import Foundation
import PlatformServices
import TelegramRust

public protocol LinuxXKBInputHost: DesktopInputHost {
    var xkbLanguages: LinuxKeyboardLanguages { get }
}

public extension LinuxXKBInputHost {
    var keyboardLanguages: [String] { xkbLanguages.keyboardLanguages }
    var keyboardLanguage: String? { xkbLanguages.keyboardLanguage }
}

public struct LinuxKeyboardLanguages {
    public let keyboardLanguages: [String]
    public let keyboardLanguage: String?

    public struct Registry {
        private let languages: [String: [String]]

        public init?() {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: "/usr/share/X11/xkb/rules/evdev.xml")) else { return nil }
            self.init(systemRules: data)
        }

        init?(systemRules: Data) {
            let entries = (telegram_xkb_rules_parse(0, Array(systemRules), systemRules.count).bytes ?? []).split(separator: 0xFE).map {
                $0.split(separator: 0xFF, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            }
            guard !entries.isEmpty else { return nil }
            languages = Dictionary(entries.map { ($0[0], Array($0.dropFirst())) }, uniquingKeysWith: { _, last in last })
        }

        public func resolve(x11RulesNames: Data, activeGroup: Int) -> LinuxKeyboardLanguages? {
            let fields = x11RulesNames.split(separator: 0, omittingEmptySubsequences: false)
            guard fields.count == 6, fields[5].isEmpty else { return nil }
            return resolve(layouts: String(decoding: fields[2], as: UTF8.self),
                           variants: String(decoding: fields[3], as: UTF8.self), activeGroup: activeGroup)
        }

        public func resolve(gnomeSources: [(type: String, id: String)], activeSourceIndex: Int, ibusLanguages: [String: String] = [:]) -> LinuxKeyboardLanguages {
            resolve(gnomeSources.map { source -> [String] in
                if source.type == "ibus", let language = ibusLanguages[source.id] {
                    let code = language.prefix { $0 != "_" && $0 != "-" }.lowercased()
                    return PlatformLanguageTag.languageCode(code).map { [$0] } ?? []
                }
                guard source.type == "xkb" else { return [] }
                return xkbLanguages(source.id)
            }, activeGroup: activeSourceIndex)
        }

        public func resolve(layouts: String, variants: String = "", activeGroup: Int) -> LinuxKeyboardLanguages {
            let variants = variants.components(separatedBy: ",")
            return resolve(layouts.components(separatedBy: ",").enumerated().map { index, layout in
                let variant = variants.indices.contains(index) ? variants[index] : ""
                return xkbLanguages(layout + "+" + variant)
            }, activeGroup: activeGroup)
        }

        private func xkbLanguages(_ id: String) -> [String] {
            languages[id] ?? languages[String(id.prefix { $0 != "+" })] ?? []
        }

        private func resolve(_ groups: [[String]], activeGroup: Int) -> LinuxKeyboardLanguages {
            var current: String?
            var ordered: [String] = []
            for (index, codes) in groups.enumerated() {
                if index == activeGroup { current = codes.first }
                for code in codes where !ordered.contains(code) { ordered.append(code) }
            }
            return LinuxKeyboardLanguages(keyboardLanguages: ordered, keyboardLanguage: current)
        }
    }
}
