import Foundation; import PlatformServices
import TelegramRust

enum EditImageCanvasCommand: UInt64 {
    case down, drag, up, hold, menu, pinch, twist, pan, resize, zoomOut, tool, size, previewSize, color, endContinuous, undo, redo, clear, deselect,
         deleteSelected, delete, flipSelected, flip, front, duplicate, drawType, vectorType, textStyle, textAlignment, textFont, addText, addShape,
         addSticker, addBadge, askAdd, typed, finishText, editText, payload, measured, preview, prepareCancel, close, nextStyle
}

struct EditImageCanvasFlags: OptionSet {
    let rawValue: UInt64

    static let closed = EditImageCanvasFlags(rawValue: 1)
    static let listChanged = EditImageCanvasFlags(rawValue: 1 << 1)
    static let beep = EditImageCanvasFlags(rawValue: 1 << 2)
    static let haptic = EditImageCanvasFlags(rawValue: 1 << 3)
    static let saveTools = EditImageCanvasFlags(rawValue: 1 << 4)
    static let needsBlur = EditImageCanvasFlags(rawValue: 1 << 5)
    static let hasChanges = EditImageCanvasFlags(rawValue: 1 << 6)
    static let linkLimit = EditImageCanvasFlags(rawValue: 1 << 7)
    static let reactionLimit = EditImageCanvasFlags(rawValue: 1 << 8)
    static let pointOnly = EditImageCanvasFlags(rawValue: 1 << 9)
    static let unchanged = EditImageCanvasFlags(rawValue: 1 << 10)
}

struct EditImageCanvasPage: Equatable {
    struct Tool: Equatable {
        var color: EditImageCanvasColor
        var size: CGFloat
    }

    struct Handle: Equatable {
        var kind: Int
        var point: CGPoint
    }

    struct Outline: Equatable {
        var isEllipse: Bool
        var center: CGPoint
        var size: CGSize
        var rotation: CGFloat
    }

    struct Selection: Equatable {
        var center: CGPoint
        var outline: Outline?
        var handles: [Handle]
    }

    var tool = 0
    var tools: [Tool] = []
    var canUndo = false
    var canRedo = false
    var canClear = false
    var selectedEntityId: Int64?
    var selectedKind: Int?
    var editingEntityId: Int64?
    var zoom: CGFloat = 1
    var frame = CGRect.zero
    var scale: CGFloat = 1
    var color = EditImageCanvasColor.white
    var size: CGFloat?
    var drawType = 1
    var vectorType = 0
    var text: [Int]?
    var sizePreview: CGFloat = 0
    var snapX = false
    var snapY = false
    var guide: CGFloat?
    var selection: Selection?
}

struct EditImageCanvasSnapshot: Equatable {
    let touches: [EditImageDrawTouch]
    let entities: [EditImageCanvasEntity]
}

struct EditImageCanvasState {
    var touches: [EditImageDrawTouch]
    var entities: [EditImageCanvasEntity]
    var page = EditImageCanvasPage()

    var editingEntityId: Int64? { page.editingEntityId }
    var selectedEntityId: Int64? { page.selectedEntityId }
    var selectedEntity: EditImageCanvasEntity? { selectedEntityId.flatMap(entity) }
    var snapshot: EditImageCanvasSnapshot { EditImageCanvasSnapshot(touches: touches, entities: entities) }

    func entity(_ id: Int64) -> EditImageCanvasEntity? { entities.first { $0.id == id } }
}

struct EditImageCanvasWords {
    var words: [UInt64] = []

    mutating func add(_ values: CGFloat...) { words += values.map { Double($0).bitPattern } }
    mutating func add(_ point: CGPoint) { add(point.x, point.y) }
    mutating func add(_ size: CGSize) { add(size.width, size.height) }
    mutating func add(_ color: EditImageCanvasColor) { add(color.red, color.green, color.blue, color.alpha) }
    mutating func add(_ flag: Bool) { words.append(flag ? 1 : 0) }
    mutating func add(_ value: Int) { words.append(UInt64(value)) }
    mutating func add(id: Int64) { words.append(UInt64(bitPattern: id)) }

    mutating func add(_ string: String) {
        let bytes = Array(string.utf8)
        add(bytes.count)
        for start in stride(from: 0, to: bytes.count, by: 8) {
            words.append((0 ..< min(8, bytes.count - start)).reduce(0) { $0 | UInt64(bytes[start + $1]) << ($1 * 8) })
        }
    }

