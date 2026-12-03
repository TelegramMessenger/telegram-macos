import Cocoa
import CoreText
import InputDataUI
import HostedRows
import TGUIKit
import Localization
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import LocalAnimations

final class PeerInfoAddressOnlyRowItem: PeerInfoRowItem {
    static let moreLeadingInset: CGFloat = 10

    let address: String
    let title = L.peerInfo.businessLocation.localizedLowercase
    private let addressFont: NSFont = .normal(.title)
    private let titleFont: NSFont = .normal(.text)
    private let rowBackground = theme.colors.background
    private let addressColor = theme.colors.text
    private let titleColor = theme.colors.grayText
    private let moreColor = theme.colors.link
    private let moreMarkup = L.peerInfo.showMoreText
    private(set) var isExpanded = false
    private var measuredTextWidth: CGFloat?
    private var neutralText: Text?
    private var coloredText: (PeerInfoCardAppearance, Text)?

    init(_ size: CGSize, stableId: AnyHashable, address: String, viewType: PeerInfoViewType) {
        self.address = address.trimmed.fullTrimmed
        super.init(size, stableId: stableId, type: .none, viewType: viewType)
    }

    private var availableTextWidth: CGFloat {
        let edges = viewType.innerInset
        return max(.leastNonzeroMagnitude, blockWidth - edges.left - edges.right)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let textWidth = availableTextWidth
        if measuredTextWidth != textWidth {
            measuredTextWidth = textWidth
            neutralText = shape(color: nil)
            coloredText = nil
        }
        return result
    }

    override var blockWidth: CGFloat {
        PeerInfoCardAppearance.cardWidth(for: width)
    }

    var hasMore: Bool { !isExpanded && (neutralText?.address?.lines.count ?? 0) > 3 }

    func expand() {
        isExpanded = true
    }

    override var height: CGFloat {
        let edges = viewType.innerInset
        return edges.top + edges.bottom + (neutralText?.title?.size.height ?? 0) + addressHeight
    }

    private var addressHeight: CGFloat {
        guard let layout = neutralText?.address else { return 0 }
        return hasMore ? layout.origins[2].y + 2 : layout.size.height
    }

    struct Caption {
        let source: NSAttributedString
        let layout: LoomHostTextLayout?
        let linkValues: [String: Any]
        let paintingLayout: LoomHostTextLayout?

        init(source: NSAttributedString, layout: LoomHostTextLayout?, linkValues: [String: Any] = [:],
             paintingLayout: LoomHostTextLayout? = nil) {
            self.source = source
            self.layout = layout
            self.linkValues = linkValues
            self.paintingLayout = paintingLayout
        }
    }

    struct Text {
        let titleCaption: Caption
        let addressCaption: Caption
        let moreCaption: Caption

        var title: LoomHostTextLayout? { titleCaption.layout }
        var address: LoomHostTextLayout? { addressCaption.layout }
        var more: LoomHostTextLayout? { moreCaption.layout }
    }

    func renderedText(appearance: PeerInfoCardAppearance?) -> Text {
        guard let appearance else { return neutralText ?? shape(color: nil) }
        if let previous = coloredText, previous.0 == appearance { return previous.1 }
        let next = shape(color: appearance)
        coloredText = (appearance, next)
        return next
    }

