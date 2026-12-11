import Cocoa
import LoomCore

final class ChatInputRootLoomLayout {
    struct Input: Equatable {
        private static let shape = LoomShape.of(sorted: [
            "attachH", "attachW", "botH", "botPillH", "botPillW", "botPillX", "botPillY", "botW",
            "bottomHeight", "chipsH", "contentHeight", "edge", "fieldH", "fieldInset", "gap",
            "glassBottomMargin", "hasBotMenu", "hasChips", "inField", "inputBottomInset",
            "keyboardInset", "keyboardShown", "keyboardSide", "sendH", "sendW", "w",
        ])

        var width: CGFloat
        var keyboardShown: Bool
        var bottomHeight: CGFloat
        var contentHeight: CGFloat
        var edge: CGFloat
        var gap: CGFloat
        var inputBottomInset: CGFloat
        var glassBottomMargin: CGFloat
        var keyboardInset: CGFloat
        var keyboardSide: CGFloat
        var botMenu: (size: NSSize, pill: NSRect)?
        var attachSize: NSSize
        var hasChips: Bool
        var inField: Bool
        var sendSize: NSSize
        var fieldInset: CGFloat
        var fieldHeight: CGFloat
        var chipsHeight: CGFloat

        static func == (lhs: Input, rhs: Input) -> Bool {
            lhs.width == rhs.width &&
                lhs.keyboardShown == rhs.keyboardShown &&
                lhs.bottomHeight == rhs.bottomHeight &&
                lhs.contentHeight == rhs.contentHeight &&
                lhs.edge == rhs.edge &&
                lhs.gap == rhs.gap &&
                lhs.inputBottomInset == rhs.inputBottomInset &&
                lhs.glassBottomMargin == rhs.glassBottomMargin &&
                lhs.keyboardInset == rhs.keyboardInset &&
                lhs.keyboardSide == rhs.keyboardSide &&
                lhs.botMenu?.size == rhs.botMenu?.size &&
                lhs.botMenu?.pill.minX == rhs.botMenu?.pill.minX &&
                lhs.botMenu?.pill.minY == rhs.botMenu?.pill.minY &&
                lhs.botMenu?.pill.width == rhs.botMenu?.pill.width &&
                lhs.botMenu?.pill.height == rhs.botMenu?.pill.height &&
                lhs.attachSize == rhs.attachSize &&
                lhs.hasChips == rhs.hasChips &&
                lhs.inField == rhs.inField &&
                lhs.sendSize == rhs.sendSize &&
                lhs.fieldInset == rhs.fieldInset &&
                lhs.fieldHeight == rhs.fieldHeight &&
                lhs.chipsHeight == rhs.chipsHeight
        }

        var value: Value {
            .record(LoomRecord(shape: Self.shape, values: [
                .double(Double(attachSize.height)),
                .double(Double(attachSize.width)),
                .double(Double(botMenu?.size.height ?? 0)),
                .double(Double(botMenu?.pill.height ?? 0)),
                .double(Double(botMenu?.pill.width ?? 0)),
                .double(Double(botMenu?.pill.minX ?? 0)),
                .double(Double(botMenu?.pill.minY ?? 0)),
                .double(Double(botMenu?.size.width ?? 0)),
                .double(Double(bottomHeight)),
                .double(Double(chipsHeight)),
                .double(Double(contentHeight)),
                .double(Double(edge)),
                .double(Double(fieldHeight)),
                .double(Double(fieldInset)),
                .double(Double(gap)),
                .double(Double(glassBottomMargin)),
                .bool(botMenu != nil),
                .bool(hasChips),
                .bool(inField),
                .double(Double(inputBottomInset)),
                .double(Double(keyboardInset)),
                .bool(keyboardShown),
                .double(Double(keyboardSide)),
                .double(Double(sendSize.height)),
                .double(Double(sendSize.width)),
                .double(Double(width)),
            ]))
        }
    }

    struct Frames: Equatable {
        let keyboardGlass: NSRect
        let bottom: NSRect
        let content: NSRect
        let botMenu: NSRect?
        let attach: NSRect
        let field: NSRect
        let send: NSRect
        let attachGlass: NSRect?
        let textGlass: NSRect
        let voiceGlass: NSRect?
        let botMenuGlass: NSRect?
        let keyboardGhost: NSRect
    }

    private let slotLayout: ChatLoomSlotLayout
    private var last: (input: Input, frames: Frames)?
    private var previous: (input: Input, frames: Frames)?
    private let defaults: LoomRecord

    init(document: Document, trust: LoomTrust) {
        slotLayout = ChatLoomSlotLayout(document: document, trust: trust)
        if case let .record(record)? = document.state.first(where: { $0.name == "g" })?.initial {
            defaults = record
        } else {
            defaults = LoomRecord()
        }
    }

    func metric(_ key: String, fallback: CGFloat) -> CGFloat {
        guard let value = defaults[key]?.asFiniteDouble else { return fallback }
        return max(0, CGFloat(value))
    }

    convenience init?() {
        guard let document = ChatInputDocumentKinds.document("chat.input") else { return nil }
        self.init(document: document, trust: .app)
    }

    func frames(_ input: Input) -> Frames? {
        if let last, last.input == input {
            return last.frames
        }
        if let previous, previous.input == input {
            return previous.frames
        }
        guard let frames: Frames = slotLayout.resolve(input: input.value, size: CGSize(width: input.width, height: 4096), extract: { slots in
            guard let keyboardGlass = slots["keyboardGlass"],
                  let bottom = slots["bottom"],
                  let content = slots["content"],
                  let attach = slots["attach"],
                  let field = slots["field"],
                  let send = slots["send"],
                  let textGlass = slots["glass.text"],
                  let keyboardGhost = slots["glass.keyboard"] else { return nil }
            return Frames(
                keyboardGlass: keyboardGlass,
                bottom: bottom,
                content: content,
                botMenu: slots["botMenu"],
                attach: attach,
                field: field,
                send: send,
                attachGlass: slots["glass.attach"],
                textGlass: textGlass,
                voiceGlass: slots["glass.voice"],
                botMenuGlass: slots["glass.botMenu"],
                keyboardGhost: keyboardGhost
            )
        }) else { return nil }
        previous = last
        last = (input, frames)
        return frames
    }
}