    private mutating func add<Badge: EditImageCanvasBadgeAppearance>(look badge: Badge) {
        add(EditImageCanvasBadgeStyle.allCases.firstIndex(of: badge.style) ?? 0)
        add(badge.customColor != nil)
        add(badge.customColor ?? EditImageCanvasColor(red: 0, green: 0, blue: 0, alpha: 0))
    }

    mutating func add(_ entity: EditImageCanvasEntity, payload: UInt64, measured: CGSize) {
        add(id: entity.id)
        words.append(payload)
        add(entity.content.kind)
        add(entity.position)
        add(entity.scale, entity.rotation)
        add(entity.mirrored)
        add(entity.referenceSize)
        add(measured)
        add(entity.content)
    }

    mutating func add(_ content: EditImageCanvasEntity.Content) {
        switch content {
        case let .text(text):
            add(text.style.rawValue); add(text.font.rawValue); add(text.alignment.rawValue)
            add(text.color); add(text.fontSize, text.width); add(text.string)
        case let .sticker(sticker):
            add(sticker.baseSize); add(sticker.isCameraInset)
        case let .location(location):
            add(look: location)
        case let .link(link):
            add(look: link); add(link.visiblePreview != nil)
        case let .reaction(reaction):
            add(reaction.isDark)
        case let .weather(weather):
            add(look: weather)
        case let .shape(shape):
            add(shape.type.rawValue); add(shape.drawType.rawValue); add(shape.color); add(shape.lineWidth); add(shape.size)
        case let .bubble(bubble):
            add(bubble.drawType.rawValue); add(bubble.color); add(bubble.lineWidth); add(bubble.size); add(bubble.tailPosition)
        case let .vector(vector):
            add(vector.type.rawValue); add(vector.color); add(vector.lineWidth); add(vector.start); add(vector.end); add(vector.mid)
        }
    }
}

extension EditImageCanvasEntity {
    public static func storyHit(_ point: CGPoint, in entities: [EditImageCanvasEntity]) -> EditImageCanvasEntity? {
        var words = EditImageCanvasWords(), topmost: UInt64 = 0
        words.add(point)
        words.add(entities.count)
        for entity in entities {
            words.add(entity, payload: 0, measured: entity.localSize { EditImageCanvasTextLayout(text: $0, referenceSize: $1).boxSize })
        }
        guard telegram_canvas_session_hit(0, words.words, words.words.count * 8, &topmost, 8) == TELEGRAM_RUST_DONE else { return nil }
        return entities[Int(topmost)]
    }
}

extension EditImageCanvasEntity.Content {
    var kind: Int {
        switch self {
        case .text: return 0
        case .sticker: return 1
        case .location: return 2
        case .link: return 3
        case .reaction: return 4
        case .weather: return 5
        case .shape: return 6
        case .bubble: return 7
        case .vector: return 8
        }
    }
}

struct EditImageCanvasAnswer {
    let words: [UInt64]
    var index = 1

    mutating func word() -> UInt64 {
        defer { index += 1 }
        return words[index]
    }

    mutating func int() -> Int { Int(truncatingIfNeeded: word()) }
    mutating func id() -> Int64 { Int64(bitPattern: word()) }
    mutating func flag() -> Bool { word() != 0 }
    mutating func number() -> CGFloat { CGFloat(Double(bitPattern: word())) }
    mutating func point() -> CGPoint { CGPoint(x: number(), y: number()) }
    mutating func size() -> CGSize { CGSize(width: number(), height: number()) }
    mutating func color() -> EditImageCanvasColor { EditImageCanvasColor(red: number(), green: number(), blue: number(), alpha: number()) }

