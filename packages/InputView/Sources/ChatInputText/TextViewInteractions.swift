import PlatformServices
import Foundation
import LoomSignalBridge
import LoomUI
import SwiftSignalKit

public enum LinkType {
    case plain
    case email
    case username
    case hashtag
    case command
    case stickerPack
    case emojiPack
    case inviteLink
    case code
}

public final class TextViewInteractions: LinkExecutor {
    public var processURL:(Any)->Void // link, isPresent
    public var copy:(()->Bool)?
    public var menuItems:((LinkType?)->Signal<[ContextMenuItem], NoError>)?
    public var isDomainLink:(Any, String?)->Bool
    public var makeLinkType:((Any, String))->LinkType
    public var localizeLinkCopy:(LinkType)-> String
    public var resolveLink:(Any)->String?
    public var copyAttributedString:(NSAttributedString)->Bool
    public var copyValue: (ChatTextValue, NSRange) -> Bool = { _, _ in false }
    public var copyToClipboard:((String)->Void)?
    public var topWindow:(()->Signal<PlatformWindow?, NoError>)? = nil
    public var translate:((String, PlatformWindow)->ContextMenuItem?)? = nil
    public var translation:((String, PlatformWindow)->(()->Void)?)? = nil
    public var longHoverOnLink: ((Any, PlatformHost)->Disposable?)?
    public init(processURL:@escaping (Any)->Void = {_ in}, copy:(()-> Bool)? = nil, menuItems:((LinkType?)->Signal<[ContextMenuItem], NoError>)? = nil, isDomainLink:@escaping(Any, String?)->Bool = {_, _ in return true}, makeLinkType:@escaping((Any, String)) -> LinkType = {_ in return .plain}, localizeLinkCopy:@escaping(LinkType)-> String = {_ in return localizedString("Text.Copy")}, resolveLink: @escaping(Any)->String? = { _ in return nil }, copyAttributedString: @escaping(NSAttributedString)->Bool = { _ in return false}, copyToClipboard: ((String)->Void)? = nil, topWindow:(()->Signal<PlatformWindow?, NoError>)? = nil, translate:((String, PlatformWindow)->ContextMenuItem?)? = nil, translation:((String, PlatformWindow)->(()->Void)?)? = nil, longHoverOnLink: ((Any, PlatformHost)->Disposable?)? = nil) {
        self.processURL = processURL
        self.copy = copy
        self.menuItems = menuItems
        self.isDomainLink = isDomainLink
        self.makeLinkType = makeLinkType
        self.localizeLinkCopy = localizeLinkCopy
        self.resolveLink = resolveLink
        self.copyAttributedString = copyAttributedString
        self.copyToClipboard = copyToClipboard
        self.longHoverOnLink = longHoverOnLink
        self.topWindow = topWindow
        self.translate = translate
        self.translation = translation
    }
    public convenience init() { self.init(copy: nil) }
    public func copyTitle(of link: Any, text: String) -> String { localizeLinkCopy(makeLinkType((link, text))) }
}
