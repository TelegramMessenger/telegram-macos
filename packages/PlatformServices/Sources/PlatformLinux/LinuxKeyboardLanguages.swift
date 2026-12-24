import Foundation

public protocol LinuxXKBInputHost: LinuxInputHost {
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
            var reader = RulesReader()
            guard reader.read(systemRules), !reader.languages.isEmpty else { return nil }
            languages = reader.languages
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
                    return languageCode(code).map { [$0] } ?? []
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

private func languageCode(_ value: String) -> String? {
    guard (2...3).contains(value.utf8.count), value.utf8.allSatisfy({ (97...122).contains($0) }),
          !["und", "mul", "zxx", "mis"].contains(value) else { return nil }
    return Locale(identifier: value).languageCode
}

private struct RulesReader {
    var languages: [String: [String]] = [:]
    private var path: [String] = []
    private var layout = ""
    private var name = ""
    private var codes: [String] = []

    mutating func read(_ data: Data) -> Bool {
        var bytes = data[...]
        while let start = bytes.firstIndex(of: 60) {
            let text = bytes[..<start]
            bytes = bytes[start...]
            if bytes.starts(with: "<!--".utf8) {
                guard let end = bytes.range(of: Data("-->".utf8)) else { return false }
                bytes = bytes[end.upperBound...]
                continue
            }
            guard let end = bytes.firstIndex(of: 62) else { return false }
            let tag = bytes[..<end].dropFirst()
            bytes = bytes[bytes.index(after: end)...]
            if tag.first == 33 || tag.first == 63 { continue }
            let closing = tag.first == 47
            let token = tag.dropFirst(closing ? 1 : 0).prefix { $0 > 32 && $0 != 47 }
            guard !token.isEmpty else { return false }
            let name = String(decoding: token, as: UTF8.self)
            if closing {
                guard path.popLast() == name else { return false }
                if name == "name" || name == "iso639Id" || name == "configItem" {
                    finish(name, text: String(decoding: text, as: UTF8.self))
                }
            } else if tag.last != 47 {
                begin(name)
            }
        }
        return path.isEmpty
    }

    private mutating func begin(_ elementName: String) {
        path.append(elementName)
        if elementName == "layout" { layout = "" }
        if elementName == "configItem" {
            name = ""
            codes.removeAll(keepingCapacity: true)
        }
    }

    private mutating func finish(_ elementName: String, text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "name" where path.last == "configItem":
            name = value
        case "iso639Id" where path.last == "languageList":
            guard value.utf8.count == 3, let code = languageCode(value) else { return }
            codes.append(code)
        case "configItem" where !name.isEmpty:
            if path == ["xkbConfigRegistry", "layoutList", "layout"] {
                layout = name
                languages[name] = codes
            } else if path == ["xkbConfigRegistry", "layoutList", "layout", "variantList", "variant"], !layout.isEmpty, !codes.isEmpty {
                languages[layout + "+" + name] = codes
            }
        default: break
        }
    }
}
