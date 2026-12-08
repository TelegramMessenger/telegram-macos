import AppKit
import LoomCore
import LoomTelegram

enum System { static let backingScale: CGFloat = 2 }

extension CGFloat {
    static let text: CGFloat = 13
    static let small: CGFloat = 11
}

extension NSFont {
    static func normal(_ size: CGFloat) -> NSFont { systemFont(ofSize: size) }
    static func code(_ size: CGFloat) -> NSFont { NSFont(name: "Menlo", size: size)! }
}

extension NSAttributedString {
    static func initialize(string: String, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }
}

extension NSMutableAttributedString {
    func append(string: String, color: NSColor, font: NSFont) {
        append(.initialize(string: string, color: color, font: font))
    }
}

extension String {
    func capitalizingFirstLetter() -> String { prefix(1).uppercased() + dropFirst() }
}

public func transactionLayoutFixture() -> LoomLibraries {
    let library = LoomLibraries(LoomTelegramLibraries.declarations)
    WalletDetailsLoomLibrary.implementPure(library)
    library.implement("walletDetails.hero") { args in
        guard case let .record(hero) = args[0] else { return .null }
        let subtitle = hero["subtitle"]?.text ?? ""
        return .record(["height": 120, "side": 24, "subtitle": .string(subtitle), "subtitleWidth": 100,
                        "subtitleSpans": .list([.record(["text": .string(subtitle)])]), "subtitleSpoken": .string(subtitle),
                        "description": "", "title": .list([.record(["text": hero["name"] ?? .null])])])
    }
    return library
}
