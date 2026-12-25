import Foundation

enum ExportHTMLTemplate: String, CaseIterable {
    case chatHeader, chatFooter, message, messagePhoto, messageInitials, service, media, overview, chatsPane
    case imageAttachment, videoAttachment, poll, webpage, pagination
    case indexBody, menuItem, profile, profileRow, entry, dialog, storyCell
    case themeStyle, modernStyle

    private enum Part {
        case literal(Substring)
        case field(String)
    }

    private var fileExtension: String {
        switch self {
        case .themeStyle, .modernStyle:
            return "css"
        default:
            return "html"
        }
    }

    private var keepsFinalNewline: Bool {
        switch self {
        case .chatFooter, .overview, .chatsPane, .indexBody, .profile, .themeStyle, .modernStyle:
            return false
        default:
            return true
        }
    }

    private static let templates = Result {
        try Dictionary(uniqueKeysWithValues: allCases.map { template in
            let source = try load(template.rawValue, template.fileExtension, keepsFinalNewline: template.keepsFinalNewline)
            return (template, try parse(source))
        })
    }

    static func load(_ name: String, _ fileExtension: String, keepsFinalNewline: Bool = false) throws -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: fileExtension, subdirectory: "Templates") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "Templates/\(name).\(fileExtension)"])
        }
        let raw = try String(contentsOf: url, encoding: .utf8)
        let text = raw.utf8.contains(0x0D) ? raw.replacingOccurrences(of: "\r\n", with: "\n", options: .literal) : raw
        return !keepsFinalNewline && text.hasSuffix("\n") ? String(text.dropLast()) : text
    }

    static func validate() throws {
        _ = try templates.get()
    }

    private static func parse(_ source: String) throws -> [Part] {
        var parts: [Part] = []
        var remainder = source[...]
        while let opening = remainder.range(of: "{{") {
            parts.append(.literal(remainder[..<opening.lowerBound]))
            remainder = remainder[opening.upperBound...]
            guard let closing = remainder.range(of: "}}") else {
                throw CocoaError(.fileReadCorruptFile)
            }
            parts.append(.field(String(remainder[..<closing.lowerBound])))
            remainder = remainder[closing.upperBound...]
        }
        parts.append(.literal(remainder))
        return parts
    }

    func render(_ fields: [String: String]) throws -> String {
        guard let parts = try Self.templates.get()[self] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var output = ""
        for part in parts {
            switch part {
            case let .literal(value):
                output += value
            case let .field(name):
                guard let value = fields[name] else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                output += value
            }
        }
        return output
    }
}
