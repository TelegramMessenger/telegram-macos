import Foundation
#if os(Linux) || os(Windows)
import FoundationXML
#endif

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
            let reader = RulesReader()
            let parser = XMLParser(data: systemRules)
            parser.shouldResolveExternalEntities = false
            parser.delegate = reader
            guard parser.parse(), parser.parserError == nil, !reader.languages.isEmpty else { return nil }
            languages = reader.languages
        }

        public func resolve(layouts: String, variants: String = "", activeGroup: Int) -> LinuxKeyboardLanguages {
            let variants = variants.components(separatedBy: ",")
            var current: String?
            var ordered: [String] = []
            for (index, layout) in layouts.components(separatedBy: ",").enumerated() {
                let variant = variants.indices.contains(index) ? variants[index] : ""
                let codes = languages[layout + "+" + variant] ?? languages[layout] ?? []
                if index == activeGroup { current = codes.first }
                for code in codes where !ordered.contains(code) { ordered.append(code) }
            }
            return LinuxKeyboardLanguages(keyboardLanguages: ordered, keyboardLanguage: current)
        }
    }
}

private final class RulesReader: NSObject, XMLParserDelegate {
    var languages: [String: [String]] = [:]
    private var path: [String] = []
    private var text = ""
    private var layout = ""
    private var name = ""
    private var codes: [String] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        path.append(elementName)
        text = ""
        if elementName == "layout" { layout = "" }
        if elementName == "configItem" {
            name = ""
            codes.removeAll(keepingCapacity: true)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        path.removeLast()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "name" where path.last == "configItem":
            name = value
        case "iso639Id" where path.last == "languageList":
            guard value.utf8.count == 3, value.utf8.allSatisfy({ (97...122).contains($0) }),
                  !["und", "mul", "zxx", "mis"].contains(value),
                  let code = Locale(identifier: value).languageCode else { return }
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
