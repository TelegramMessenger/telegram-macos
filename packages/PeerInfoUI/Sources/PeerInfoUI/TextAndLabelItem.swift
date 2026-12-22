import ChatCore
import OnDeviceSpeech
import Cocoa
import LoomAppKit; import ColorEquality
import InputView
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import ChatModeTypes
import LoomCore
import LoomUI
import InputTextView

class TextAndLabelItem: PeerInfoRowItem {
    let label: String
    let labelColor: NSColor
    private let rowText: PeerInfoRowText
    private let profileShowsCopyButton: Bool
    private var profileAppearance: PeerInfoCardAppearance?

    var showsCopyButton: Bool {
        return gift != nil || (profileShowsCopyButton && _copyToClipboard != nil)
    }
    let profileStyle: Bool

    let usesBirthdayTextSystem: Bool
    private let detectsLinks: Bool
    private let linkInteractions: TextViewInteractions
    private let wholeWordCopyText: String?
    var selectsWholeText: Bool { usesBirthdayTextSystem || !detectsLinks }
    let isTextSelectable:Bool
    let canCopy: Bool
    var expanded = false
    let descriptionText: String?
    let copyMenuText: String
    let _copyToClipboard:(()->Void)?
    let gift: (()->Void)?
    let qrCode: ((LoomPresentationHost)->Void)?
    let launchApp: (()->Void)?
    let launchAppTitle: String?
    let canTranslate: Bool
    let context: (any AccountContextProtocol)?
    private let added_contextItems: [ContextMenuItem]
    init(_ initialSize:NSSize, stableId:AnyHashable, label:String, copyMenuText: String, labelColor: NSColor = theme.colors.accent, textColor: NSColor = theme.colors.text, text:String, context: (any AccountContextProtocol)?, viewType: PeerInfoViewType = .legacy, profileStyle: Bool = false, profileShowsCopyButton: Bool = true, detectLinks:Bool = false, onlyInApp: Bool = false, isTextSelectable:Bool = true, callback:@escaping ()->Void = {}, openInfo:((PeerId, Bool, MessageId?, ChatInitialAction?)->Void)? = nil, hashtag:((String)->Void)? = nil, selectFullWord: Bool = false, canCopy: Bool = true, _copyToClipboard:(()->Void)? = nil, textFont: NSFont = .normal(.title), linkInteractions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor(), contextItems:[ContextMenuItem] = [], gift: (()->Void)? = nil, launchApp:(()->Void)? = nil, launchAppTitle: String? = nil, canTranslate: Bool = false, description: String? = nil, entities: [MessageTextEntity] = [], qrCode: ((LoomPresentationHost)->Void)? = nil, usesBirthdayTextSystem: Bool = false) {
        self.usesBirthdayTextSystem = usesBirthdayTextSystem
        self.detectsLinks = detectLinks
        self.linkInteractions = linkInteractions
        self.wholeWordCopyText = selectFullWord ? text : nil
        self.profileStyle = profileStyle
        self.profileShowsCopyButton = profileShowsCopyButton
        self.qrCode = qrCode
        self.launchApp = launchApp
        self.launchAppTitle = launchAppTitle
        self.added_contextItems = contextItems
        self.isTextSelectable = isTextSelectable
        self.copyMenuText = copyMenuText
        self.canTranslate = canTranslate
        self.context = context
        self.gift = gift
        let profileLabelColor = labelColor == theme.colors.accent || labelColor == theme.colors.text ? theme.colors.grayText : labelColor
        self.label = label
        self.labelColor = profileStyle ? profileLabelColor : labelColor
        if !entities.isEmpty, let context, let openInfo {
            self.rowText = PeerInfoRowText(entities, text, context, fontSize: 13, openInfo: openInfo)
        } else {
            let text = text.trimmed.fullTrimmed
            var links: [(range: NSRange, value: Any)] = []
            if detectLinks, let context {
                links = ChatHistoryLink.linkValues(in: text, type: [.Url, .Hashtag, .Mention], onlyInApp: onlyInApp, context: context, openInfo: openInfo, hashtag: hashtag, applyProxy: { settings in
                    ChatNavigationHooks.shared.applyExternalProxy(settings, context.sharedContext.accountManager)
                })
            }
            self.rowText = PeerInfoRowText(plain: text, font: textFont, color: textColor, links: links, linkColor: theme.colors.link)
        }
        self.canCopy = canCopy
        if canCopy {
            self._copyToClipboard = _copyToClipboard
        } else {
            self._copyToClipboard = nil
        }
        
        self.descriptionText = description
        super.init(initialSize,stableId: stableId, type: .none, viewType: viewType, action: callback)
    }

