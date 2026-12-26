import Foundation
import InlineStickerLayer
import InputDataUI
import LoomCore
import PlatformServices; import FoundationUtils; import TelegramTheme
import InputView
import LoomUI

public final class ChatPlainLabel {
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

    private static let accessibleViews = NSHashTable<LoomView>.weakObjects()
    private static let accessibilityObserver = NotificationCenter.default.addObserver(
        forName: Platform.accessibilityTreeChanged, object: nil, queue: .main
    ) { _ in
        for view in accessibleViews.allObjects {
            view.runtime.set("accessibilityEnabled", .bool(Platform.accessibilityTreeEnabled))
            view.updateNow()
        }
    }

    private let registry = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let ink: LoomView
    public var view: LoomView { ink }
    public private(set) var label: TelegramTextLayout?

    public init() {
        ink = LoomView(document: Self.document, frame: .zero, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        ink.acceptsFocus = false
        ink.backgroundToken = "clear"
        ink.passesThroughUnpainted = true
        ink.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            ink.clipsToBounds = false
        }
        _ = Self.accessibilityObserver
        Self.accessibleViews.add(ink)
        ink.runtime.set("accessibilityEnabled", .bool(Platform.accessibilityTreeEnabled))
    }

    public func update(_ label: TelegramTextLayout) {
        let filter = presentation.contentFilter
        let textFilter = filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA)
        let filterChanged = ink.theme.hostTextContentFilter?.id != textFilter?.id
        let changed = self.label !== label || filterChanged
        let frame = CGRect(origin: view.frame.origin, size: label.layoutSize)
        guard changed || view.frame != frame else { return }
        if changed {
            self.label = label
            if filterChanged { ink.theme.hostTextContentFilter = textFilter }
        }
        ink.performPresentationUpdate {
            if changed {
                let content: Value
                if let hosted = Self.hostLayout(label) {
                    let generation = registry.register("text", hosted.withPaletteIdentity(ink.theme.identity))
                    content = LoomHostText.spans(id: "text", generation: generation, text: label.value.string)
                } else {
                    registry.unregister("text")
                    content = .list([])
                }
                ink.runtime.set("content", content)
                ink.runtime.set("size", .list([.double(label.layoutSize.width), .double(label.layoutSize.height)]))
                ink.runtime.set("visibleText", .string(label.value.string))
                ink.runtime.set("spoken", .string(String.spokenLabel(label.value.spoken)))
            }
            view.frame = frame
            ink.updateNow()
        }
    }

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
