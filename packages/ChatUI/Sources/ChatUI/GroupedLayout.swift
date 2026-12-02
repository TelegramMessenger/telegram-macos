import Cocoa
import TelegramCore

import TGUIKit
import Postbox
import TelegramMediaUtils

final class MessagePhotoInfo {
    let mid:MessageId
    let imageSize: NSSize
    var layoutFrame: NSRect = NSZeroRect
    fileprivate(set) var positionFlags: LayoutPositionFlags = .none
    
    init(_ message: Message) {
        self.mid = message.id
        
        self.imageSize = ChatLayoutUtils.contentSize(for: message.media[0], with: 320)

    }
}


public enum GroupedMediaType {
    case photoOrVideo
    case files
}

public class GroupedLayout {

    public internal(set) var dimensions: NSSize = NSZeroSize
    var layouts:[MessageId: MessagePhotoInfo] = [:]
    public private(set) var messages:[Message]
    public private(set) var type: GroupedMediaType
    public init(_ messages: [Message], type: GroupedMediaType = .photoOrVideo) {
        switch type {
        case .photoOrVideo:
            self.messages = messages.filter { $0.anyMedia!.isInteractiveMedia }
        case .files:
            self.messages = messages.filter { $0.anyMedia is TelegramMediaFile }
        }
        self.type = type
    }
    
    public func contentNode(for index: Int) -> ChatMediaContentView.Type {
        return ChatLayoutUtils.contentNode(for: messages[index].media[0])
    }
    
    public var count: Int {
        return messages.count
    }
    
    public func message(at point: NSPoint) -> Message? {
        for i in 0 ..< messages.count {
            if NSPointInRect(point, frame(at: i)) {
                return messages[i]
            }
        }
        return nil
    }
    
    public func index(at point: NSPoint) -> Int? {
        let frames = (0 ..< count).map { frame(at: $0) }
        return frames.firstIndex(where: { NSPointInRect(point, $0) }) ?? frames.firstIndex(where: { NSPointInRect(point, $0.insetBy(dx: -20, dy: 0)) })
    }
    
    public func measure(_ maxSize: NSSize, spacing: CGFloat = 4.0, preview: Bool = false) {
        
        switch type {
        case .photoOrVideo:
            let infos = messages.map { MessagePhotoInfo($0) }
            let grid = ChatAlbumGrid(sizes: infos.map(\.imageSize), maxSize: maxSize, spacing: spacing, preview: preview, scale: System.backingScale)
            layouts = [:]
            for (info, cell) in zip(infos, grid.cells) {
                info.layoutFrame = cell.layoutFrame
                info.positionFlags = cell.positionFlags
                layouts[info.mid] = info
            }
            dimensions = grid.size
        case .files:
            var layouts: [MessageId: MessagePhotoInfo] = [:]
            var y: CGFloat = 0
            for (i, message) in messages.enumerated() {
                let info = MessagePhotoInfo(message)
                var height:CGFloat = 40
                if let file = message.anyMedia as? TelegramMediaFile {
                    if file.isMusicFile {
                        height = 40
                    } else if file.previewRepresentations.isEmpty {
                        height = 40
                    } else {
                        height = 70
                    }
                }
                
                info.layoutFrame = NSMakeRect(0, y, maxSize.width, height)
                var flags: LayoutPositionFlags = []
                if i == 0 {
                    flags.insert(.top)
                    flags.insert(.right)
                    flags.insert(.left)
                    
                    if messages.count == 1 {
                        flags.insert(.bottom)
                    }
                } else if i == messages.count - 1 {
                    flags.insert(.right)
                    flags.insert(.left)
                    flags.insert(.bottom)
                }
                layouts[message.id] = info
                y += height + 8
            }
            self.layouts = layouts

            self.dimensions = NSMakeSize(maxSize.width, y - 8)
        }
    }
    
    public func frame(for messageId: MessageId) -> NSRect {
        guard let photo = layouts[messageId] else {
            return NSZeroRect
        }
        return photo.layoutFrame
    }
    
    public func frame(at index: Int) -> NSRect {
        return frame(for: messages[index].id)
    }
    
    public func position(for messageId: MessageId) -> LayoutPositionFlags {
        guard let photo = layouts[messageId] else {
            return .none
        }
        return photo.positionFlags
    }
    
    
    public func moveItemIfNeeded(at index:Int, point: NSPoint) -> Int? {
        
        for i in 0 ..< count {
            let frame = self.frame(at: i)
            if NSPointInRect(point, frame) && i != index {
                let current = messages[index]
                messages.remove(at: index)
                messages.insert(current, at: i)
                return i
            }
        }
        
        return nil
    }
    
    public func position(at index: Int) -> LayoutPositionFlags {
        return position(for: messages[index].id)
    }
    
}