    mutating func string() -> String {
        let count = int()
        var bytes = [UInt8]()
        bytes.reserveCapacity(count)
        for start in stride(from: 0, to: count, by: 8) {
            let next = word()
            for byte in 0 ..< min(8, count - start) { bytes.append(UInt8(truncatingIfNeeded: next >> (byte * 8))) }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private mutating func apply<Badge: EditImageCanvasBadgeAppearance>(look badge: inout Badge) {
        badge.style = EditImageCanvasBadgeStyle.allCases[int()]
        let isCustom = flag(), color = color()
        badge.customColor = isCustom ? color : nil
    }

    mutating func page(_ page: inout EditImageCanvasPage) {
        page.tool = int()
        page.tools = (0 ..< 6).map { _ in EditImageCanvasPage.Tool(color: color(), size: number()) }
        let bits = word()
        (page.canUndo, page.canRedo, page.canClear) = (bits & 1 != 0, bits & 2 != 0, bits & 4 != 0)
        let selected = id(), kind = word(), editing = id()
        page.selectedEntityId = bits & 16 != 0 ? selected : nil
        page.selectedKind = bits & 16 != 0 ? Int(truncatingIfNeeded: kind) : nil
        page.editingEntityId = bits & 8 != 0 ? editing : nil
        page.zoom = number()
        page.frame = CGRect(origin: point(), size: size())
        page.scale = number()
        page.color = color()
        let hasSize = flag(), value = number()
        page.size = hasSize ? value : nil
        (page.drawType, page.vectorType) = (int(), int())
        let text = [int(), int(), int()]
        page.text = text[0] < 0 ? nil : text
        page.sizePreview = number()
        let marks = word(), guide = number()
        (page.snapX, page.snapY, page.guide) = (marks & 1 != 0, marks & 2 != 0, marks & 4 != 0 ? guide : nil)
        guard marks & 8 != 0 else {
            page.selection = nil
            return
        }
        let center = point()
        var outline: EditImageCanvasPage.Outline?
        let shape = int()
        if shape != 0 {
            outline = EditImageCanvasPage.Outline(isEllipse: shape == 2, center: point(), size: size(), rotation: number())
        }
        let handles = (0 ..< int()).map { _ -> EditImageCanvasPage.Handle in
            let kind = int()
            index += 2
            return EditImageCanvasPage.Handle(kind: kind, point: point())
        }
        page.selection = EditImageCanvasPage.Selection(center: center, outline: outline, handles: handles)
    }

    mutating func entity(withString: Bool, payloads: [UInt64: EditImageCanvasEntity.Content], current: (Int64) -> EditImageCanvasEntity?) -> EditImageCanvasEntity {
        let id = id(), payload = word(), kind = int()
        let position = point(), scale = number(), rotation = number(), mirrored = flag(), reference = size()
        index += 2
        let base = payload != 0 ? payloads[payload] : current(id)?.content
        let content: EditImageCanvasEntity.Content
        switch (kind, base) {
        case (0, _):
            let style = EditImageCanvasEntity.TextStyle.allCases[int()], font = EditImageCanvasEntity.TextFont.allCases[int()]
            let alignment = EditImageCanvasEntity.TextAlignment.allCases[int()], color = color(), fontSize = number(), width = number()
            var string = ""
            if withString {
                string = self.string()
            } else if case let .text(previous)? = base {
                string = previous.string
            }
            content = .text(.init(string: string, style: style, font: font, alignment: alignment, color: color, fontSize: fontSize, width: width))
        case (1, .sticker(var sticker)?):
            sticker.baseSize = size()
            sticker.isCameraInset = flag()
            content = .sticker(sticker)
        case (2, .location(var location)?):
            apply(look: &location)
            content = .location(location)
        case (3, .link(var link)?):
            apply(look: &link)
            index += 1
            content = .link(link)
        case (4, .reaction(var reaction)?):
            reaction.isDark = flag()
            content = .reaction(reaction)
        case (5, .weather(var weather)?):
            apply(look: &weather)
            content = .weather(weather)
        case (6, _):
            let type = EditImageCanvasEntity.ShapeType(rawValue: int()) ?? .rectangle, draw = EditImageCanvasEntity.DrawType(rawValue: int()) ?? .fill
            content = .shape(.init(type: type, drawType: draw, color: color(), lineWidth: number(), size: size()))
        case (7, _):
            let draw = EditImageCanvasEntity.DrawType(rawValue: int()) ?? .fill
            content = .bubble(.init(drawType: draw, color: color(), lineWidth: number(), size: size(), tailPosition: point()))
        case (8, _):
            let type = EditImageCanvasEntity.VectorType(rawValue: int()) ?? .line
            content = .vector(.init(type: type, color: color(), lineWidth: number(), start: point(), end: point(), mid: point()))
        default:
            preconditionFailure("Unknown canvas element")
        }
        var entity = EditImageCanvasEntity(content: content, position: position, scale: scale, rotation: rotation, mirrored: mirrored, referenceSize: reference)
        entity.id = id
        return entity
    }
}
