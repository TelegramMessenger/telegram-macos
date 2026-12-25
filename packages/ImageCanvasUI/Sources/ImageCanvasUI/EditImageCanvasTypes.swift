import Foundation
import InputDataUI; import LoomCore; import LoomUI; import LoomSignalBridge; import PlatformServices
import SwiftSignalKit
import TelegramCore
import Colors
import AppAnalytics
import PhotoEditing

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
    public let color: PlatformColor
    public let width: CGFloat
    public let action: Action
    public let canvasSize: NSSize

    public convenience init(action: Action, point: NSPoint, canvasSize: NSSize, color: PlatformColor, width: CGFloat) {
        self.init(action: action, lines: [point], canvasSize: canvasSize, color: color, width: width)
    }

    public init(action: Action, lines: [NSPoint], canvasSize: NSSize, color: PlatformColor, width: CGFloat) {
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
    public var pickStoryLocation: ((HandlerWindow, EditImageCanvasLocation?, @escaping (EditImageCanvasLocation) -> Void) -> Void)?
    public var pickStoryLink: ((HandlerWindow, EditImageCanvasLink?, @escaping (EditImageCanvasLink) -> Void) -> Void)?
    public var makeStoryReactionPicker: ((EditImageCanvasReaction, @escaping (EditImageCanvasReaction) -> Void) -> LoomScreenController?)?
    public var maximumStoryLinks: Int
    public var maximumStoryReactions: Int
    public var onCancelled: (() -> Void)?
    public var exportImage: (([EditImageDrawTouch], [EditImageCanvasEntity], @escaping () -> Bool, @escaping (Bool) -> Void) -> Disposable)?
    public var alone: Bool
    public var analyticsContext: AnalyticsContext?

    public init(
        initialTool: EditImageCanvasInitialTool? = nil,
        embeddedInStory: Bool = false,
        storyPreviewFrame: ((CGSize) -> CGRect)? = nil,
        pickStoryLocation: ((HandlerWindow, EditImageCanvasLocation?, @escaping (EditImageCanvasLocation) -> Void) -> Void)? = nil,
        pickStoryLink: ((HandlerWindow, EditImageCanvasLink?, @escaping (EditImageCanvasLink) -> Void) -> Void)? = nil,
        maximumStoryLinks: Int = 3,
        maximumStoryReactions: Int = 1,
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
        self.onCancelled = onCancelled
        self.exportImage = exportImage
        self.alone = alone
        self.analyticsContext = analyticsContext
    }
}

typealias EditImageCanvasState = CanvasEditing<EditImageDrawTouch, EditImageCanvasEntity>
typealias EditImageCanvasSnapshot = EditImageCanvasState.Snapshot
