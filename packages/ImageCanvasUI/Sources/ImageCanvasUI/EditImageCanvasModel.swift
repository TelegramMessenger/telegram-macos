import LoomCore; import LoomGeometry; import Colors; import CanvasMetrics; import PhotoEditing
import Foundation; import PlatformServices
import TelegramCore; import LoomUI
import TelegramTheme

public typealias EditImageCanvasColor = CanvasColor

extension CanvasColor {
    init(_ color: PlatformColor) {
        let converted = color.sRGB
        self.init(red: converted.redComponent, green: converted.greenComponent, blue: converted.blueComponent, alpha: converted.alphaComponent)
    }

    var platformColor: PlatformColor { PlatformColor(red: red, green: green, blue: blue, alpha: alpha) }
    var cgColor: LoomColor { platformColor.cgColor }
}

extension CanvasTool {
    private static let actions: [EditImageDrawTouch.Action] = [.draw, .drawArrow, .marker, .neon, .blur, .clear]
    var action: EditImageDrawTouch.Action { Self.actions[rawValue] }
}

extension CanvasToolSettings {
    private static let toolsKey = "editImageCanvasTools"
    private static let selectedKey = "editImageCanvasSelectedTool"

    static func load() -> CanvasToolSettings {
        let defaults = UserDefaults.settings
        return CanvasToolSettings(savedStates: defaults.dictionary(forKey: toolsKey) ?? [:], savedTool: defaults.integer(forKey: selectedKey))
    }

    func save() {
        UserDefaults.settings.set(savedStates, forKey: Self.toolsKey)
        UserDefaults.settings.set(tool.rawValue, forKey: Self.selectedKey)
    }
}

enum EditImageCanvasMetrics {
    static func strokeWidth(tool: CanvasTool, size: CGFloat, canvasSize: CGSize) -> CGFloat {
        CanvasMetrics.strokeWidth(tool == .marker ? .marker : .pen, normalized: size, width: canvasSize.width, height: canvasSize.height)
    }

    static func entityLineWidth(_ value: CGFloat, referenceSize: CGSize) -> CGFloat {
        CanvasMetrics.entityLineWidth(normalized: value, width: referenceSize.width, height: referenceSize.height)
    }

    static func unit(_ referenceSize: CGSize) -> CGFloat {
        CanvasMetrics.unit(width: referenceSize.width, height: referenceSize.height)
    }
}

public struct EditImageCanvasEntity: CanvasElement, Codable {
    public enum TextStyle: Int, CaseIterable, Codable {
        case regular
        case filled
        case semi
    }

    public enum TextAlignment: Int, CaseIterable, Codable {
        case left
        case center
        case right
    }

    public enum TextFont: Int, CaseIterable, Codable {
        case sanFrancisco
        case typewriter
        case avenirNext
        case courierNew
        case noteworthy
        case georgia
        case papyrus
        case snellRoundhand

        private static let names: [(title: String, postScript: String?)] = [
            ("San Francisco", nil),
            ("Typewriter", "AmericanTypewriter"),
            ("Avenir Next", "AvenirNext-DemiBoldItalic"),
            ("Courier New", "CourierNewPS-BoldMT"),
            ("Noteworthy", "Noteworthy-Bold"),
            ("Georgia", "Georgia-Bold"),
            ("Papyrus", "Papyrus"),
            ("Snell Roundhand", "SnellRoundhand-Bold"),
        ]

        public var title: String { Self.names[rawValue].title }

        public func font(size: CGFloat) -> LoomFont {
            if let font = Self.names[rawValue].postScript.flatMap({ LoomFont.named($0, size: size) }) { return font }
            return self == .typewriter ? .normalMonospaced(size) : self == .georgia ? .serif(size, weight: .bold) : .systemFont(ofSize: size, weight: .semibold)
        }

        var drawn: TextFont { Self.offered.contains(self) ? self : .sanFrancisco }

