import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTelegramAPI

public enum LoomAgentDocs {
    public static let telegramTopic = "telegram"

    public static func install(_ base: LoomHostProfile = .telegram) {
        LoomHostProfile.current = hostProfile(base)
        LoomDocs.functionPrior = { library, _ in LoomTelegramLibraries.shared.contains(library) ? 1.5 : 0.6 }
    }

    public static func hostProfile(_ base: LoomHostProfile = .telegram) -> LoomHostProfile {
        var docs = base.docs
        docs[telegramTopic] = { telegramMarkdown }
        return LoomHostProfile(name: base.name, prelude: { base.prelude }, preludeDocs: { base.preludeDocs }, docs: docs,
                               libraries: { base.libraries() }, tooling: base.tooling)
    }

    public static let telegramMarkdown: String = {
        var out = "# Telegram data for add-ons (telegram.*)\n\n"
        out += "Add-ons, widgets and Loom Developer projects read Telegram through `import telegram`: a read is a live source (`state chats = nil from telegram.chats.list(folder: \"root\", count: 30)`) that re-arrives when the data changes, and every read needs the permission it names in plugin.json. A write (`telegram.write.*`) is a proposal from a foreground handler that the user approves in Telegram's own sheet. Telegram's own screens don't use these: they read through their screen libraries (`loom_api`).\n\n"
        let entries = StudioLookup.entries
        for (heading, kind) in [("Reads", "read"), ("Confirmed writes", "write")] {
            out += "## \(heading)\n\n"
            for entry in entries where entry.kind == kind {
                let section = entry.section
                out += "### \(entry.id)\n\n" + section.text + "\n\n"
            }
        }
        out += "## Unavailable\n\n"
        for area in TelegramAPICatalog.unavailableAreas {
            out += "- \(area.name): \(area.summary)\n"
        }
        return out
    }()

    static var examplesOverride: LoomScreenExampleIndex?

    public static var examplesIndex: LoomScreenExampleIndex { examplesOverride ?? LoomScreenExampleIndex.bundled }

    public static func examples(_ query: String, limit: Int = 12) -> [String: Any] {
        let term = query.lowercased().replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let words = term.split(separator: " ").filter { $0 != "skin" && $0 != "skins" }
        if !term.isEmpty, let guide = LoomPrelude.skinDocs {
            let recipes = guide.components(separatedBy: "\n### ").dropFirst().compactMap { section -> [String: String]? in
                guard let title = section.components(separatedBy: "\n").first,
                      let example = section.components(separatedBy: "```").dropFirst().first,
                      example.contains("loom_skin_create"),
                      term.contains("skin") || title.lowercased() == term,
                      words.allSatisfy({ title.lowercased().contains($0) || example.lowercased().contains($0) }) else { return nil }
                return ["title": title, "source": example.trimmingCharacters(in: .whitespacesAndNewlines)]
            }
            if !recipes.isEmpty {
                return ["query": query, "examples": Array(recipes.prefix(max(1, limit))), "guide": "loom_docs skins"]
            }
        }
        let index = examplesIndex
        guard !index.isEmpty else {
            return ["query": query, "examples": [], "note": "This Telegram build has no screen usage index."]
        }
        return index.search(query, limit: max(1, min(40, limit))).json
    }

    public static func component(_ raw: String) -> [String: Any] {
        guard let component = LoomPreludeComponents.named(raw) else {
            let names = LoomPreludeComponents.all.map(\.name)
            let bare = raw.trimmingCharacters(in: CharacterSet(charactersIn: " `.(){}")).lowercased()
            let close = names.filter { $0.lowercased().contains(bare) || (bare.count >= 4 && bare.contains($0.lowercased())) }
            var out: [String: Any] = ["error": "No prelude component named \(raw)."]
            out["didYouMean"] = close.isEmpty ? Array(names.prefix(40)) : close
            if LoomDocCatalog.viewEntries.contains(where: { $0.name == raw }) {
                out["note"] = "\(raw) is a built-in view; loom_docs(\"\(raw)\") prints its entry."
            }
            return out
        }
        var out: [String: Any] = [
            "name": component.name,
            "signature": component.signature,
            "parameters": component.parameters.map { parameter -> [String: Any] in
                var item: [String: Any] = ["name": parameter.name, "required": parameter.required]
                if let value = parameter.defaultValue { item["default"] = value }
                return item
            },
            "takesContent": component.takesContent,
            "minimalExample": component.minimalCall,
            "definition": component.definition
        ]
        if let summary = component.summary { out["summary"] = summary.replacingOccurrences(of: "<br>", with: "\n") }
        let guide = designMentions(component.name)
        if !guide.isEmpty { out["designGuide"] = guide }
        if let snippet = designSnippet(using: component.name) { out["designSnippet"] = snippet }
        let usages = examplesIndex.search(component.name, limit: 6)
        out["usages"] = usages.examples.map { ["screen": $0.screen, "line": $0.line, "code": $0.text] as [String: Any] }
        out["usedByScreens"] = usages.screenCount
        return out
    }

