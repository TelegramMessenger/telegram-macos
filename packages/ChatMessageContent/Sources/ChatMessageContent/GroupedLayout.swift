import PlatformServices
import ChatCore
import Foundation
import TelegramCore
import LoomApp
import TelegramMedia

public enum GroupedMediaType {
    case photoOrVideo
    case files
}

public class GroupedLayout {

    private struct CellLayout {
        let frame: NSRect
        let position: PlatformCorners
    }

    public internal(set) var dimensions: NSSize = .zero
    private var layouts: [EngineMessage.Id: CellLayout] = [:]
    public let messages: [EngineRawMessage]
    public private(set) var type: GroupedMediaType
    public init(_ messages: [EngineRawMessage], type: GroupedMediaType = .photoOrVideo) {
        switch type {
        case .photoOrVideo:
            self.messages = messages.filter { $0.anyMedia!.isInteractiveMedia }
        case .files:
            self.messages = messages.filter { $0.anyMedia is TelegramMediaFile }
        }
        self.type = type
    }
    
    public func contentKind(for index: Int) -> ChatMediaContentKind {
        ChatLayoutUtils.contentKind(for: messages[index].media[0])
    }
    
    public var count: Int {
        return messages.count
    }
    
    public func measure(_ maxSize: NSSize, spacing: CGFloat = 4.0, preview: Bool = false) {
        var layouts: [EngineMessage.Id: CellLayout] = [:]
        layouts.reserveCapacity(messages.count)
        let dimensions: NSSize
        switch type {
        case .photoOrVideo:
            let sizes = messages.map { ChatLayoutUtils.contentSize(for: $0.media[0], with: 320) }
            let grid = ChatAlbumGrid(sizes: sizes, maxSize: maxSize, spacing: spacing, preview: preview, scale: System.backingScale)
            for (message, cell) in zip(messages, grid.cells) {
                layouts[message.id] = CellLayout(frame: cell.layoutFrame, position: cell.positionFlags)
            }
            dimensions = grid.size
        case .files:
            var y: CGFloat = 0
            for message in messages {
                let file = message.anyMedia as? TelegramMediaFile
                let showsPreview = file?.isMusicFile == false && file?.previewRepresentations.isEmpty == false
                let height: CGFloat = showsPreview ? 70 : 40
                let frame = NSMakeRect(0, y, maxSize.width, height)
                layouts[message.id] = CellLayout(frame: frame, position: [])
                y += height + 8
            }
            dimensions = NSMakeSize(maxSize.width, y - 8)
        }
        self.layouts = layouts
        self.dimensions = dimensions
    }

    public func frame(for messageId: EngineMessage.Id) -> NSRect {
        return layouts[messageId]?.frame ?? .zero
    }

    public func frame(at index: Int) -> NSRect {
        return frame(for: messages[index].id)
    }

    public func position(for messageId: EngineMessage.Id) -> PlatformCorners {
        return layouts[messageId]?.position ?? []
    }

    public func position(at index: Int) -> PlatformCorners {
        return position(for: messages[index].id)
    }
    
}