        static let offered = allCases.filter { $0 == .sanFrancisco || $0.font(size: 15).drawnName != sanFrancisco.font(size: 15).drawnName }
    }

    public enum DrawType: Int, Codable {
        case fill
        case stroke
    }

    public enum ShapeType: Int, Codable {
        case rectangle
        case ellipse
        case star
    }

    public enum VectorType: Int, Codable {
        case oneSidedArrow
        case twoSidedArrow
        case line
    }

    public struct Text: Hashable, Codable {
        public var string: String
        public var style: TextStyle
        public var font: TextFont
        public var alignment: TextAlignment
        public var color: EditImageCanvasColor
        public var fontSize: CGFloat
        public var width: CGFloat
    }

    public struct Sticker: Equatable, Codable {
        public var image: LoomPixelImage
        public var baseSize: CGSize
        public var fileId: Int64?
        public var animation: EditImageCanvasStickerAnimation? = nil
        public var isCameraInset = false

        public static func == (lhs: Sticker, rhs: Sticker) -> Bool {
            return lhs.image === rhs.image && lhs.baseSize == rhs.baseSize && lhs.fileId == rhs.fileId
                && lhs.animation == rhs.animation && lhs.isCameraInset == rhs.isCameraInset
        }
    }

    public struct Shape: Equatable, Codable {
        public var type: ShapeType
        public var drawType: DrawType
        public var color: EditImageCanvasColor
        public var lineWidth: CGFloat
        public var size: CGSize
    }

    public struct Bubble: Equatable, Codable {
        public var drawType: DrawType
        public var color: EditImageCanvasColor
        public var lineWidth: CGFloat
        public var size: CGSize
        public var tailPosition: CGPoint
    }

    public struct Vector: Equatable, Codable {
        public var type: VectorType
        public var color: EditImageCanvasColor
        public var lineWidth: CGFloat
        public var start: CGPoint
        public var end: CGPoint
        public var mid: CGPoint
    }

    public enum Content: Equatable, Codable {
        case text(Text)
        case sticker(Sticker)
        case location(EditImageCanvasLocation)
        case link(EditImageCanvasLink)
        case reaction(EditImageCanvasReaction)
        case weather(EditImageCanvasWeather)
        case shape(Shape)
        case bubble(Bubble)
        case vector(Vector)
    }

    public let id: Int64
    public var content: Content
    public var position: CGPoint
    public var scale: CGFloat
    public var rotation: CGFloat
    public var mirrored: Bool
    public var referenceSize: CGSize

    public init(id: Int64 = Int64.random(in: Int64.min ... Int64.max), content: Content, position: CGPoint, scale: CGFloat = 1.0, rotation: CGFloat = 0.0, mirrored: Bool = false, referenceSize: CGSize) {
        self.id = id
        self.content = content
        self.position = position
        self.scale = scale
        self.rotation = rotation
        self.mirrored = mirrored
        self.referenceSize = referenceSize
    }

    public static func cameraInset(_ photo: LoomPixelImage, frame: CGRect, referenceSize: CGSize) -> EditImageCanvasEntity? {
        let side = min(1080, photo.width, photo.height)
        guard side > 0, frame.width > 0, frame.height > 0, referenceSize.width > 0, referenceSize.height > 0 else { return nil }
        guard let space = LoomColorSpace(name: LoomColorSpace.sRGB),
              let image = TelegramThemeInk.cameraInset.renderIfPossible(state: ["side": .int(side)], theme: .light, images: ["source": photo],
                  size: CGSize(width: side, height: side), { $0.renderedImage(scale: 1, colorSpace: space) }) else { return nil }
        let sticker = Sticker(image: image, baseSize: frame.size, fileId: nil, isCameraInset: true)
        return EditImageCanvasEntity(content: .sticker(sticker), position: CGPoint(x: frame.midX, y: frame.midY),
                                     referenceSize: referenceSize)
    }

