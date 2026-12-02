import Cocoa
import CoreText
import TGUIKit
import TelegramCore
import Translate
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import LocalAnimations
import Localization
import ChatUI
import ChatModeTypes
import InlineStickerLayer
import ColorPalette
import LoomUI
import InputTextView

private let launchAppButtonHeight: CGFloat = 40
private let launchAppButtonInset: CGFloat = 10

class TextAndLabelItem: PeerInfoRowItem {
    typealias CodeHeader = (frame: CGRect, text: String)


    
    let label: NSAttributedString
    private let valueText: NSAttributedString
    private let profileShowsCopyButton: Bool
    private var profileAppearance: PeerInfoCardAppearance?

    var showsCopyButton: Bool {
        return gift != nil || (profileShowsCopyButton && _copyToClipboard != nil)
    }
    let profileStyle: Bool

    var accessibilityFieldName: String {
        return label.string.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    let usesBirthdayTextSystem: Bool
    private let detectsLinks: Bool
    private let linkInteractions: TextViewInteractions
    private let wholeWordCopyText: String?
    private(set) var labelLayout: LoomHostTextLayout?
    private(set) var valueLayout: LoomHostTextLayout?
    private(set) var valueLayoutSource = NSAttributedString(string: "")
    private(set) var visibleValueText = NSAttributedString(string: "")
    private(set) var valueLinks: [Any] = []
    private(set) var codeHeaders: [CodeHeader] = []
    private(set) var moreLayout: LoomHostTextLayout?
    private(set) var moreLayoutSource = NSAttributedString(string: "")
    private(set) var moreLeadingInset: CGFloat = 10
    private(set) var descriptionLayout: LoomHostTextLayout?
    private(set) var measuredLabelHeight: CGFloat = 0
    var selectsWholeText: Bool { usesBirthdayTextSystem || !detectsLinks }
    let isTextSelectable:Bool
    let callback:()->Void
    let canCopy: Bool
    
    
    var hasMore: Bool? = true {
        didSet {
            if hasMore == nil {
                _ = makeSize(width, oldWidth: 0)
                
                if let table = self.scrollHost {
                    table.enumerateItems { item -> Bool in
                        item.scrollHost?.peerInfoReload(row: item.index, animated: true)
                        return true
                    }
                }

            }
        }
    }
    
    private let moreText: NSAttributedString
    private let descriptionText: NSAttributedString?
    let copyMenuText: String
    let _copyToClipboard:(()->Void)?
    let accentColor: NSColor
    let hideText: Bool?
    let toggleHide:(()->Void)?
    let _borderColor: NSColor
    let gift: (()->Void)?
    let qrCode: ((Control)->Void)?
    let launchApp: (()->Void)?
    let launchAppTitle: String?
    let canTranslate: Bool
    let context: (any AccountContextProtocol)?
    private let added_contextItems: [ContextMenuItem]
    public init(_ initialSize:NSSize, stableId:AnyHashable, label:String, copyMenuText: String, labelColor: NSColor = theme.colors.accent, textColor: NSColor = theme.colors.text, backgroundColor: NSColor = theme.colors.background, text:String, context: (any AccountContextProtocol)?, viewType: PeerInfoViewType = .legacy, profileStyle: Bool = false, profileShowsCopyButton: Bool = true, detectLinks:Bool = false, onlyInApp: Bool = false, isTextSelectable:Bool = true, callback:@escaping ()->Void = {}, openInfo:((PeerId, Bool, MessageId?, ChatInitialAction?)->Void)? = nil, hashtag:((String)->Void)? = nil, selectFullWord: Bool = false, canCopy: Bool = true, _copyToClipboard:(()->Void)? = nil, textFont: NSFont = .normal(.title), hideText: Bool? = nil, toggleHide: (()->Void)? = nil, accentColor: NSColor = theme.colors.accent, borderColor: NSColor = theme.colors.border, linkInteractions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor(), contextItems:[ContextMenuItem] = [], gift: (()->Void)? = nil, launchApp:(()->Void)? = nil, launchAppTitle: String? = nil, canTranslate: Bool = false, description: String? = nil, entities: [MessageTextEntity] = [], qrCode: ((Control)->Void)? = nil, usesBirthdayTextSystem: Bool = false) {
        self.usesBirthdayTextSystem = usesBirthdayTextSystem
        self.detectsLinks = detectLinks
        self.linkInteractions = linkInteractions
        self.wholeWordCopyText = selectFullWord ? text : nil
        self.profileStyle = profileStyle
        self.profileShowsCopyButton = profileShowsCopyButton
        self.callback = callback
        self.qrCode = qrCode
        self.launchApp = launchApp
        self.launchAppTitle = launchAppTitle
        self.accentColor = accentColor
        self.hideText = hideText
        self.added_contextItems = contextItems
        self.toggleHide = toggleHide
        self.isTextSelectable = isTextSelectable
        self.copyMenuText = copyMenuText
        self._borderColor = borderColor
        self.canTranslate = canTranslate
        self.context = context
        self.gift = gift
        let profileLabelColor = labelColor == theme.colors.accent || labelColor == theme.colors.text ? theme.colors.grayText : labelColor
        self.label = NSAttributedString.initialize(string: profileStyle ? label.localizedLowercase : label, color: profileStyle ? profileLabelColor : labelColor, font: .normal(.text))
        var attr = NSMutableAttributedString()
        if !entities.isEmpty, let context, let openInfo {
            attr = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: nil, context: context, fontSize: 13, openInfo: openInfo, isDark: theme.colors.isDark, bubbled: false).mutableCopy() as! NSMutableAttributedString
            InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: entities, isPremium: context.isPremium)
        } else {
            var text = text.trimmed.fullTrimmed
            text = hideText == true ? Array(repeating: "*", count: text.count / 2).joined() : text
            _ = attr.append(string: text, color: textColor, font: textFont)
            if detectLinks, let context = context {
                ChatHistoryLink.detectLinks(attr, type: [.Links, .Hashtags, .Mentions, .Ton], onlyInApp: onlyInApp, context: context, color: theme.colors.link, openInfo: openInfo, hashtag: hashtag, applyProxy: { settings in
                    AppActions.perform(.peerInfoApplyExternalProxy, context, settings)
                })
            }
        }
        self.canCopy = canCopy
        if canCopy {
            self._copyToClipboard = _copyToClipboard
        } else {
            self._copyToClipboard = nil
        }
        
