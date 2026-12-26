import InputDataUI
import InputView
import InputTextView
import LoomCore
import LoomUI
import Foundation
import PlatformServices
import AppAnalytics
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMediaImages
import TelegramMedia
import ChatCore
import ChatModeTypes
import TelegramTheme
import TelegramUtils

public struct StoryCameraInsetTransform {
    public let id: Int64
    public var center: CGPoint
    public var widthFraction: CGFloat
    public var rotation: CGFloat

    public init(id: Int64, center: CGPoint, widthFraction: CGFloat, rotation: CGFloat) {
        self.id = id
        self.center = center
        self.widthFraction = widthFraction
        self.rotation = rotation
    }
}

public protocol StoryCameraInsetEdits: StoryCanvasEdits {
    func cameraInset(at point: CGPoint) -> StoryCameraInsetTransform?
    func placingCameraInset(_ transform: StoryCameraInsetTransform) -> any StoryCanvasEdits
}

public enum StoryCreationTool {
    case draw
    case text
    case stickers
    case link
    case preview(CGPoint)
}

public struct StoryCanvasSetup {
    public final class Output { public var edits: (any StoryCanvasEdits)? }
    public let output = Output()
    public let tool: StoryCreationTool
    public let sourceLocation: PlatformCoordinate?
    public let legacyLink: StoryCreationLink?
    public let previewFrame: (CGSize) -> CGRect
}

public protocol StoryEntertainmentHost: AnyObject {
    var entertainmentController: LoomScreenHost { get }
    var emojiController: LoomScreenHost? { get }
    func update(chatInteraction: ChatInteraction)
    func updateEmojiPanel(chatInteraction: ChatInteraction)
}

public protocol StoryEmojiPopoverHost: AnyObject {
    func show(for anchor: LoomPresentationHost, insert: @escaping (Updated_ChatTextInputState) -> Void)
}

enum StoriesAppActions {
    static func showListStoryObserved(_ context: any AccountContextProtocol, _ listContext: StoryListContext, _ peerId: PeerId, _ initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext) {
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        if let initialId { origin = origin.restricting(peerId: initialId.peerId) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        StoryViewerLoomLibrary.showListStory(context: context, listContext: listContext, peerId: peerId, initialId: initialId, analyticsContext: origin)
    }
}

public enum StoriesHooks {
    public static var restoreStoryCanvas: ((Data) throws -> any StoryCanvasEdits)?
    public static var makeStoryCanvas: (any AccountContextProtocol, LoomPixelImage, StoryCanvasSetup, @escaping (Value) -> Void) -> LoomScreenController? = { _, _, _, _ in nil }
    public static var makeStoryCameraInset: ((LoomPixelImage, CGRect, CGSize) -> (any StoryCanvasEdits)?)?
    public static var reverseGeocodeCityStreet: ((Double, Double) -> Signal<(city: String?, street: String?), NoError>)?
    public static var makeStoryEntertainment: (any AccountContextProtocol, CGSize, TelegramPresentationTheme, AnalyticsContext) -> (any StoryEntertainmentHost)? = { _, _, _, _ in nil }
    public static var makeStoryEmojiPopover: (any AccountContextProtocol, TelegramPresentationTheme) -> (any StoryEmojiPopoverHost)? = { _, _ in nil }
    public static var makeSeenPeerMenuItem: (String, Peer, any AccountContextProtocol, @escaping () -> Void) -> ContextMenuItem = { title, _, _, handler in ContextMenuItem(title, handler: handler) }
    public static var bindPreviewSendValidation: (ModalPresentable, @escaping () -> Bool) -> Bool = { _, _ in false }
    public static var attachPreviewJourney: (ModalPresentable, AnalyticsMediaJourney) -> Void = { _, journey in journey.discard() }
}