    public func containsStoryPoint(_ point: CGPoint) -> Bool {
        let location = CGPoint(x: point.x * referenceSize.width, y: point.y * referenceSize.height)
        return contains(location, tolerance: 0, textSize: { text, size in
            EditImageCanvasTextLayout(text: text, referenceSize: size).boxSize
        })
    }

    public func cameraInsetFitted(to size: CGSize) -> EditImageCanvasEntity {
        guard size != referenceSize, size.width > 0, size.height > 0, referenceSize.width > 0,
              case var .sticker(sticker) = content, sticker.isCameraInset else { return self }
        let ratio = size.width / referenceSize.width
        var entity = self
        entity.referenceSize = size
        entity.position = CGPoint(x: position.x * ratio, y: position.y * ratio)
        sticker.baseSize = CGSize(width: sticker.baseSize.width * ratio, height: sticker.baseSize.height * ratio)
        entity.content = .sticker(sticker)
        return entity
    }

    public func duplicate() -> EditImageCanvasEntity {
        var copy = EditImageCanvasEntity(content: content, position: position, scale: scale, rotation: rotation, mirrored: mirrored, referenceSize: referenceSize)
        let offset = referenceSize.width * 0.1
        if case var .vector(vector) = copy.content {
            vector.start = vector.start.offsetBy(dx: offset, dy: offset)
            vector.end = vector.end.offsetBy(dx: offset, dy: offset)
            copy.content = .vector(vector)
        } else {
            copy.position = position.offsetBy(dx: offset, dy: offset)
        }
        return copy
    }

    public func transformed(angle: CGFloat, flipped: Bool) -> EditImageCanvasEntity {
        let transform = EditImageCanvasTransform(size: referenceSize, angle: angle, flipped: flipped)
        var result = self
        result.referenceSize = CGSize(width: round(transform.size.width), height: round(transform.size.height))
        result.position = transform.apply(position)
        result.rotation = (flipped ? -rotation : rotation) + transform.radians
        result.mirrored = flipped ? !mirrored : mirrored
        if case var .vector(vector) = content {
            vector.start = transform.apply(vector.start)
            vector.end = transform.apply(vector.end)
            if flipped {
                vector.mid.y = -vector.mid.y
            }
            result.content = .vector(vector)
            result.rotation = 0
            result.mirrored = false
        }
        return result
    }

    var isVector: Bool {
        if case .vector = content {
            return true
        }
        return false
    }

    var isText: Bool { text != nil }
    public var typedText: String? { text?.string }

    var text: Text? {
        if case let .text(text) = content {
            return text
        }
        return nil
    }

    mutating func updateText(_ update: (inout Text) -> Void) {
        guard case var .text(text) = content else { return }
        update(&text)
        content = .text(text)
    }

    var sticker: Sticker? {
        if case let .sticker(sticker) = content {
            return sticker
        }
        return nil
    }

    var storyLink: EditImageCanvasLink? {
        if case let .link(link) = content { return link }
        return nil
    }

    var storyReaction: EditImageCanvasReaction? {
        if case let .reaction(reaction) = content { return reaction }
        return nil
    }

    public var isStoryReaction: Bool { storyReaction != nil }

    var storyWeather: EditImageCanvasWeather? {
        if case let .weather(weather) = content { return weather }
        return nil
    }

    var canvasStickerArtwork: Sticker? { sticker ?? storyWeather?.artwork }
    public var drawsInStoryViewer: Bool { isStoryReaction || storyWeather != nil }

