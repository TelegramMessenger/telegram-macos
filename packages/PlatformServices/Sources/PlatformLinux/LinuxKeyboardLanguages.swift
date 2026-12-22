import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum LinuxKeyboardLanguages {
    public struct Resolution: Equatable {
        public let keyboardLanguages: [String]
        public let keyboardLanguage: String?

        public init(keyboardLanguages: [String], keyboardLanguage: String?) {
            self.keyboardLanguages = keyboardLanguages
            self.keyboardLanguage = keyboardLanguage
        }
    }

    public struct Group: Equatable {
        public let layout: String
        public let variant: String?

        public init(layout: String, variant: String? = nil) {
            self.layout = layout
            self.variant = variant
        }
    }

    struct Entry {
        var languages: [String]
        var variants: [String: [String]]
    }

    public final class Registry {
        private let entries: [String: Entry]

        public convenience init?(parsingRules data: Data) {
            let collector = RulesCollector()
            let parser = XMLParser(data: data)
            parser.delegate = collector
            guard parser.parse(), !collector.malformed, !collector.entries.isEmpty else { return nil }
            self.init(entries: collector.entries)
        }

        public convenience init?(rulesAt url: URL) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            self.init(parsingRules: data)
        }

        public convenience init?(installedAt root: URL = URL(fileURLWithPath: "/usr/share/X11/xkb/rules")) {
            for name in ["evdev.xml", "base.xml"] {
                let url = root.appendingPathComponent(name)
                if let data = try? Data(contentsOf: url), let registry = Registry(parsingRules: data) {
                    self.init(entries: registry.entries)
                    return
                }
            }
            return nil
        }

        private init(entries: [String: Entry]) {
            self.entries = entries
        }

        public var layoutNames: [String] {
            entries.keys.sorted()
        }

        public func languages(forLayout layout: String, variant: String? = nil) -> [String] {
            guard let entry = entries[layout] else { return [] }
            if let variant = variant, let list = entry.variants[variant], !list.isEmpty {
                return list
            }
            return entry.languages
        }

        public func resolve(groups: [Group], activeGroup group: Int) -> Resolution? {
            guard !groups.isEmpty else { return nil }
            var positions: [Int?] = []
            var ordered: [String] = []
            for entry in groups {
                var position: Int?
                for language in languages(forLayout: entry.layout, variant: entry.variant) {
                    let index = ordered.firstIndex(of: language) ?? ordered.count
                    if index == ordered.count {
                        ordered.append(language)
                    }
                    if position == nil {
                        position = index
                    }
                }
                positions.append(position)
            }
            let language = group >= 0 && group < positions.count ? positions[group].flatMap { ordered[$0] } : nil
            return Resolution(keyboardLanguages: ordered, keyboardLanguage: language)
        }
    }
}

private final class RulesCollector: NSObject, XMLParserDelegate {
    var entries: [String: LinuxKeyboardLanguages.Entry] = [:]
    var malformed = false

    private var path: [String] = []
    private var itemName: String?
    private var itemLanguages: [String] = []
    private var layoutName: String?
    private var layoutLanguages: [String] = []
    private var layoutVariants: [(name: String, languages: [String])] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        path.append(elementName)
        if elementName == "configItem" {
            itemName = nil
            itemLanguages = []
        } else if elementName == "layout", path.count >= 2, path[path.count - 2] == "layoutList" {
            layoutName = nil
            layoutLanguages = []
            layoutVariants = []
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard path.count >= 2 else { return }
        let element = path[path.count - 1]
        let parent = path[path.count - 2]
        if element == "name", parent == "configItem" {
            itemName = (itemName ?? "") + trimmed
        } else if element == "iso639Id", parent == "languageList" {
            let canonical = Locale.Language(identifier: trimmed).languageCode?.identifier ?? trimmed
            itemLanguages.append(canonical)
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "configItem" {
            if path.count >= 4, path[path.count - 2] == "variant" {
                if let name = itemName {
                    layoutVariants.append((name, itemLanguages))
                }
            } else if path.count >= 3, path[path.count - 2] == "layout" {
                layoutName = itemName
                layoutLanguages = itemLanguages
            }
            itemName = nil
            itemLanguages = []
        } else if elementName == "layout", path.count >= 2, path[path.count - 1] == "layout" {
            if let name = layoutName {
                var variants: [String: [String]] = [:]
                for variant in layoutVariants {
                    variants[variant.name] = variant.languages
                }
                entries[name] = LinuxKeyboardLanguages.Entry(languages: layoutLanguages, variants: variants)
            }
        }
        if !path.isEmpty {
            path.removeLast()
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        malformed = true
    }
}

public protocol LinuxXKBInputHost: LinuxInputHost {
    var keyboardGroups: [LinuxKeyboardLanguages.Group] { get }
    var activeKeyboardGroup: Int { get }
    var keyboardLanguagesRegistry: LinuxKeyboardLanguages.Registry? { get }
}

public extension LinuxXKBInputHost {
    private var keyboardResolution: LinuxKeyboardLanguages.Resolution? {
        keyboardLanguagesRegistry?.resolve(groups: keyboardGroups, activeGroup: activeKeyboardGroup)
    }

    var keyboardLanguages: [String] {
        keyboardResolution?.keyboardLanguages ?? []
    }

    var keyboardLanguage: String? {
        keyboardResolution?.keyboardLanguage
    }
}
