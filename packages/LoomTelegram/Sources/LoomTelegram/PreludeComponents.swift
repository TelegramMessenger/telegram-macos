import Foundation

public struct LoomPreludeComponent: Equatable {
    public struct Parameter: Equatable {
        public var name: String
        public var defaultValue: String?

        public var required: Bool { defaultValue == nil }
    }

    public var name: String
    public var parameters: [Parameter]
    public var definition: String
    public var line: Int
    public var takesContent: Bool
    public var summary: String?

    public var signature: String {
        let listed = parameters.map { $0.name + ($0.defaultValue.map { ": " + $0 } ?? "") }
        return name + "(" + listed.joined(separator: ", ") + ")" + (takesContent ? " { … }" : "")
    }

    public var minimalCall: String {
        let required = parameters.filter(\.required).map { "\($0.name): \(Self.placeholder(for: $0.name))" }
        return name + "(" + required.joined(separator: ", ") + ")" + (takesContent ? " { Text(\"…\") }" : "")
    }

    static func placeholder(for name: String) -> String {
        switch name {
        case "id": return "\"row\""
        case "on", "selected", "enabled", "checked": return "true"
        case "count", "value", "page", "index": return "0"
        case "items", "titles", "tabs", "options", "steps": return "[]"
        default: return "\"…\""
        }
    }
}

public enum LoomPreludeComponents {
    public static let topic = "components"

    public static let all: [LoomPreludeComponent] = parse(LoomPrelude.telegram, docs: LoomPrelude.docs)

    public static func named(_ name: String) -> LoomPreludeComponent? {
        let bare = name.trimmingCharacters(in: CharacterSet(charactersIn: " `.(){}"))
        return all.first { $0.name == bare } ?? all.first { $0.name.caseInsensitiveCompare(bare) == .orderedSame }
    }

    public static func parse(_ prelude: String, docs: String?) -> [LoomPreludeComponent] {
        let lines = prelude.components(separatedBy: "\n")
        var summaries: [String: String] = [:]
        for row in docRows(docs) {
            for piece in row[0].split(separator: "`") {
                let name = piece.prefix(while: isIdentifier)
                if name.first?.isUppercase == true, summaries[String(name)] == nil { summaries[String(name)] = row.dropFirst().joined(separator: " | ") }
            }
        }
        var end = -1
        return lines.indices.compactMap { index in
            guard index > end, lines[index].hasPrefix("component ") else { return nil }
            let header = lines[index].dropFirst("component ".count)
            let name = header.prefix(while: isIdentifier)
            guard name.first?.isUppercase == true else { return nil }
            var depth = 0, opened = false
            for line in index..<lines.count {
                for char in lines[line] {
                    if char == "{" { opened = true; depth += 1 }
                    if char == "}" { depth -= 1 }
                }
                end = line
                if opened && depth <= 0 { break }
            }
            let definition = lines[index...end].joined(separator: "\n")
            let content = definition.range(of: #"(?<![\w.])content(?![\w.])"#, options: .regularExpression) != nil
            return LoomPreludeComponent(name: String(name), parameters: parseParameters(header.dropFirst(name.count)),
                                        definition: definition, line: index + 1, takesContent: content, summary: summaries[String(name)])
        }
    }

    private static func isIdentifier(_ char: Character) -> Bool { char.isLetter || char.isNumber || char == "_" }

    private static func parseParameters(_ text: Substring) -> [LoomPreludeComponent.Parameter] {
        guard text.first == "(" else { return [] }
        var result: [LoomPreludeComponent.Parameter] = []
        var start = text.index(after: text.startIndex)
        var depth = 0
        var quoted = false
        var escaped = false
        for index in text.indices.dropFirst() {
            let char = text[index]
            if escaped { escaped = false; continue }
            if quoted && char == "\\" { escaped = true; continue }
            if char == "\"" { quoted.toggle() }
            if quoted { continue }
            if depth == 0 && (char == "," || char == ")") {
                let parts = text[start..<index].split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if let name = parts.first, !name.isEmpty {
                    result.append(.init(name: name, defaultValue: parts.dropFirst().first))
                }
                if char == ")" { break }
                start = text.index(after: index)
            } else if "([{".contains(char) { depth += 1 }
            else if ")]}".contains(char) { depth -= 1 }
        }
        return result
    }

    private static func docRows(_ docs: String?) -> [[String]] {
        (docs ?? "").split(separator: "\n").filter { $0.hasPrefix("| `") }
            .map { $0.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } }.filter { $0.count >= 2 }
    }

    public struct Constant: Equatable {
        public var name, value: String
        public var role: String?
    }

    public static let constants: [Constant] = parseConstants(LoomPrelude.telegram, docs: LoomPrelude.docs)

    public static func parseConstants(_ prelude: String, docs: String?) -> [Constant] {
        var roles: [String: String] = [:]
        for cells in docRows(docs) where cells.count >= 3 {
            let name = cells[0].trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            if let first = name.first, first.isLowercase, !name.contains("(") { roles[name] = cells[2] }
        }
        return prelude.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("let ") else { return nil }
            let pieces = line.dropFirst(4).split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pieces.count == 2, !pieces[0].isEmpty, pieces[0].allSatisfy(isIdentifier) else { return nil }
            return Constant(name: pieces[0], value: pieces[1], role: roles[pieces[0]])
        }
    }

    public static var markdown: String { markdown(all, constants: constants) }

    public static func markdown(_ components: [LoomPreludeComponent], constants: [Constant] = []) -> String {
        var out = "# Telegram components (generated from the prelude)\n\n"
        out += "Every screen sees these components and constants without an import. Each section gives the signature with defaults, what it does and draws, a minimal call and the definition. `loom_component(name)` adds real usages from Telegram's screens; the design topic says when to use which.\n\n"
        if !constants.isEmpty {
            out += "## Constants\n\n"
            for constant in constants {
                out += "### \(constant.name)\n\n`let \(constant.name) = \(constant.value)`"
                if let role = constant.role { out += ": " + role }
                out += ". Use the name, not the number, wherever the value plays this role: a change to the constant (in the prelude, or `let \(constant.name) = …` in the user's components.loom) restyles every screen that uses it.\n\n"
            }
        }
        out += "## Components\n\n"
        for component in components {
            out += "### \(component.name)\n\n"
            out += "`\(component.signature)`\n\n"
            if let summary = component.summary { out += summary.replacingOccurrences(of: "<br>", with: "\n") + "\n\n" }
            out += "Minimal call: `\(component.minimalCall)`\n\n"
            out += "```loom\n\(component.definition)\n```\n\n"
        }
        return out
    }
}
