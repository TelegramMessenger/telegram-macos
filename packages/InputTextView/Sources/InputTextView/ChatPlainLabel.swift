import Foundation
import InlineText
import InputDataUI
import LoomCore
import PlatformServices; import FoundationUtils; import TelegramTheme
import InputView
import LoomUI

public enum ChatPlainLabel {
    private static let document = (try? LoomScreenSource.bundled(id: "input.chat-label.ink", bundle: .module).bundledDocument())
        ?? Document(nodes: [Node(kind: .spacer)])

    private static let evaluator = LoomDocumentEvaluator(id: "input.chat-label.ink", document: document, trust: .app)

    public static func characterRange(_ range: NSRange, textLength: Int, cursor: Int, forward: Bool, stopsAtEnd: Bool = false) -> NSRange? {
        guard case let .record(result)? = evaluator.value("moveCharacter", [.int(range.location), .int(range.length), .int(textLength), .int(cursor), .bool(forward), .bool(stopsAtEnd)], slot: "output"),
              let location = result["location"]?.asInt, let length = result["length"]?.asInt else { return nil }
        return NSRange(location: location, length: length)
    }

    private static let inkInset: CGSize = {
        let insets = document.state.first { $0.name == "inkInset" }?.initial.asList ?? []
        guard insets.count == 2, let width = insets[0].asDouble, let height = insets[1].asDouble else { return CGSize(width: 2, height: 3) }
        return CGSize(width: width, height: height)
    }()

    private static let vouchedKeys = Set([
        TextInputAttributes.spoiler, TextInputAttributes.embedded, TextInputAttributes.customEmoji, TextInputAttributes.textUrl,
        TextInputAttributes.textMention, TextInputAttributes.formattedDate, .link
    ].map(\.rawValue))

    public static func hostLayout(_ label: TelegramTextLayout) -> LoomHostTextLayout? {
        guard label.lineCount > 0, !label.value.markKeys.contains(TextInputAttributes.quote.rawValue) else { return nil }
        let canvas = CGSize(width: label.layoutSize.width + inkInset.width * 2, height: label.layoutSize.height + inkInset.height * 2)
        return LoomHostTextLayout(lines: label.lines.map(\.line), origins: label.drawnOrigins, size: label.layoutSize, lineHeight: label.drawnLineHeight,
                                  string: label.value.string, paletteIdentity: 0, supported: true, vouchedKeys: vouchedKeys,
                                  spoilers: hiddenSpoilers(label), spoilerColor: label.spoilerColor?.withAlphaComponent(1).cgColor,
                                  spoilerMaskBounds: CGRect(origin: .zero, size: canvas))
    }

    private static func hiddenSpoilers(_ label: TelegramTextLayout) -> [(range: NSRange, rect: CGRect)] {
        guard label.spoilerColor != nil else { return [] }
        return label.value.spoilerRanges.flatMap { range in label.shape.coverRects(for: range).map { (range: range, rect: $0.1) } }
    }
}