    private func shape(color: PeerInfoCardAppearance?) -> Text {
        let textColor: NSColor = color == nil ? addressColor : .white
        let linkColor: NSColor = color == nil ? moreColor : .white
        let label = NSAttributedString.initialize(string: title, color: color?.label ?? titleColor, font: titleFont)
        let fullAddress = NSAttributedString.initialize(string: address, color: textColor, font: addressFont)
        var linkValues: [String: Any] = [:]
        let moreText = parseMarkdownIntoAttributedString(moreMarkup, attributes: MarkdownAttributes(
            body: MarkdownAttributeSet(font: addressFont, textColor: textColor),
            bold: MarkdownAttributeSet(font: .bold(.title), textColor: textColor),
            link: MarkdownAttributeSet(font: addressFont, textColor: linkColor),
            linkAttribute: { text in
                let key = "more:\(linkValues.count)"
                linkValues[key] = LinkHooks.shared.callbackLink(text, { _ in })
                return (NSAttributedString.Key.link.rawValue, key)
            }
        ))
        let moreLayout = TextSystem.shapeAttributedText(moreText, maxWidth: .greatestFiniteMagnitude, alignment: .naturalTrailing)
        let linkedMoreLayout = moreLayout.flatMap { layout -> LoomHostTextLayout? in
            var links: [(range: NSRange, target: String)] = []
            moreText.enumerateAttribute(.link, in: moreText.range) { value, range, _ in
                if let target = value as? String { links.append((range, target)) }
            }
            return LoomHostTextLayout(lines: layout.lines, origins: layout.origins, size: layout.size, lineHeight: layout.lineHeight,
                                      string: moreText, paletteIdentity: 0, supported: true, links: links)
        }
        let paintedMoreLayout = linkedMoreLayout.flatMap { layout -> LoomHostTextLayout? in
            let origins = zip(layout.lines, layout.origins).map { line, origin in
                let firstRun = (CTLineGetGlyphRuns(line) as! [CTRun]).first
                let paintsFromLeading = firstRun.map { CTRunGetStatus($0).contains(.rightToLeft) } ?? false
                return CGPoint(x: origin.x + (paintsFromLeading ? 0 : Self.moreLeadingInset), y: origin.y)
            }
            let size = CGSize(width: layout.size.width + Self.moreLeadingInset, height: layout.size.height)
            return LoomHostTextLayout(lines: layout.lines, origins: origins, size: size, lineHeight: layout.lineHeight,
                                      string: moreText, paletteIdentity: 0, supported: true, links: layout.links)
        }
        let originalMore = NSMutableAttributedString(attributedString: moreText)
        for link in linkedMoreLayout?.links ?? [] {
            if let value = linkValues[link.target] { originalMore.addAttribute(.link, value: value, range: link.range) }
        }
        return Text(
            titleCaption: .init(source: label, layout: TextSystem.shapeAttributedText(label, maxWidth: availableTextWidth, alignment: .leading, lineLimit: 1)),
            addressCaption: .init(source: fullAddress, layout: TextSystem.shapeAttributedText(fullAddress, maxWidth: availableTextWidth, alignment: .natural)),
            moreCaption: .init(source: NSAttributedString(attributedString: originalMore), layout: linkedMoreLayout,
                               linkValues: linkValues, paintingLayout: paintedMoreLayout)
        )
    }

    struct Geometry {
        let title: CGRect
        let address: CGRect
        let more: CGRect?
        let fade: CGRect
    }

    var geometry: Geometry {
        let text = neutralText
        let edges = viewType.innerInset
        let titleSize = text?.title?.size ?? .zero
        let title = CGRect(x: edges.left, y: (edges.top + edges.bottom - 4) / 2, width: titleSize.width, height: titleSize.height)
        let address = CGRect(x: edges.left, y: title.maxY + 4, width: text?.address?.size.width ?? 0, height: addressHeight)
        let bottom = height - edges.bottom + 3
        let moreSize = text?.more?.size ?? .zero
        let more = hasMore ? CGRect(x: blockWidth - edges.right - moreSize.width - Self.moreLeadingInset,
                                    y: bottom - moreSize.height, width: moreSize.width + Self.moreLeadingInset, height: moreSize.height) : nil
        let fade = CGRect(x: blockWidth - 100 - edges.right, y: bottom - 20, width: 120, height: 20)
        return Geometry(title: title, address: address, more: more, fade: fade)
    }

    var plainBackground: NSColor { rowBackground }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        .single([ContextMenuItem(L.text.copy, handler: { [weak self] in
            guard let self else { return }
            copyToClipboard(address)
        }, itemImage: MenuAnimation.menu_copy.value)])
    }
}

final class PeerInfoAddressOnlyControl: LoomNativeControl {
    private let addressView: PeerInfoAddressOnlyView
    private let current: () -> PeerInfoLoomRowsItem?
    private let index: Int

    var view: NSView { addressView }

    init(index: Int, document: Document, environment: LoomUIEnvironment, current: @escaping () -> PeerInfoLoomRowsItem?) {
        self.index = index
        self.current = current
        self.addressView = PeerInfoAddressOnlyView(document: document, context: environment.context)
        addressView.openMore = { [weak self] in
            guard let self, let mounted = addressView.row, let item = current(), item.addressOnlyRow(at: index) === mounted else { return }
            item.expandAddressOnlyRow(at: index)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let item = current(), let row = item.addressOnlyRow(at: index) else { return }
        addressView.update(row, appearance: item.appearance)
    }
}

final class PeerInfoAddressOnlyView: PeerInfoRowContainerView {
    private static let trackingOptions: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInActiveApp, .inVisibleRect]

