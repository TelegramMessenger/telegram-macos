import Cocoa
import TelegramCore

public struct EditImageCanvasColor: Hashable, Codable {
    public var red: CGFloat
    public var green: CGFloat
    public var blue: CGFloat
    public var alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(rgb: UInt32, alpha: CGFloat = 1.0) {
        self.init(red: CGFloat((rgb >> 16) & 0xff) / 255.0, green: CGFloat((rgb >> 8) & 0xff) / 255.0, blue: CGFloat(rgb & 0xff) / 255.0, alpha: alpha)
    }

    public init(_ color: NSColor) {
        let converted = color.usingColorSpace(.sRGB) ?? color.usingColorSpace(.deviceRGB) ?? NSColor.white
        self.init(red: converted.redComponent, green: converted.greenComponent, blue: converted.blueComponent, alpha: converted.alphaComponent)
    }

    public var nsColor: NSColor {
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    public var cgColor: CGColor {
        return nsColor.cgColor
    }

    public var lightness: CGFloat {
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    public var rgb: UInt32 {
        let r = UInt32(max(0, min(255, (red * 255.0).rounded())))
        let g = UInt32(max(0, min(255, (green * 255.0).rounded())))
        let b = UInt32(max(0, min(255, (blue * 255.0).rounded())))
        return (r << 16) | (g << 8) | b
    }

    public var hexString: String {
        return String(format: "%06X", rgb)
    }

    public func withAlpha(_ alpha: CGFloat) -> EditImageCanvasColor {
        return EditImageCanvasColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    public func mixed(with other: EditImageCanvasColor, fraction: CGFloat) -> EditImageCanvasColor {
        let f = max(0, min(1, fraction))
        return EditImageCanvasColor(red: red + (other.red - red) * f, green: green + (other.green - green) * f, blue: blue + (other.blue - blue) * f, alpha: alpha + (other.alpha - alpha) * f)
    }

    public static let white = EditImageCanvasColor(rgb: 0xffffff)
    public static let black = EditImageCanvasColor(rgb: 0x000000)
}

enum EditImageCanvasTool: Int, CaseIterable {
    case pen
    case arrow
    case marker
    case neon
    case blur
    case eraser

    private static let actions: [EditImageDrawTouch.Action] = [.draw, .drawArrow, .marker, .neon, .blur, .clear]

    var action: EditImageDrawTouch.Action { Self.actions[rawValue] }
    var hasColor: Bool { self != .blur && self != .eraser }
    var filterDistance: CGFloat { self == .marker || self == .neon ? 3 : 2 }
}

struct EditImageCanvasToolState: Equatable {
    var color: EditImageCanvasColor
    var size: CGFloat
}

enum EditImageCanvasToolSettings {
    private static let toolsKey = "editImageCanvasTools"
    private static let selectedKey = "editImageCanvasSelectedTool"

    static func defaults() -> [EditImageCanvasTool: EditImageCanvasToolState] {
        return [
            .pen: EditImageCanvasToolState(color: EditImageCanvasColor(rgb: 0xFF453A), size: 0.23),
            .arrow: EditImageCanvasToolState(color: EditImageCanvasColor(rgb: 0xFF8A00), size: 0.23),
            .marker: EditImageCanvasToolState(color: EditImageCanvasColor(rgb: 0xFFD60A), size: 0.75),
            .neon: EditImageCanvasToolState(color: EditImageCanvasColor(rgb: 0x34C759), size: 0.4),
            .blur: EditImageCanvasToolState(color: .white, size: 0.5),
            .eraser: EditImageCanvasToolState(color: .white, size: 0.5)
        ]
    }

    static func load() -> (tools: [EditImageCanvasTool: EditImageCanvasToolState], selected: EditImageCanvasTool) {
        var result = defaults()
        if let stored = UserDefaults.standard.dictionary(forKey: toolsKey) {
            for tool in EditImageCanvasTool.allCases {
                if let values = stored["\(tool.rawValue)"] as? [Double], values.count == 5 {
                    let color = EditImageCanvasColor(red: CGFloat(values[0]), green: CGFloat(values[1]), blue: CGFloat(values[2]), alpha: CGFloat(values[3]))
                    result[tool] = EditImageCanvasToolState(color: color, size: max(0, min(1, CGFloat(values[4]))))
                }
            }
        }
        let selected = EditImageCanvasTool(rawValue: UserDefaults.standard.integer(forKey: selectedKey)) ?? .pen
        return (result, selected)
    }

    static func save(_ tools: [EditImageCanvasTool: EditImageCanvasToolState], selected: EditImageCanvasTool) {
        var stored: [String: [Double]] = [:]
        for (tool, state) in tools {
            stored["\(tool.rawValue)"] = [Double(state.color.red), Double(state.color.green), Double(state.color.blue), Double(state.color.alpha), Double(state.size)]
        }
        UserDefaults.standard.set(stored, forKey: toolsKey)
        UserDefaults.standard.set(selected.rawValue, forKey: selectedKey)
    }
}

enum EditImageCanvasMetrics {
    static func strokeWidth(tool: EditImageCanvasTool, size: CGFloat, canvasSize: CGSize) -> CGFloat {
        let longSide = max(canvasSize.width, canvasSize.height)
        switch tool {
        case .marker:
            let minWidth = max(10.0, longSide * 0.01)
            let maxWidth = max(20.0, longSide * 0.09)
            return minWidth + (maxWidth - minWidth) * size
        default:
            let minWidth = max(1.0, longSide * 0.002)
            let maxWidth = max(10.0, longSide * 0.07)
            return minWidth + (maxWidth - minWidth) * size
        }
    }

    static func entityLineWidth(_ value: CGFloat, referenceSize: CGSize) -> CGFloat {
        let longSide = max(referenceSize.width, referenceSize.height)
        let minWidth = max(10.0, longSide * 0.01)
        let maxWidth = shapeMaxLineWidth(referenceSize: referenceSize)
        return minWidth + (maxWidth - minWidth) * value
    }

    static func shapeMaxLineWidth(referenceSize: CGSize) -> CGFloat {
        return max(10.0, max(referenceSize.width, referenceSize.height) * 0.05)
    }

    static func unit(_ referenceSize: CGSize) -> CGFloat {
        return max(referenceSize.width, referenceSize.height) / 1920.0
    }
}

public struct EditImageCanvasEntity: Equatable, Codable {
    public enum TextStyle: Int, CaseIterable, Codable {
        case regular
        case filled
        case semi
    }

    public enum TextAlignment: Int, CaseIterable, Codable {
        case left
        case center
        case right

        private static let nativeAlignments: [NSTextAlignment] = [.left, .center, .right]
        var nsAlignment: NSTextAlignment { Self.nativeAlignments[rawValue] }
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

        public func font(size: CGFloat) -> NSFont {
            if let name = Self.names[rawValue].postScript, let font = NSFont(name: name, size: size) {
                return font
            }
            return NSFont.systemFont(ofSize: size, weight: .semibold)
        }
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
        public var image: CGImage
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

    public static func cameraInset(_ photo: CGImage, frame: CGRect, referenceSize: CGSize) -> EditImageCanvasEntity? {
        let side = min(1080, photo.width, photo.height)
        guard side > 0, frame.width > 0, frame.height > 0, referenceSize.width > 0, referenceSize.height > 0 else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        context.clear(bounds)
        context.addEllipse(in: bounds)
        context.clip()
        context.interpolationQuality = .high
        let scale = CGFloat(side) / CGFloat(min(photo.width, photo.height))
        let size = CGSize(width: CGFloat(photo.width) * scale, height: CGFloat(photo.height) * scale)
        context.draw(photo, in: CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                       width: size.width, height: size.height))
        guard let image = context.makeImage() else { return nil }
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
        result.referenceSize = NSMakeSize(round(transform.size.width), round(transform.size.height))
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

    var isText: Bool {
        if case .text = content {
            return true
        }
        return false
    }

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
            let layout = location.badge.layout(referenceSize: referenceSize)
            return .venue(coordinates: badgeCoordinates(size: layout.size, radius: layout.radius), venue: location.venue)
        case let .link(link):
            let geometry = link.geometry(referenceSize: referenceSize)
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

    var color: EditImageCanvasColor? {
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

    mutating func setColor(_ color: EditImageCanvasColor) {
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

    var sizeValue: CGFloat? {
        switch content {
        case let .text(value): return value.fontSize
        case let .shape(value): return value.drawType == .stroke ? value.lineWidth : nil
        case let .bubble(value): return value.drawType == .stroke ? value.lineWidth : nil
        case let .vector(value): return value.lineWidth
        case .sticker, .location, .link, .reaction, .weather: return nil
        }
    }

    mutating func setSizeValue(_ size: CGFloat) {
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
            return location.badge.layout(referenceSize: referenceSize).size
        case let .link(link):
            return link.geometry(referenceSize: referenceSize).size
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
        return NSMakeRect(-size.width / 2.0, -size.height / 2.0, size.width, size.height)
    }

    func contains(_ point: CGPoint, tolerance: CGFloat, textSize: (Text, CGSize) -> CGSize) -> Bool {
        switch content {
        case let .vector(vector):
            let path = editImageCanvasVectorPath(vector, referenceSize: referenceSize)
            if path.contains(point) {
                return true
            }
            let hitPath = path.copy(strokingWithWidth: tolerance * 2.0, lineCap: .round, lineJoin: .round, miterLimit: 0)
            return hitPath.contains(point)
        default:
            let local = point.applying(localTransform.inverted())
            let localTolerance = tolerance / max(0.01, scale)
            var rect = selectionLocalRect(textSize: textSize)
            if case let .bubble(bubble) = content {
                rect.size.height += max(0, bubble.tailPosition.y)
            }
            let target = rect.insetBy(dx: -localTolerance, dy: -localTolerance)
            if case let .sticker(sticker) = content, sticker.isCameraInset {
                return CGPath(ellipseIn: target, transform: nil).contains(local)
            }
            return target.contains(local)
        }
    }
}

struct EditImageCanvasTransform {
    let size: CGSize
    let radians: CGFloat
    private let original: CGSize
    private let flipped: Bool
    private let cosine: CGFloat
    private let sine: CGFloat

    init(size original: CGSize, angle: CGFloat, flipped: Bool) {
        let radians = angle * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        self.radians = radians
        self.original = original
        self.flipped = flipped
        self.cosine = cosine
        self.sine = sine
        size = CGSize(width: abs(original.width * cosine) + abs(original.height * sine),
                      height: abs(original.width * sine) + abs(original.height * cosine))
    }

    func apply(_ point: CGPoint) -> CGPoint {
        let centeredX = (flipped ? original.width - point.x : point.x) - original.width / 2
        let centeredY = point.y - original.height / 2
        return CGPoint(x: centeredX * cosine - centeredY * sine + size.width / 2,
                       y: centeredX * sine + centeredY * cosine + size.height / 2)
    }
}

func editImageCanvasVectorMidPoint(start: CGPoint, end: CGPoint, mid: CGPoint) -> CGPoint {
    let distance = hypot(end.x - start.x, end.y - start.y)
    let angle = atan2(end.y - start.y, end.x - start.x)
    let p1 = CGPoint(x: start.x + distance * mid.x * cos(angle), y: start.y + distance * mid.x * sin(angle))
    let perpendicular = angle + .pi * 0.5
    return CGPoint(x: p1.x + distance * mid.y * cos(perpendicular), y: p1.y + distance * mid.y * sin(perpendicular))
}

func editImageCanvasVectorMid(start: CGPoint, end: CGPoint, midPoint: CGPoint) -> CGPoint {
    let distance = max(0.001, hypot(end.x - start.x, end.y - start.y))
    let dx = end.x - start.x
    let dy = end.y - start.y
    let t = ((midPoint.x - start.x) * dx + (midPoint.y - start.y) * dy) / (distance * distance)
    let pointOnLine = CGPoint(x: start.x + dx * t, y: start.y + dy * t)
    var height = hypot(midPoint.x - pointOnLine.x, midPoint.y - pointOnLine.y) / distance
    let cross = dx * (midPoint.y - start.y) - dy * (midPoint.x - start.x)
    if cross < 0 {
        height = -height
    }
    return CGPoint(x: t, y: height)
}