        if let description {
            self.descriptionText = .initialize(string: description, color: theme.colors.grayText, font: .normal(.short))
        } else {
            self.descriptionText = nil
        }
        
        self.valueText = NSAttributedString(attributedString: attr)
        var showFull:(()->Void)? = nil
        
        let moreAttr = parseMarkdownIntoAttributedString(L.peerInfo.showMoreText, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.title), textColor: textColor), bold: MarkdownAttributeSet(font: .bold(.title), textColor: textColor), link: MarkdownAttributeSet(font: .normal(.title), textColor: theme.colors.link), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink(contents, { _ in
                showFull?()
            }))
        }))
        self.moreText = moreAttr
        super.init(initialSize,stableId: stableId, type: .none, viewType: viewType, action: callback, backgroundColor: backgroundColor)

        showFull = { [weak self] in
            self?.hasMore = nil
        }
    }
    
    public override var borderColor: NSColor {
        return _borderColor
    }
    
    var textWidth:CGFloat {
        switch viewType {
        case .legacy:
            return width - inset.left - inset.right - (showsCopyButton ? 30 : 0) - (qrCode != nil ? 30 : 0)
        case let .modern(_, inner):
            return blockWidth - inner.left - inner.right - (showsCopyButton ? 30 : 0) - (qrCode != nil ? 30 : 0)
        }
    }

    public override var blockWidth: CGFloat {
        return profileStyle ? PeerInfoCardAppearance.cardWidth(for: width) : super.blockWidth
    }

    private var profileValueText: NSAttributedString {
        profileAppearance.map { $0.colorize(valueText, with: .white) } ?? valueText
    }

    var displayedLabelText: NSAttributedString {
        profileAppearance.map { $0.colorize(label, with: $0.label) } ?? label
    }

    var displayedValueText: NSAttributedString { profileValueText }
    var measuredValueSize: CGSize { valueLayout?.size ?? .zero }
    var displayedMoreText: NSAttributedString { profileAppearance.map { $0.colorize(moreText, with: .white) } ?? moreText }
    var displayedDescriptionText: NSAttributedString? {
        descriptionText.map { text in profileAppearance.map { $0.colorize(text, with: $0.label) } ?? text }
    }

    func openLink(_ value: Any) {
        linkInteractions.processURL(value)
    }

    func copySelection(_ text: NSAttributedString) -> Bool {
        if let wholeWordCopyText {
            copyToClipboard(wholeWordCopyText)
            return true
        }
        return linkInteractions.copy?() == true || linkInteractions.copyAttributedString(text)
    }

    func copyCode(_ index: Int, from control: NSView?) {
        guard canCopy else { return }
        Self.copyCode(index, headers: codeHeaders, write: linkInteractions.copyToClipboard, from: control)
    }

    static func copyCode(_ index: Int, headers: [CodeHeader], write: ((String) -> Void)?, from control: NSView?) {
        guard headers.indices.contains(index), let window = control?.window as? Window else { return }
        write?(headers[index].text)
        showModalText(for: window, text: L.share.linkCopied)
    }

    func updateProfileText(_ appearance: PeerInfoCardAppearance?) {
        guard profileAppearance != appearance else { return }
        profileAppearance = appearance
        _ = makeSize(width, oldWidth: width)
    }

    var isProfileLaunchButtonOnly: Bool {
        profileStyle && launchApp != nil && label.length == 0 && valueText.length == 0
    }

    public override var accessibilityLabel: String? {
        isProfileLaunchButtonOnly ? (launchAppTitle ?? L.botInfo.openApp) : super.accessibilityLabel
    }

    public override var accessibilityRole: NSAccessibility.Role? {
        isProfileLaunchButtonOnly ? .button : super.accessibilityRole
    }

    public override var accessibilityIncludesChildren: Bool {
        !isProfileLaunchButtonOnly && super.accessibilityIncludesChildren
    }

    public override func accessibilityPerformPress() -> Bool {
        guard isProfileLaunchButtonOnly else { return super.accessibilityPerformPress() }
        launchApp?()
        return true
    }

    public override var height: CGFloat {
        if isProfileLaunchButtonOnly {
            return launchAppButtonHeight + launchAppButtonInset * 2
        }
        var height: CGFloat = 0
        switch viewType {
        case .legacy:
            height = labelsHeight + 20
        case let .modern(_, insets):
            height = labelsHeight + insets.top + insets.bottom - 4
        }
        
        if launchApp != nil {
            height += launchAppButtonHeight + launchAppButtonInset
        }
        return height
    }
    
    var labelsHeight:CGFloat {
        measuredValueSize.height + measuredLabelHeight + 4
    }
    
    var textY:CGFloat {
        return labelY + measuredLabelHeight + 4
    }
    
    var labelY:CGFloat {
        if let _ = launchApp {
            return 8
        } else {
            return (height - labelsHeight) / 2.0
        }
    }
    
    public override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        if !canCopy {
            return .single([])
        } else {
            
            var items: [ContextMenuItem] = []
            
            
            items.append(ContextMenuItem(self.copyMenuText, handler: { [weak self] in
                if let strongSelf = self {
                    if let _copyToClipboard = strongSelf._copyToClipboard {
                        _copyToClipboard()
                    } else {
                        copyToClipboard(strongSelf.displayedValueText.string)
                        if let window = strongSelf.scrollHost?.peerInfoHostView.window as? Window {
                            showModalText(for: window, text: L.share.linkCopied)

                        }
                    }
                }
            }, itemImage: MenuAnimation.menu_copy.value))
            
            let text = displayedValueText.string
            
            if canTranslate, let context = context {
                let fromLang = Translate.detectLanguage(for: text)
                let toLang = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode])
                
                if fromLang == nil || !toLang.contains(fromLang!) {
                    items.append(ContextMenuItem.init(L.peerInfo.translate, handler: {
                        AppActions.perform(.peerInfoShowTranslateModal, context, (fromLang, appAppearance.languageCode, text))
                    }, itemImage: MenuAnimation.menu_translate.value))
                }
            }
            
            items.append(contentsOf: added_contextItems)
            
            return .single(items)
        }
       
    }