    override var blockWidth: CGFloat {
        return profileStyle ? PeerInfoCardAppearance.cardWidth(for: width) : super.blockWidth
    }

    var displayedValue: PeerInfoRowText {
        profileAppearance.map { _ in rowText.recolored(.white) } ?? rowText
    }

    func openLink(_ value: Any) {
        linkInteractions.processURL(value)
    }

    func copyCode(_ index: Int, from control: NSView?) {
        let blocks = PeerInfoLoomRowsItem.codeBlocks(rowText.segments)
        guard blocks.indices.contains(index), let window = control?.window as? Window else { return }
        let code = (rowText.string as NSString).substring(with: blocks[index].range)
        if let write = linkInteractions.copyToClipboard {
            write(code)
        } else {
            Platform.current.pasteboard.copy(code)
        }
        LoomAppUI.toast(L.share.linkCopied, for: window)
    }

    func copySelection(_ range: NSRange, matching text: String) -> Bool {
        if let wholeWordCopyText {
            Platform.current.pasteboard.copy(wholeWordCopyText)
            return true
        }
        if linkInteractions.copy?() == true { return true }
        let source = rowText.string as NSString
        guard range.location >= 0, range.length > 0, range.location <= source.length - range.length,
              source.substring(with: range) == text, let copy = rowText.selection(range) else { return false }
        copyToClipboard(copy.state)
        return true
    }

    func openSelectionMenu(_ request: LoomTextMenu, in view: LoomView) -> Bool {
        guard request.link == nil, let range = view.selectedTextRange, view.selectedText == request.text else { return false }
        let translation = (view.window as? Window).flatMap { linkInteractions.translate?(request.text, $0) }
        view.showMenu(LoomMenuHost.copyItems(linkTitle: nil, resolved: false, translation: translation) {
            if !self.copySelection(range, matching: request.text) { Platform.current.pasteboard.copy(request.text) }
        })
        return true
    }

    func updateProfileText(_ appearance: PeerInfoCardAppearance?) {
        profileAppearance = appearance
    }

    var isProfileLaunchButtonOnly: Bool {
        profileStyle && launchApp != nil && label.isEmpty && rowText.isEmpty
    }

    override var accessibilityLabel: String? {
        isProfileLaunchButtonOnly ? (launchAppTitle ?? L.botInfo.openApp) : super.accessibilityLabel
    }

    override var accessibilityRole: NSAccessibility.Role? {
        isProfileLaunchButtonOnly ? .button : super.accessibilityRole
    }

    override var accessibilityIncludesChildren: Bool {
        !isProfileLaunchButtonOnly && super.accessibilityIncludesChildren
    }

    override func accessibilityPerformPress() -> Bool {
        guard isProfileLaunchButtonOnly else { return super.accessibilityPerformPress() }
        launchApp?()
        return true
    }

    override var height: CGFloat {
        documentHeight
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard canCopy else { return .single([]) }
        let text = displayedValue.string
        let translationContext = canTranslate ? context : nil
        let fromLanguage = translationContext == nil ? nil : Translate.detectLanguage(for: text)
        let excluded = translationContext?.sharedContext.baseSettings.doNotTranslate ?? []
        let actions = PeerInfoRowPolicy.resolve("textMenu", [
            "canCopy": .bool(canCopy), "canTranslate": .bool(translationContext != nil),
            "copyTitle": .string(copyMenuText), "language": fromLanguage.map { .string(Translate.canonicalLanguageCode($0)) } ?? .null,
            "target": .string(Translate.canonicalLanguageCode(appAppearance.languageCode)), "excluded": .list(excluded.map { .string(Translate.canonicalLanguageCode($0)) }),
        ])
        let items = LoomMenuHost.items(actions) { [weak self] id in
            switch id.asString {
            case "copy":
                guard let self else { return }
                if let copy = self._copyToClipboard {
                    copy()
                } else {
                    let text = self.rowText.string
                    if let copy = self.rowText.selection(NSRange(location: 0, length: text.utf16.count)) {
                        copyToClipboard(copy.state)
                    } else {
                        Platform.current.pasteboard.copy(text)
                    }
                    if let window = self.scrollHost?.window as? Window {
                        LoomAppUI.toast(L.share.linkCopied, for: window)
                    }
                }
            case "translate":
                guard let translationContext else { return }
                AppActions.perform(.peerInfoShowTranslateModal, translationContext, (fromLanguage, appAppearance.languageCode, text))
            default:
                break
            }
        }
        return .single(items + added_contextItems)
    }
}
