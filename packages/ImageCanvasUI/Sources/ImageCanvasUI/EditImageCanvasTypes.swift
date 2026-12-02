import Cocoa
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TGUIKit
import AppAnalytics

public final class EditImageDrawTouch: Equatable {
    public enum Action: String, Codable {
        case draw
        case drawArrow
        case clear
        case marker
        case neon
        case blur
        case fill
        case eraseAll
        case blurAll
    }

    public static func == (lhs: EditImageDrawTouch, rhs: EditImageDrawTouch) -> Bool {
        return lhs.lines == rhs.lines &&
            lhs.color.argb == rhs.color.argb &&
            lhs.width == rhs.width &&
            lhs.action == rhs.action &&
            lhs.canvasSize == rhs.canvasSize
    }

    public private(set) var lines: [NSPoint]
    public let color: NSColor
    public let width: CGFloat
    public let action: Action
    public let canvasSize: NSSize

    public init(action: Action, point: NSPoint, canvasSize: NSSize, color: NSColor, width: CGFloat) {
        self.action = action
        self.lines = [point]
        self.color = color
        self.width = width
        self.canvasSize = canvasSize
    }

    public init(action: Action, lines: [NSPoint], canvasSize: NSSize, color: NSColor, width: CGFloat) {
        self.action = action
        self.lines = lines
        self.color = color
        self.width = width
        self.canvasSize = canvasSize
    }

    func addPoint(_ point: NSPoint) {
        self.lines.append(point)
    }

    func copy() -> EditImageDrawTouch {
        return EditImageDrawTouch(action: action, lines: lines, canvasSize: canvasSize, color: color, width: width)
    }
}

public enum EditImageCanvasInitialTool {
    case text
    case stickers
    case link
    case storyPreview(CGPoint)
}

public struct EditImageCanvasOptions {
    public var initialTool: EditImageCanvasInitialTool?
    public var embeddedInStory: Bool
    public var storyPreviewFrame: ((CGSize) -> CGRect)?
    public var pickStoryLocation: ((Window, EditImageCanvasLocation?, @escaping (EditImageCanvasLocation) -> Void) -> Void)?
    public var pickStoryLink: ((Window, EditImageCanvasLink?, @escaping (EditImageCanvasLink) -> Void) -> Void)?
    public var maximumStoryLinks: Int
    public var maximumStoryReactions: Int
    public var loadStoryHeartArtwork: (() -> Signal<EditImageCanvasReaction?, NoError>)?
    public var loadStoryWeather: (() -> Signal<EditImageCanvasWeatherResult, NoError>)?
    public var makeStoryReactionPicker: ((MessageReaction.Reaction, @escaping (EditImageCanvasReaction) -> Void) -> ViewController?)?
    public var onCancelled: (() -> Void)?
    public var exportImage: (([EditImageDrawTouch], [EditImageCanvasEntity], @escaping () -> Bool, @escaping (Bool) -> Void) -> Disposable)?
    public var alone: Bool
    public var analyticsContext: AnalyticsContext?

    public init(
        initialTool: EditImageCanvasInitialTool? = nil,
        embeddedInStory: Bool = false,
        storyPreviewFrame: ((CGSize) -> CGRect)? = nil,
        pickStoryLocation: ((Window, EditImageCanvasLocation?, @escaping (EditImageCanvasLocation) -> Void) -> Void)? = nil,
        pickStoryLink: ((Window, EditImageCanvasLink?, @escaping (EditImageCanvasLink) -> Void) -> Void)? = nil,
        maximumStoryLinks: Int = 3,
        maximumStoryReactions: Int = 1,
        loadStoryHeartArtwork: (() -> Signal<EditImageCanvasReaction?, NoError>)? = nil,
        loadStoryWeather: (() -> Signal<EditImageCanvasWeatherResult, NoError>)? = nil,
        makeStoryReactionPicker: ((MessageReaction.Reaction, @escaping (EditImageCanvasReaction) -> Void) -> ViewController?)? = nil,
        onCancelled: (() -> Void)? = nil,
        exportImage: (([EditImageDrawTouch], [EditImageCanvasEntity], @escaping () -> Bool, @escaping (Bool) -> Void) -> Disposable)? = nil,
        alone: Bool = false,
        analyticsContext: AnalyticsContext? = nil
    ) {
        self.initialTool = initialTool
        self.embeddedInStory = embeddedInStory
        self.storyPreviewFrame = storyPreviewFrame
        self.pickStoryLocation = pickStoryLocation
        self.pickStoryLink = pickStoryLink
        self.maximumStoryLinks = maximumStoryLinks
        self.maximumStoryReactions = maximumStoryReactions
        self.loadStoryHeartArtwork = loadStoryHeartArtwork
        self.loadStoryWeather = loadStoryWeather
        self.makeStoryReactionPicker = makeStoryReactionPicker
        self.onCancelled = onCancelled
        self.exportImage = exportImage
        self.alone = alone
        self.analyticsContext = analyticsContext
    }
}

enum EditImageCanvasMode {
    case drawing
    case sticker
    case text
}

struct EditImageCanvasSnapshot {
    let touches: [EditImageDrawTouch]
    let entities: [EditImageCanvasEntity]
}

struct EditImageCanvasState {
    var tool: EditImageCanvasTool
    var tools: [EditImageCanvasTool: EditImageCanvasToolState]
    var touches: [EditImageDrawTouch]
    var entities: [EditImageCanvasEntity]
    var selectedEntityId: Int64?
    var editingEntityId: Int64?
    var isStickerPickerShown = false
    var undo: [EditImageCanvasSnapshot] = []
    var redo: [EditImageCanvasSnapshot] = []

    func entity(_ id: Int64) -> EditImageCanvasEntity? {
        return entities.first(where: { $0.id == id })
    }

    var selectedEntity: EditImageCanvasEntity? {
        guard let id = editingEntityId ?? selectedEntityId else {
            return nil
        }
        return entity(id)
    }

    mutating func updateEntity(_ id: Int64, _ f: (inout EditImageCanvasEntity) -> Void) {
        if let index = entities.firstIndex(where: { $0.id == id }) {
            f(&entities[index])
        }
    }

    var mode: EditImageCanvasMode {
        if isStickerPickerShown {
            return .sticker
        }
        guard let entity = selectedEntity else {
            return .drawing
        }
        switch entity.content {
        case .sticker, .reaction:
            return .sticker
        case .text:
            return .text
        default:
            return .drawing
        }
    }

    var toolState: EditImageCanvasToolState {
        return tools[tool] ?? EditImageCanvasToolSettings.defaults()[tool]!
    }

    var drawingColor: EditImageCanvasColor {
        if tool.hasColor {
            return toolState.color
        }
        return tools[.pen]?.color ?? .white
    }

    var currentColor: EditImageCanvasColor {
        return selectedEntity?.color ?? drawingColor
    }

    var currentSizeValue: CGFloat? {
        if let entity = selectedEntity {
            return entity.sizeValue
        }
        return toolState.size
    }

    var canUndo: Bool {
        return !undo.isEmpty
    }

    var canRedo: Bool {
        return !redo.isEmpty
    }

    var canClear: Bool {
        return !touches.isEmpty || !entities.isEmpty
    }

    var snapshot: EditImageCanvasSnapshot {
        return EditImageCanvasSnapshot(touches: touches, entities: entities)
    }
}