    public var storyMediaArea: MediaArea? {
        switch content {
        case let .location(location):
            let layout = location.layout(referenceSize: referenceSize)
            return .venue(coordinates: badgeCoordinates(size: layout.size, radius: layout.radius), venue: location.venue)
        case let .link(link):
            let geometry = link.layout(referenceSize: referenceSize)
            return .link(coordinates: badgeCoordinates(size: geometry.size, radius: geometry.radius), url: link.url)
        case let .reaction(reaction):
            var flags: MediaArea.ReactionFlags = []
            if reaction.isDark { flags.insert(.isDark) }
            if mirrored { flags.insert(.isFlipped) }
            let size = EditImageCanvasReaction.size(in: referenceSize)
            let coordinates = badgeCoordinates(size: size, radius: nil)
            return .reaction(coordinates: coordinates, reaction: reaction.reaction, flags: flags)
        case let .weather(weather):
            let layout = weather.layout(referenceSize: referenceSize)
            return .weather(coordinates: badgeCoordinates(size: layout.size, radius: layout.radius),
                emoji: weather.emoji, temperature: weather.temperature, color: weather.mediaColor)
        default:
            return nil
        }
    }

    private func badgeCoordinates(size: CGSize, radius: CGFloat?) -> MediaArea.Coordinates {
        let cornerRadius: Double? = radius.map { Double($0 / size.width * 100) }
        return MediaArea.Coordinates(x: position.x / referenceSize.width * 100,
            y: position.y / referenceSize.height * 100, width: size.width * scale / referenceSize.width * 100,
            height: size.height * scale / referenceSize.height * 100, rotation: rotation / .pi * 180,
            cornerRadius: cornerRadius)
    }

    func nextBadgeStyle() -> Content? {
        switch content {
        case var .location(location):
            location.cycleStyle()
            return .location(location)
        case var .link(link):
            link.cycleStyle()
            return .link(link)
        case var .reaction(reaction):
            reaction.isDark.toggle()
            return .reaction(reaction)
        case var .weather(weather):
            weather.cycleStyle()
            return .weather(weather)
        default:
            return nil
        }
    }

    public var color: EditImageCanvasColor? {
        switch content {
        case let .text(value): return value.color
        case let .location(value): return value.color
        case let .link(value): return value.visiblePreview == nil ? value.color : nil
        case let .weather(value): return value.color
        case .sticker, .reaction: return nil
        case let .shape(value): return value.color
        case let .bubble(value): return value.color
        case let .vector(value): return value.color
        }
    }

    private static func replacing<Payload, Field>(_ payload: Payload, _ field: WritableKeyPath<Payload, Field>,
                                                   with value: Field, wrap: (Payload) -> Content) -> Content {
        var payload = payload
        payload[keyPath: field] = value
        return wrap(payload)
    }

    public mutating func setColor(_ color: EditImageCanvasColor) {
        switch content {
        case let .text(value): content = Self.replacing(value, \.color, with: color, wrap: Content.text)
        case let .location(value): content = Self.replacing(value, \.color, with: color, wrap: Content.location)
        case let .link(value): content = Self.replacing(value, \.color, with: color, wrap: Content.link)
        case let .weather(value): content = Self.replacing(value, \.color, with: color, wrap: Content.weather)
        case .sticker, .reaction: break
        case let .shape(value): content = Self.replacing(value, \.color, with: color, wrap: Content.shape)
        case let .bubble(value): content = Self.replacing(value, \.color, with: color, wrap: Content.bubble)
        case let .vector(value): content = Self.replacing(value, \.color, with: color, wrap: Content.vector)
        }
    }

    public var sizeValue: CGFloat? {
        switch content {
        case let .text(value): return value.fontSize
        case let .shape(value): return value.drawType == .stroke ? value.lineWidth : nil
        case let .bubble(value): return value.drawType == .stroke ? value.lineWidth : nil
        case let .vector(value): return value.lineWidth
        case .sticker, .location, .link, .reaction, .weather: return nil
        }
    }