    static func designMentions(_ name: String, limit: Int = 4) -> [[String: String]] {
        guard let design = LoomDesignGuide.text else { return [] }
        let sections = LoomDocs.markdownSections(design, id: LoomDesignGuide.topic, topic: LoomDesignGuide.topic, kind: "design")
        let needles = ["`\(name)(", "`\(name)`", " \(name)(", "\(name) {"]
        return sections.filter { section in needles.contains { section.text.contains($0) } }.prefix(limit).map {
            ["id": $0.id, "title": $0.title]
        }
    }

    static func designSnippet(using name: String) -> String? {
        LoomDesignGuide.snippets.filter { $0.contains(name + "(") || $0.contains(name + " {") }.min { $0.utf8.count < $1.utf8.count }
    }

    static let apiIndex: LoomDocIndex = {
        var sections = LoomDocs.librarySections(LoomTelegramLibraries.registry())
        sections += StudioLookup.entries.filter { $0.kind == "read" || $0.kind == "write" }.map(\.section)
        return LoomDocIndex(sections)
    }()

    static let screenFunctions: [String: (library: LoomLibrary, function: LoomFunction)] = {
        var out: [String: (LoomLibrary, LoomFunction)] = [:]
        for library in LoomTelegramLibraries.registry().libraries.values {
            for function in library.functions {
                out[LoomDocs.qualifiedName(library.name, function.name)] = (library, function)
            }
        }
        return out
    }()

    public static func api(_ query: String, limit: Int = 8) -> [String: Any] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var names: [String] = []
        let exact = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "`()"))
        if screenFunctions[exact] != nil || StudioLookup.entriesByID[exact] != nil { names.append(exact) }
        let index = examplesIndex
        var ranked: [(id: String, score: Double)] = []
        for hit in apiIndex.rank(trimmed, limit: limit * 3) {
            let id = hit.section.id.hasPrefix("library/") ? String(hit.section.id.dropFirst("library/".count)) : hit.section.id
            guard screenFunctions[id] != nil || StudioLookup.entriesByID[id] != nil, !names.contains(id),
                  !ranked.contains(where: { $0.id == id }) else { continue }
            ranked.append((id, hit.score * usageWeight(index.screens(using: id).count)))
        }
        names += ranked.enumerated().sorted { lhs, rhs in
            lhs.element.score == rhs.element.score ? lhs.offset < rhs.offset : lhs.element.score > rhs.element.score
        }.map(\.element.id)
        let results = names.prefix(limit).compactMap { describe($0) }
        var out: [String: Any] = ["query": query, "functions": results]
        if results.isEmpty {
            out["note"] = "Nothing in the screen libraries or telegram.* matches \(query). Try other English words, a library name (navigate, chatList) or loom_docs(\"search \(query)\")."
        } else {
            out["note"] = "Screen libraries are imported by name (import navigate) and reach only what their screen is allowed to; telegram.* is for add-ons and needs the permission it names."
        }
        return out
    }

    static func usageWeight(_ screens: Int) -> Double {
        1 + 0.25 * log2(Double(1 + screens))
    }

    static func describe(_ name: String) -> [String: Any]? {
        if let found = screenFunctions[name] {
            let function = found.function
            let library = found.library
            let kind: String
            switch function.kind {
            case .pure: kind = "value"
            case .action: kind = "action"
            case .source: kind = "source"
            case .async: kind = "async"
            }
            var out: [String: Any] = [
                "name": name, "kind": kind, "library": library.name, "import": "import \(library.name)",
                "signature": function.signature.hasPrefix(library.name + ".") ? function.signature : library.name + "." + function.signature,
                "summary": function.summary, "access": function.access.name, "libraryScope": library.summary,
                "call": exampleCall(name, function)
            ]
            if let permission = LoomDocCatalog.extractPermission(from: function) { out["permission"] = permission }
            if let sensitive = function.sensitive { out["sensitive"] = String(describing: sensitive) }
            let screens = examplesIndex.screens(using: name)
            if !screens.isEmpty { out["usedIn"] = Array(screens.prefix(6)) }
            return out
        }
        guard let entry = StudioLookup.entriesByID[name] else { return nil }
        var card = entry.card()
        card["id"] = entry.id
        card["for"] = "add-ons (import telegram)"
        return card
    }

    static func exampleCall(_ name: String, _ function: LoomFunction) -> String {
        let required = function.parameters.prefix(max(0, function.parameters.count - function.optional))
        let call = name + "(" + required.joined(separator: ", ") + ")"
        let leaf = name.split(separator: ".").last.map(String.init) ?? "value"
        switch function.kind {
        case .source: return "state \(leaf) = nil from \(call)"
        case .async: return "let result = await \(call)"
        case .action: return "on tap() { \(call) }"
        case .pure: return "let \(leaf) = \(call)"
        }
    }

    public struct SearchHit: Equatable {
        public var id: String
        public var title: String
        public var kind: String
        public var excerpt: String
        public var bytes: Int
    }

    public static func search(_ query: String, limit: Int = 20) -> [SearchHit] {
        let hits = LoomDocs.searchIndex.rank(query, limit: limit)
        return hits.map { hit in
            SearchHit(id: hit.section.id, title: hit.section.title, kind: hit.section.kind,
                      excerpt: LoomDocText.excerpt(hit.section.text, matching: hit.matched), bytes: hit.section.text.utf8.count)
        }
    }

    public static func section(_ id: String) -> (title: String, text: String)? {
        guard let section = LoomDocs.searchIndex.section(id) else { return nil }
        return (section.title, section.text)
    }
}
