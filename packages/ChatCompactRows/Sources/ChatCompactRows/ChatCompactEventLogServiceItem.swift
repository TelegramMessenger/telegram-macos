import InlineStickerLayer
import InputDataUI
import ChatCore
import Cocoa
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import HostedRows
import InputTextView
import LoomAppKit
import Quartz.ImageKit

public final class ChatCompactEventLogServiceItem: HostedRowItem {
    public struct Block {
        public let peer: Peer
        public let name: ChatResizableLabel
        public let date: ChatResizableLabel
        public let content: ChatResizableLabel
        public let panel: (header: ChatResizableLabel, content: ChatResizableLabel)?

        public init(peer: Peer, name: ChatResizableLabel, date: ChatResizableLabel, content: ChatResizableLabel,
                    panel: (header: ChatResizableLabel, content: ChatResizableLabel)?) {
            self.peer = peer
            self.name = name
            self.date = date
            self.content = content
            self.panel = panel
        }
    }

    public struct Frames {
        public var text: CGRect?
        public var image: CGRect?
        public var avatar: CGRect?
        public var name: CGPoint = .zero
        public var date: CGPoint = .zero
        public var content: CGPoint = .zero
        public var panel: CGRect?
        public var panelHeader: CGPoint = .zero
        public var panelContent: CGPoint = .zero
    }

    static let inset: CGFloat = 20
    static let verticalInset: CGFloat = 6
    static let avatarSide: CGFloat = 36
    static let imageSide: CGFloat = 70

    let chatInteraction: ChatInteraction
    public let presentation: TelegramPresentationTheme
    public let text: ChatResizableLabel
    public let block: Block?
    public let image: TelegramMediaImage?
    private let id: AnyHashable
    private let menu: () -> [ContextMenuItem]
    private let spoken: String?
    public private(set) var frames = Frames()

    public init(_ initialSize: NSSize, stableId: AnyHashable, interaction: ChatInteraction, text: ChatResizableLabel, block: Block?, image: TelegramMediaImage?,
                imageArguments: TransformImageArguments?, accessibilityLabel: String?, menu: @escaping () -> [ContextMenuItem]) {
        self.chatInteraction = interaction
        self.presentation = theme
        self.text = text
        self.block = block
        self.image = imageArguments == nil ? nil : image
        self.id = stableId
        self.menu = menu
        self.spoken = accessibilityLabel
        super.init(initialSize)
    }

    public var context: any AccountContextProtocol { chatInteraction.interactionContext }

    override public var stableId: AnyHashable { id }
    override public var isSelectable: Bool { false }
    override public var backdorColor: NSColor { .clear }
    override public var accessibilityLabel: String? { spoken }
    override public var accessibilityRole: NSAccessibility.Role? { .staticText }