    public mutating func setSizeValue(_ size: CGFloat) {
        let size = max(0, min(1, size))
        switch content {
        case let .text(value): content = Self.replacing(value, \.fontSize, with: size, wrap: Content.text)
        case let .shape(value): content = Self.replacing(value, \.lineWidth, with: size, wrap: Content.shape)
        case let .bubble(value): content = Self.replacing(value, \.lineWidth, with: size, wrap: Content.bubble)
        case let .vector(value): content = Self.replacing(value, \.lineWidth, with: size, wrap: Content.vector)
        case .sticker, .location, .link, .reaction, .weather: break
        }
    }

    var localTransform: CGAffineTransform {
        var transform = CGAffineTransform(translationX: position.x, y: position.y)
        transform = transform.rotated(by: rotation)
        transform = transform.scaledBy(x: scale * (mirrored ? -1.0 : 1.0), y: scale)
        return transform
    }

    func localSize(textSize: (Text, CGSize) -> CGSize) -> CGSize {
        switch content {
        case let .text(text):
            return textSize(text, referenceSize)
        case let .sticker(sticker):
            return sticker.baseSize
        case let .location(location):
            return location.layout(referenceSize: referenceSize).size
        case let .link(link):
            return link.layout(referenceSize: referenceSize).size
        case .reaction:
            return EditImageCanvasReaction.size(in: referenceSize)
        case let .weather(weather):
            return weather.layout(referenceSize: referenceSize).size
        case let .shape(shape):
            return shape.size
        case let .bubble(bubble):
            return bubble.size
        case .vector:
            return .zero
        }
    }

    func selectionLocalRect(textSize: (Text, CGSize) -> CGSize) -> CGRect {
        var size = localSize(textSize: textSize)
        if case .sticker = content {
            let side = max(size.width, size.height)
            size = CGSize(width: side, height: side)
        }
        return CGRect(x: -size.width / 2.0, y: -size.height / 2.0, width: size.width, height: size.height)
    }

    func contains(_ point: CGPoint, tolerance: CGFloat, textSize: (Text, CGSize) -> CGSize) -> Bool {
        switch content {
        case let .vector(vector):
            return vector.contains(point, tolerance: tolerance, referenceSize: referenceSize)
        default:
            let local = point.applying(localTransform.inverted())
            let localTolerance = tolerance / max(0.01, scale)
            var rect = selectionLocalRect(textSize: textSize)
            if case let .bubble(bubble) = content {
                rect.size.height += max(0, bubble.tailPosition.y)
            }
            let target = rect.insetBy(dx: -localTolerance, dy: -localTolerance)
            if case let .sticker(sticker) = content, sticker.isCameraInset {
                return hypot((local.x - target.midX) / target.width, (local.y - target.midY) / target.height) <= 0.5
            }
            return target.contains(local)
        }
    }
}

struct EditImageCanvasTransform {
    private let core: CanvasTransform
    var size: CGSize { CGSize(width: core.width, height: core.height) }
    var radians: CGFloat { core.radians }

    init(size original: CGSize, angle: CGFloat, flipped: Bool) {
        core = CanvasTransform(width: original.width, height: original.height, angle: angle, flipped: flipped)
    }

    func apply(_ point: CGPoint) -> CGPoint {
        let mapped = core.apply(x: point.x, y: point.y)
        return CGPoint(x: mapped.x, y: mapped.y)
    }
}

func editImageCanvasVectorMidPoint(start: CGPoint, end: CGPoint, mid: CGPoint) -> CGPoint {
    let result = CanvasVectorGeometry.midPoint(start: (start.x, start.y), end: (end.x, end.y), mid: (mid.x, mid.y))
    return CGPoint(x: result.x, y: result.y)
}

func editImageCanvasVectorMid(start: CGPoint, end: CGPoint, midPoint: CGPoint) -> CGPoint {
    let result = CanvasVectorGeometry.normalizedMid(start: (start.x, start.y), end: (end.x, end.y), midPoint: (midPoint.x, midPoint.y))
    return CGPoint(x: result.x, y: result.y)
}
