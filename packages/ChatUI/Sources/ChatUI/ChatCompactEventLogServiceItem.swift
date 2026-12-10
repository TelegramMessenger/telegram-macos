import Cocoa
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import HostedRows
import LocalAnimations
import TGUIKit
import Quartz.ImageKit

public final class ChatCompactEventLogServiceItem: HostedRowItem {
    public struct Block {
        public let peer: Peer
        public let name: TextViewLayout
        public let date: TextViewLayout
        public let content: TextViewLayout
        public let panel: (header: TextViewLayout, content: TextViewLayout)?

        public init(peer: Peer, name: TextViewLayout, date: TextViewLayout, content: TextViewLayout, panel: (header: TextViewLayout, content: TextViewLayout)?) {
            self.peer = peer
            self.name = name
            self.date = date
            self.content = content
            self.panel = panel
        }
    }

    struct Frames {
        var text: CGRect?
        var image: CGRect?
        var avatar: CGRect?
        var name: CGPoint = .zero
        var date: CGPoint = .zero
        var content: CGPoint = .zero
        var panel: CGRect?
        var panelHeader: CGPoint = .zero
        var panelContent: CGPoint = .zero
    }

    static let inset: CGFloat = 20
    static let verticalInset: CGFloat = 6
    static let avatarSide: CGFloat = 36
    static let imageSide: CGFloat = 70

    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let text: TextViewLayout
    let block: Block?
    let image: TelegramMediaImage?
    let imageArguments: TransformImageArguments?
    private let id: AnyHashable
    private let menu: () -> [ContextMenuItem]
    private let spoken: String?
    private(set) var frames = Frames()

    public init(_ initialSize: NSSize, stableId: AnyHashable, interaction: ChatInteraction, text: TextViewLayout, block: Block?, image: TelegramMediaImage?,
                imageArguments: TransformImageArguments?, accessibilityLabel: String?, menu: @escaping () -> [ContextMenuItem]) {
        self.chatInteraction = interaction
        self.presentation = theme
        self.text = text
        self.block = block
        self.image = imageArguments == nil ? nil : image
        self.imageArguments = image == nil ? nil : imageArguments
        self.id = stableId
        self.menu = menu
        self.spoken = accessibilityLabel
        super.init(initialSize)
    }