    private let loom: LoomView
    private let moreLoom: LoomView
    private let registry: LoomHostText
    private let fade: MoreBackdrop
    private let moreFill: MoreBackdrop
    private var lastRender: (row: PeerInfoAddressOnlyRowItem, width: CGFloat, expanded: Bool, appearance: PeerInfoCardAppearance?)?
    private var rowGeometry: PeerInfoAddressOnlyRowItem.Geometry?
    private var moreCaption: PeerInfoAddressOnlyRowItem.Caption?
    private var links: [MoreLink] = []
    private var activeTracking: NSTrackingArea?
    private lazy var valueAX = AddressAX(owner: self, kind: .address)
    private lazy var moreAX = AddressAX(owner: self, kind: .more)
    private var pressedMore = false
    private var linkAX: [AddressAX] = []

    private(set) weak var row: PeerInfoAddressOnlyRowItem?
    var openMore: (() -> Void)?

    init(document: Document, context: LoomUIContext) {
        var context = context
        context.theme.colors["selection"] = presentation.colors.selectText.cgColor
        context.theme.hostTextContentFilter = nil
        #if DEBUG
        context.liveAppearance = nil
        #endif
        let registry = LoomHostText(limit: 3, keepsTextForRegistration: true)
        self.registry = registry
        let fade = MoreBackdrop(gradient: true)
        let moreFill = MoreBackdrop(gradient: false)
        self.fade = fade
        self.moreFill = moreFill
        loom = LoomView(document: document, context: context, frame: .zero, layers: { element in
            switch element.style.image {
            case "addressOnly/fade": return fade
            case "addressOnly/moreFill": return moreFill
            default: return nil
            }
        }, trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        moreLoom = LoomView(document: document, context: context, frame: .zero, trust: .app, startsSources: false,
                            rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: .zero)
        cornerRadius = PeerInfoCardAppearance.cardLayout.cornerRadius
        loom.autoresizingMask = [.width, .height]
        for view in [loom, moreLoom] {
            view.backgroundToken = "clear"
            view.preservesTextSelectionOnThemeChange = true
            view.pointerCursor = { _ in nil }
            addSubview(view)
        }
        moreLoom.isHidden = true
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ row: PeerInfoAddressOnlyRowItem, appearance: PeerInfoCardAppearance?) {
        if let previous = lastRender, previous.row === row, previous.width == row.blockWidth,
           previous.expanded == row.isExpanded, previous.appearance == appearance { return }
        let rebound = self.row !== row
        if self.row?.address != row.address { loom.clearTextSelection() }
        self.row = row
        lastRender = (row, row.blockWidth, row.isExpanded, appearance)
        let geometry = row.geometry
        let content = row.renderedText(appearance: appearance)
        rowGeometry = geometry
        let updatedMore = geometry.more == nil ? nil : content.moreCaption
        if moreCaption?.source.string != updatedMore?.source.string { moreLoom.clearTextSelection() }
        moreCaption = updatedMore
        links = moreCaption.flatMap(\.layout).map(Self.moreLinks) ?? []
        if rebound || links.count != linkAX.count {
            linkAX = links.indices.map { AddressAX(owner: self, kind: .link($0)) }
        }
        loom.nativeParagraphAttributedText = content.addressCaption.source
        moreLoom.nativeParagraphAttributedText = moreCaption?.source
        backgroundColor = appearance == nil ? row.plainBackground : .clear
        setMoreBackground((appearance?.fill ?? row.plainBackground).cgColor)
        if appearance == nil { loom.removeGradientSpace("addressProfileCard") }
        let title = register("title", caption: content.titleCaption, rect: geometry.title)
        let value = register("value", caption: content.addressCaption, rect: geometry.address)
        let more = geometry.more.map { register("more", caption: content.moreCaption, rect: $0) } ?? .null
        if let rect = geometry.more {
            moreLoom.frame = rect.insetBy(dx: -2, dy: -3)
            moreLoom.isHidden = false
            moreLoom.publish("addressMore", more)
        } else {
            moreLoom.isHidden = true
            moreLoom.publish("addressMore", .null)
            registry.unregister("more")
        }
        let separator: Value = row.viewType.position.border
            ? .string(PeerInfoLoomRowsItem.hex(appearance?.separator ?? theme.colors.border))
            : .null
        setCorners(row.viewType.position.corners)
        if loom.frame != bounds { loom.frame = bounds }
        loom.publish("addressOnly", .record([
            "title": title, "value": value, "more": more,
            "fadeX": .double(geometry.fade.minX), "fadeY": .double(geometry.fade.minY),
            "fadeWidth": .double(geometry.fade.width), "fadeHeight": .double(geometry.fade.height),
            "height": .double(row.height), "width": .double(row.blockWidth), "separator": separator,
            "colored": .bool(appearance != nil),
        ]))
        applyBacking()
    }

    func updateGradient(spaceY: CGFloat, color: @escaping (CGFloat) -> CGColor) {
        loom.setGradientSpace("addressProfileCard", offset: spaceY, color: color)
        if let y = rowGeometry?.more?.midY { setMoreBackground(color(spaceY + y)) }
    }

    private func setMoreBackground(_ color: CGColor) {
        fade.setColor(color)
        moreFill.setColor(color)
    }

    private func register(_ id: String, caption: PeerInfoAddressOnlyRowItem.Caption, rect: CGRect) -> Value {
        let spans: Value
        if let layout = caption.paintingLayout ?? caption.layout {
            let generation = registry.register(id, layout.withFixedColors())
            spans = LoomHostText.spans(id: id, generation: generation, text: caption.source.string)
        } else {
            registry.unregister(id)
            spans = .list([])
        }
        return .record([
            "spans": spans, "x": .double(rect.minX), "y": .double(rect.minY),
            "width": .double(rect.width), "height": .double(rect.height),
        ])
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyBacking()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyBacking()
    }

    override func layout() {
        super.layout()
        if let row { setCorners(row.viewType.position.corners) }
        if loom.frame != bounds { loom.frame = bounds }
        applyBacking()
    }

    private func applyBacking() {
        let views = moreLoom.isHidden ? [loom] : [loom, moreLoom]
        for view in views {
            if let window { view.adoptBacking(of: window) }
            if view.hasPendingUpdate { view.updateNow() }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let activeTracking { removeTrackingArea(activeTracking) }
        let area = NSTrackingArea(rect: .zero, options: Self.trackingOptions, owner: self, userInfo: nil)
        addTrackingArea(area)
        activeTracking = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHiddenOrHasHiddenAncestor, let geometry = rowGeometry else { return nil }
        let point = convert(point, from: superview)
        return geometry.address.contains(point) || geometry.more?.contains(point) == true ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            pressedMore = rowGeometry?.more?.contains(eventPoint(event)) == true
            if pressedMore {
                moreLoom.mouseDown(with: translatedMoreEvent(event))
            } else {
                loom.mouseDown(with: event)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        updateCursor(event)
        if pressedMore {
            moreLoom.mouseDragged(with: translatedMoreEvent(event))
        } else {
            loom.mouseDragged(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control) else { return }
        if pressedMore {
            pressedMore = false
            moreLoom.mouseUp(with: translatedMoreEvent(event))
            if event.clickCount == 1, moreLoom.selectedText == nil, moreLink(at: eventPoint(event)) != nil {
                openMore?()
            }
        } else {
            loom.mouseUp(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = eventPoint(event)
        if rowGeometry?.more?.contains(point) == true {
            let link = moreLink(at: point)
            if moreLoom.selectedText == nil {
                moreLoom.mouseUp(with: translatedMoreEvent(event, type: .leftMouseUp, clickCount: 2))
            }
            showMoreMenu(event, link: link)
        } else if rowGeometry?.address.contains(point) == true, loom.selectedText != nil {
            loom.rightMouseDown(with: event)
        } else {
            enclosingRow?.showContextMenu(event)
        }
    }

    private func translatedMoreEvent(_ event: NSEvent, type: NSEvent.EventType? = nil, clickCount: Int? = nil) -> NSEvent {
        let point = event.locationInWindow
        let offset = morePaintOffset(at: eventPoint(event))
        return NSEvent.mouseEvent(with: type ?? event.type, location: CGPoint(x: point.x + offset, y: point.y),
                                  modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: event.windowNumber,
                                  context: nil, eventNumber: event.eventNumber, clickCount: clickCount ?? event.clickCount, pressure: event.pressure) ?? event
    }

    private func morePaintOffset(at point: CGPoint) -> CGFloat {
        guard let more = rowGeometry?.more, let layout = moreCaption?.layout, let painted = moreCaption?.paintingLayout,
              let line = moreLine(at: CGPoint(x: point.x - more.minX, y: point.y - more.minY), in: layout) else { return 0 }
        return painted.origins[line].x - layout.origins[line].x
    }

    private func moreLine(at point: CGPoint, in layout: LoomHostTextLayout) -> Int? {
        if point.y == 0 { return layout.origins.indices.first }
        return layout.origins.indices.min {
            abs(point.y + 5 - layout.origins[$0].y) < abs(point.y + 5 - layout.origins[$1].y)
        }
    }

    private func showMoreMenu(_ event: NSEvent, link: MoreLink?) {
        let selectedText = moreLoom.selectedText
        let request = LoomTextMenu(event: event, text: selectedText ?? "",
                                   link: link?.target, attributedText: moreLoom.selectedAttributedText,
                                   linkValue: link.flatMap { moreCaption?.linkValues[$0.target] }, linkText: link?.text,
                                   selectionOnly: selectedText == nil && link == nil)
        let menu = ContextMenu()
        moreLoom.textMenuItems(request).forEach(menu.addItem)
        if request.selectionOnly, let window = window as? Window, let text = moreCaption?.source.string,
           let translate = LinkHooks.shared.globalLinkExecutor().translate?(text, window) {
            menu.addItem(translate)
        }
        AppMenu.show(menu: menu, event: event, for: self)
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }
    override func mouseEntered(with event: NSEvent) { updateCursor(event) }
    override func mouseMoved(with event: NSEvent) { updateCursor(event) }
    override func mouseExited(with event: NSEvent) { updateCursor(event) }

    private func updateCursor(_ event: NSEvent) {
        let point = eventPoint(event)
        guard visibleRect.contains(point), !isHiddenOrHasHiddenAncestor else { NSCursor.arrow.set(); return }
        if moreLink(at: point) != nil {
            NSCursor.pointingHand.set()
        } else if rowGeometry?.address.contains(point) == true || rowGeometry?.more?.contains(point) == true {
            NSCursor.iBeam.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func eventPoint(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    private var enclosingRow: HostedRowView? {
        var view = superview
        while let candidate = view {
            if let row = candidate as? HostedRowView { return row }
            view = candidate.superview
        }
        return nil
    }

    override func isAccessibilityElement() -> Bool { false }

    override func accessibilityIsIgnored() -> Bool { true }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, window != nil, !isHiddenOrHasHiddenAncestor, row != nil else { return [] }
        return rowGeometry?.more == nil ? [valueAX] : [valueAX, moreAX]
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        let children = accessibilityChildren() as? [AddressAX] ?? []
        for child in children.reversed() where child.accessibilityFrame().contains(point) {
            return child.accessibilityHitTest(point) ?? child
        }
        return accessibilityParent()
    }

    private func moreLink(at point: CGPoint) -> MoreLink? {
        guard let more = rowGeometry?.more, more.contains(point), let layout = moreCaption?.layout else { return nil }
        let local = CGPoint(x: point.x - more.minX, y: point.y - more.minY)
        guard let index = moreLine(at: local, in: layout) else { return nil }
        let line = layout.lines[index]
        let offset = CGPoint(x: local.x - layout.origins[index].x, y: local.y)
        guard offset.x >= 0, offset.x < CTLineGetTypographicBounds(line, nil, nil, nil) else { return nil }
        let position = min(max(0, CTLineGetStringIndexForPosition(line, offset)), layout.string.length - 1)
        return links.first { NSLocationInRange(position, $0.range) }
    }

    private struct MoreLink {
        let target: String
        let text: String
        let range: NSRange
        let frame: CGRect
    }

    private static func moreLinks(_ layout: LoomHostTextLayout) -> [MoreLink] {
        layout.links.compactMap { link in
            var bounds: CGRect?
            for (line, origin) in zip(layout.lines, layout.origins) {
                let range = CTLineGetStringRange(line)
                let covered = NSIntersectionRange(link.range, NSRange(location: range.location, length: range.length))
                guard covered.length > 0 else { continue }
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                _ = CTLineGetTypographicBounds(line, nil, &descent, &leading)
                let start = CTLineGetOffsetForStringIndex(line, covered.location, nil)
                let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(covered), nil)
                let rect = CGRect(x: origin.x + min(start, end), y: origin.y - layout.lineHeight + 2,
                                  width: abs(end - start), height: layout.lineHeight + ceil(descent - leading))
                bounds = bounds.map { $0.union(rect) } ?? rect
            }
            return bounds.map { MoreLink(target: link.target, text: layout.string.substring(with: link.range), range: link.range, frame: $0) }
        }
    }

    private final class AddressAX: NSAccessibilityElement {
        enum Kind {
            case address, more, link(Int)
        }

        private weak var owner: PeerInfoAddressOnlyView?
        private let kind: Kind
        private weak var linkedRow: PeerInfoAddressOnlyRowItem?

        init(owner: PeerInfoAddressOnlyView, kind: Kind) {
            self.owner = owner
            self.kind = kind
            if case .link = kind {
                self.linkedRow = owner.row
            } else {
                self.linkedRow = nil
            }
            super.init()
        }

        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? {
            switch kind {
            case .address: return .button
            case .more: return .staticText
            case .link: return .link
            }
        }

        override func accessibilityLabel() -> String? {
            switch kind {
            case .address: return owner?.row?.title
            case .more: return nil
            case let .link(index):
                return link(in: index).map { TGUIKitAccessibility.trimmingTrailingChevron($0.text) }
            }
        }

        override func accessibilityValue() -> Any? {
            switch kind {
            case .address:
                guard let value = owner?.row?.address, !value.isEmpty else { return nil }
                return value
            case .more:
                return owner?.moreCaption.map { TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText($0.source)) }
            case .link:
                return nil
            }
        }

        override func accessibilityChildren() -> [Any]? {
            guard case .more = kind, let owner, owner.moreCaption != nil else { return [] }
            return owner.linkAX
        }

        override func accessibilityParent() -> Any? {
            if case .link = kind { return owner?.moreAX }
            guard let owner else { return nil }
            return owner.enclosingRow?.accessibilityParentForContent ?? owner.accessibilityParent()
        }

        override func accessibilityFrame() -> NSRect {
            guard let owner, owner.window != nil, let geometry = owner.rowGeometry else { return .zero }
            let rect: CGRect?
            switch kind {
            case .address: rect = geometry.address
            case .more: rect = geometry.more
            case let .link(index):
                rect = geometry.more.flatMap { more in self.link(in: index)?.frame.offsetBy(dx: more.minX, dy: more.minY) }
            }
            return rect.map { NSAccessibility.screenRect(fromView: owner, rect: $0) } ?? .zero
        }

        override func accessibilityPerformPress() -> Bool {
            guard let owner, owner.window != nil, owner.row != nil else { return false }
            switch kind {
            case .address: return true
            case .more: return owner.moreCaption != nil
            case let .link(index):
                guard link(in: index) != nil else { return false }
                owner.openMore?()
                return true
            }
        }

        private func link(in index: Int) -> MoreLink? {
            guard let owner, linkedRow === owner.row, owner.links.indices.contains(index), owner.linkAX[index] === self else { return nil }
            return owner.links[index]
        }
    }

    private final class MoreBackdrop: LoomHostedLayer {
        let layer: CALayer
        private var color: CGColor?

        init(gradient: Bool) {
            if gradient {
                let layer = CAGradientLayer()
                layer.locations = [0, 0.7, 1]
                layer.startPoint = CGPoint(x: 0, y: 1)
                layer.endPoint = CGPoint(x: 1, y: 1)
                self.layer = layer
            } else {
                self.layer = CALayer()
            }
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}

        func setColor(_ color: CGColor) {
            guard self.color != color else { return }
            self.color = color
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let gradient = layer as? CAGradientLayer {
                gradient.colors = [color.copy(alpha: 0) ?? color, color, color]
            } else {
                layer.backgroundColor = color
            }
            CATransaction.commit()
        }
    }
}