//
    public override func makeSize(_ width: CGFloat, oldWidth:CGFloat) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let label = displayedLabelText
        let value = profileValueText
        let source = NSMutableAttributedString(attributedString: value)
        value.enumerateAttribute(TextInputAttributes.formattedDate, in: value.range) { value, range, _ in
            if let value { source.addAttribute(.link, value: value, range: range) }
        }
        let content = LoomCaptionContent(source)
        let shape = content.measure(width: textWidth, lineLimit: nil)
        if hasMore != nil { hasMore = shape.lines.count > 3 }
        labelLayout = TextSystem.shapeAttributedText(label, maxWidth: textWidth, alignment: .leading, lineLimit: 1)
        measuredLabelHeight = labelLayout?.size.height ?? TextSystem.singleLineHeight(for: .normal(.text))
        let measured = Self.makeValueLayout(content, shape: shape, collapsed: hasMore == true)
        valueLayout = measured.layout
        codeHeaders = measured.codeHeaders
        valueLayoutSource = content.shaped
        valueLinks = content.links.map(\.value)
        visibleValueText = value
        if hasMore == true {
            let valueString = value.string as NSString
            var end = min(value.length, NSMaxRange(shape.lines[2].range))
            while end > 0, CharacterSet.newlines.contains(UnicodeScalar(valueString.character(at: end - 1)) ?? " ") {
                end -= 1
            }
            visibleValueText = value.attributedSubstring(from: NSRange(location: 0, length: end))
            moreLayoutSource = LoomCaptionContent(displayedMoreText).shaped
            moreLayout = TextSystem.shapeAttributedText(moreLayoutSource, maxWidth: .greatestFiniteMagnitude, alignment: .naturalTrailing)
            let firstRun = moreLayout?.lines.first.flatMap { (CTLineGetGlyphRuns($0) as! [CTRun]).first }
            moreLeadingInset = firstRun.map { CTRunGetStatus($0).contains(.rightToLeft) } == true ? 0 : 10
        } else {
            moreLayout = nil
        }
        descriptionLayout = displayedDescriptionText.flatMap {
            TextSystem.shapeAttributedText($0, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)
        }
        return result
    }

    static func makeValueLayout(_ content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape,
                                collapsed: Bool, usesNativeSpoilerBounds: Bool = false) -> (layout: LoomHostTextLayout?, codeHeaders: [CodeHeader]) {
        let caption = LoomCaptionSurface.Presentation()
        caption.spoilersVisible = true
        let surface = LoomCaptionSurface(content: content, shape: shape, presentation: caption,
                                         usesNativeBlockArtwork: true, includesLinks: true)
        guard let hosted = surface.hosted else { return (nil, []) }
        let count = collapsed ? 3 : hosted.lines.count
        let height = collapsed ? shape.lines[count - 1].frame.minY + 2 : hosted.size.height
        let size = CGSize(width: hosted.size.width, height: height)
        let bounds = CGRect(origin: .zero, size: size)
        let spoilerBounds = usesNativeSpoilerBounds
            ? CGRect(x: 0, y: 0, width: size.width + 4, height: size.height + 6)
            : bounds
        let headers: [CodeHeader] = surface.codeHeaders.compactMap { header in
            let frame = header.rect.intersection(bounds)
            guard !frame.isEmpty else { return nil }
            return (frame, content.codeText(from: header.firstLine))
        }
        let spoilerRanges = shape.lines.flatMap { line in
            content.spoilers.compactMap { $0.intersection(line.range) }
        }
        let spoilers = zip(spoilerRanges, surface.spoilerRects).compactMap { range, rect -> (range: NSRange, rect: CGRect)? in
            let frame = usesNativeSpoilerBounds ? rect : rect.intersection(bounds)
            return frame.isEmpty ? nil : (range, frame)
        }
        let layout = LoomHostTextLayout(lines: Array(hosted.lines.prefix(count)), origins: Array(hosted.origins.prefix(count)),
            size: size, lineHeight: hosted.lineHeight, string: content.shaped, paletteIdentity: 0, supported: true,
            links: hosted.links, fills: hosted.fills.filter { $0.rect.minY < height },
            spoilers: spoilers, decoration: hosted.decoration, spoilerMaskBounds: spoilerBounds)
        let emojis: [(range: NSRange, id: String, rect: CGRect)] = content.marks.compactMap { mark in
            guard let id = InlineStickerItem.loomEmojiId(mark.value),
                  let rect = layout?.embeddedRect(for: mark.range), rect.width > 10 else { return nil }
            return (mark.range, id, rect)
        }
        guard let layout, !emojis.isEmpty else { return (layout, headers) }
        let marked = LoomHostTextLayout(lines: layout.lines, origins: layout.origins, size: layout.size, lineHeight: layout.lineHeight,
                                        string: content.shaped, paletteIdentity: 0, supported: true, links: layout.links,
                                        fills: layout.fills, spoilers: spoilers, emojis: emojis,
                                        decoration: layout.decoration, spoilerMaskBounds: spoilerBounds)
        return (marked, headers)
    }
}