    var context: any AccountContextProtocol { chatInteraction.interactionContext }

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
        var height = block.name.layoutSize.height + 2 + block.content.layoutSize.height
        if let panel = block.panel {
            height += Self.verticalInset + panel.header.layoutSize.height + 2 + panel.content.layoutSize.height
        }
        return max(Self.avatarSide, height)
    }

    override public var height: CGFloat {
        var height = text.layoutSize.height + Self.verticalInset * 2
        if block != nil {
            height += blockHeight
            if text.layoutSize.height > 0 { height += Self.verticalInset }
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
            block.content.measure(width: inner - contentInset - block.date.layoutSize.width)
            block.panel?.header.measure(width: inner - contentInset - block.date.layoutSize.width)
            block.panel?.content.measure(width: inner - contentInset - block.date.layoutSize.width)
        }
        frames = layout(width: width)
        return result
    }

    private func layout(width: CGFloat) -> Frames {
        var frames = Frames()
        let size = text.layoutSize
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
            frames.date = CGPoint(x: origin.x + inner - block.date.layoutSize.width, y: origin.y)
            frames.content = CGPoint(x: left, y: origin.y + block.name.layoutSize.height + 2)
            if let panel = block.panel {
                let y = frames.content.y + block.content.layoutSize.height + Self.verticalInset
                let height = panel.header.layoutSize.height + 2 + panel.content.layoutSize.height
                frames.panel = CGRect(x: left, y: y, width: inner, height: height)
                frames.panelHeader = CGPoint(x: left + 8, y: y)
                frames.panelContent = CGPoint(x: left + 8, y: y + panel.header.layoutSize.height + 2)
            }
        }
        return frames
    }

    func openAuthor() {
        guard let block else { return }
        chatInteraction.openInfo(block.peer.id, false, nil, nil)
    }

    override public func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        let target = textTarget(at: location)
        return .single(Self.menuItems(layout: target?.layout, point: target.map { NSMakePoint(location.x - $0.origin.x, location.y - $0.origin.y) },
                                      window: context.window, moderation: menu()))
    }

    func textTarget(at location: NSPoint) -> (layout: TextViewLayout, origin: CGPoint)? {
        var candidates: [(layout: TextViewLayout, origin: CGPoint)] = []
        if let rect = frames.text { candidates.append((text, rect.origin)) }
        if let block {
            candidates.append((block.name, frames.name))
            candidates.append((block.content, frames.content))
            if let panel = block.panel {
                candidates.append((panel.header, frames.panelHeader))
                candidates.append((panel.content, frames.panelContent))
            }
        }
        candidates = candidates.filter { $0.layout.attributedString.length > 0 }
        return candidates.first { CGRect(origin: $0.origin, size: $0.layout.layoutSize).contains(location) }
    }

    func openLink(at location: NSPoint) -> Bool {
        guard let target = textTarget(at: location) else { return false }
        return Self.openLink(layout: target.layout, point: NSMakePoint(location.x - target.origin.x, location.y - target.origin.y))
    }

    func hasLink(at location: NSPoint) -> Bool {
        guard let target = textTarget(at: location) else { return false }
        return target.layout.link(at: NSMakePoint(location.x - target.origin.x, location.y - target.origin.y)) != nil
    }

    static func openLink(layout: TextViewLayout, point: NSPoint) -> Bool {
        guard let link = layout.link(at: point) else { return false }
        layout.interactions.processURL(link.0)
        return true
    }

    static func menuItems(layout: TextViewLayout?, point: NSPoint?, window: Window?, moderation: [ContextMenuItem]) -> [ContextMenuItem] {
        var items: [ContextMenuItem] = []
        if let layout, layout.attributedString.length > 0 {
            let attributed = layout.attributedString
            let interactions = layout.interactions
            let link = point.flatMap { layout.link(at: $0) }
            let resolved = link.flatMap { interactions.resolveLink($0.0) }
            let title = resolved.flatMap { _ in link.map { interactions.localizeLinkCopy($0.1) } } ?? localizedString("Text.Copy")
            items.append(ContextMenuItem(title, handler: {
                if let resolved {
                    copyToClipboard(resolved)
                } else if interactions.copy?() != true, !interactions.copyAttributedString(attributed) {
                    copyToClipboard(attributed.string)
                }
            }, itemImage: MenuAnimation.menu_copy.value))
            if resolved == nil, let window, let translate = interactions.translate?(attributed.string, window) {
                items.append(translate)
            }
        }
        if !moderation.isEmpty {
            if !items.isEmpty { items.append(ContextSeparatorItem()) }
            items += moderation
        }
        return items
    }

    func drawn(width: CGFloat) -> ChatLoomDrawnService? {
        guard width.isFinite, width > 0, oldWidth == width else { return nil }
        var result = ChatLoomDrawnService(kind: .service)
        if let rect = frames.text {
            guard ChatLoomDrawnService.measured(text) != nil, ChatLoomDrawnService.valid(rect) else { return nil }
            result.layers.append(.text("s", text, rect.origin))
            result.regions.append((.text, rect))
        }
        if let rect = frames.image {
            result.layers.append(.asset(.photo, rect))
            result.regions.append((.photo, rect))
        }
        if let block, let avatar = frames.avatar {
            result.layers.append(.asset(.logAvatar, avatar))
            result.regions.append((.logAvatar, avatar))
            for (suffix, layout, origin) in [("n", block.name, frames.name), ("d", block.date, frames.date), ("c", block.content, frames.content)] {
                guard layout.layoutSize.height > 0 else { continue }
                guard ChatLoomDrawnService.measured(layout) != nil else { return nil }
                result.layers.append(.text(suffix, layout, origin))
                if suffix != "d" { result.regions.append((.text, CGRect(origin: origin, size: layout.layoutSize))) }
            }
            if let panel = block.panel, let rect = frames.panel {
                guard ChatLoomDrawnService.valid(rect) else { return nil }
                guard let bar = Self.panelBar(height: rect.height, color: presentation.colors.accent) else { return nil }
                result.layers.append(.picture(bar, CGRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height), flipped: false))
                for (suffix, layout, origin) in [("ph", panel.header, frames.panelHeader), ("pc", panel.content, frames.panelContent)] {
                    guard layout.layoutSize.height > 0 else { continue }
                    guard ChatLoomDrawnService.measured(layout) != nil else { return nil }
                    result.layers.append(.text(suffix, layout, origin))
                    result.regions.append((.text, CGRect(origin: origin, size: layout.layoutSize)))
                }
            }
        }
        return result
    }

    static func panelBar(height: CGFloat, color: NSColor) -> CGImage? {
        generateImage(NSMakeSize(2, height), rotatedContext: { size, ctx in
            ctx.clear(size.bounds)
            let radius: CGFloat = 1
            ctx.setFillColor(color.cgColor)
            ctx.fill(NSMakeRect(0, radius, 2, size.height - radius * 2))
            ctx.fillEllipse(in: CGRect(origin: .zero, size: CGSize(width: radius * 2, height: radius * 2)))
            ctx.fillEllipse(in: CGRect(origin: CGPoint(x: 0, y: size.height - radius * 2), size: CGSize(width: radius * 2, height: radius * 2)))
        })
    }

    func photoSignal(scale: CGFloat) -> Signal<ImageDataTransformation, NoError>? {
        guard let image else { return nil }
        return chatMessagePhoto(account: context.account, imageReference: ImageMediaReference.standalone(media: image), toRepresentationSize: NSMakeSize(100, 100), scale: scale)
    }
}