    override public func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        nil
    }

    var blockHeight: CGFloat {
        guard let block else { return 0 }
        var height = block.name.size.height + 2 + block.content.size.height
        if let panel = block.panel {
            height += Self.verticalInset + panel.header.size.height + 2 + panel.content.size.height
        }
        return max(Self.avatarSide, height)
    }

    override public var height: CGFloat {
        var height = text.size.height + Self.verticalInset * 2
        if block != nil {
            height += blockHeight
            if text.size.height > 0 { height += Self.verticalInset }
        }
        if image != nil { height += Self.imageSide + Self.verticalInset }
        return height
    }

    override public func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let inner = width - Self.inset * 2
        text.measure(width: inner)
        if let block {
            let contentInset = Self.avatarSide + 10
            block.name.measure(width: inner - contentInset)
            block.date.measure(width: .greatestFiniteMagnitude)
            let contentWidth = inner - contentInset - block.date.size.width
            block.content.measure(width: contentWidth)
            block.panel?.header.measure(width: contentWidth)
            block.panel?.content.measure(width: contentWidth)
        }
        frames = layout(width: width)
        return result
    }

    private func layout(width: CGFloat) -> Frames {
        var frames = Frames()
        let size = text.size
        let textFrame = CGRect(x: CGFloat(roundf(Float((width - size.width) / 2))), y: Self.verticalInset, width: size.width, height: size.height)
        if size.height > 0, size.width > 0 { frames.text = textFrame }
        let top = (size.height != 0 ? textFrame.maxY : 0) + Self.verticalInset
        if image != nil {
            frames.image = CGRect(x: CGFloat(roundf(Float((width - Self.imageSide) / 2))), y: top, width: Self.imageSide, height: Self.imageSide)
        }
        if let block {
            let origin = CGPoint(x: Self.inset, y: top)
            let inner = width - Self.inset * 2
            let left = origin.x + Self.avatarSide + 10
            frames.avatar = CGRect(origin: origin, size: NSMakeSize(Self.avatarSide, Self.avatarSide))
            frames.name = CGPoint(x: left, y: origin.y)
            frames.date = CGPoint(x: origin.x + inner - block.date.size.width, y: origin.y)
            frames.content = CGPoint(x: left, y: origin.y + block.name.size.height + 2)
            if let panel = block.panel {
                let y = frames.content.y + block.content.size.height + Self.verticalInset
                let height = panel.header.size.height + 2 + panel.content.size.height
                frames.panel = CGRect(x: left, y: y, width: inner, height: height)
                frames.panelHeader = CGPoint(x: left + 8, y: y)
                frames.panelContent = CGPoint(x: left + 8, y: y + panel.header.size.height + 2)
            }
        }
        return frames
    }

    public func openAuthor() {
        guard let block else { return }
        chatInteraction.openInfo(block.peer.id, false, nil, nil)
    }

    override public func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        let target = textTarget(at: location)
        return .single(Self.menuItems(layout: target?.layout, point: target.map { NSMakePoint(location.x - $0.origin.x, location.y - $0.origin.y) },
                                      window: context.window, moderation: menu()))
    }

    func textTarget(at location: NSPoint) -> (layout: TelegramTextLayout, origin: CGPoint)? {
        var candidates: [(layout: TelegramTextLayout, origin: CGPoint)] = []
        if let rect = frames.text { candidates.append((text.label, rect.origin)) }
        if let block {
            candidates.append((block.name.label, frames.name))
            candidates.append((block.content.label, frames.content))
            if let panel = block.panel {
                candidates.append((panel.header.label, frames.panelHeader))
                candidates.append((panel.content.label, frames.panelContent))
            }
        }
        return candidates.first { $0.layout.value.length > 0 && CGRect(origin: $0.origin, size: $0.layout.size).contains(location) }
    }

    public func openLink(at location: NSPoint) -> Bool {
        guard let target = textTarget(at: location) else { return false }
        return Self.openLink(layout: target.layout, point: NSMakePoint(location.x - target.origin.x, location.y - target.origin.y))
    }

    public func hasLink(at location: NSPoint) -> Bool {
        guard let target = textTarget(at: location) else { return false }
        return target.layout.link(at: NSMakePoint(location.x - target.origin.x, location.y - target.origin.y)) != nil
    }

    public static func openLink(layout: SelectableChatText, point: NSPoint) -> Bool {
        guard let link = layout.link(at: point) else { return false }
        layout.interactions.processURL(link.0)
        return true
    }

    public static func menuItems(layout: SelectableChatText?, point: NSPoint?, window: Window?, moderation: [ContextMenuItem]) -> [ContextMenuItem] {
        var items: [ContextMenuItem] = []
        if let layout, layout.value.length > 0 {
            let value = layout.value
            let interactions = layout.interactions
            let link = point.flatMap { layout.link(at: $0) }
            let resolved = link.flatMap { interactions.resolveLink($0.0) }
            let title = resolved.flatMap { _ in link.map { interactions.localizeLinkCopy($0.1) } }
            let translation = resolved == nil ? window.flatMap { interactions.translate?(value.string, $0) } : nil
            items = LoomMenuHost.copyItems(linkTitle: title, resolved: resolved != nil, translation: translation) {
                if let resolved {
                    Platform.current.pasteboard.copy(resolved)
                } else if interactions.copy?() != true, !interactions.copyValue(value, NSRange(location: 0, length: value.length)) {
                    Platform.current.pasteboard.copy(value.string)
                }
            }
        }
        if !moderation.isEmpty {
            if !items.isEmpty { items.append(ContextMenuItem.separator()) }
            items += moderation
        }
        return items
    }

    public func photoSignal(scale: CGFloat) -> Signal<ImageDataTransformation, NoError>? {
        guard let image else { return nil }
        return chatMessagePhoto(account: context.account, imageReference: ImageMediaReference.standalone(media: image), toRepresentationSize: NSMakeSize(100, 100), scale: scale)
    }
}
