import PlatformServices
import Foundation
import LoomSignalBridge
import LoomUI
import SwiftSignalKit

public enum LinkType: String {
    case plain = "Link"
    case email = "Email"
    case username = "Username"
    case hashtag = "Hashtag"
    case command = "Command"
    case stickerPack = "StickerPack"
    case emojiPack = "EmojiPack"
    case inviteLink = "InviteLink"
    case code = "Code", phone = "PhoneNumber", card = "CardNumber", address = "Address", name = "Name"
}

public final class TextViewInteractions: LinkExecutor {
    public var processURL:(Any)->Void // link, isPresent
    public var copy:(()->Bool)?
    public var menuItems:((LinkType?)->Signal<[ContextMenuItem], NoError>)?
    public var isDomainLink:(Any, String?)->Bool
    public var makeLinkType:((Any, String))->LinkType
    public var localizeLinkCopy: (LinkType) -> String = { _ in localizedString("Text.Copy") }
    public var resolveLink: (Any) -> String? = { _ in nil }
    public var copyAttributedString: (NSAttributedString) -> Bool = { _ in false }
    public var copyValue: (ChatTextValue, NSRange) -> Bool = { _, _ in false }
    public var copyToClipboard:((String)->Void)?
    public var topWindow:(()->Signal<PlatformWindow?, NoError>)? = nil
    public var translate:((String, PlatformWindow)->ContextMenuItem?)? = nil
    public var translation:((String, PlatformWindow)->(()->Void)?)? = nil
    public var longHoverOnLink: ((Any, PlatformHost)->Disposable?)?
    public init(processURL: @escaping (Any) -> Void = { _ in }, menuItems: ((LinkType?) -> Signal<[ContextMenuItem], NoError>)? = nil, isDomainLink: @escaping (Any, String?) -> Bool = { _, _ in true }, makeLinkType: @escaping ((Any, String)) -> LinkType = { _ in .plain }, longHoverOnLink: ((Any, PlatformHost) -> Disposable?)? = nil) {
        self.processURL = processURL
        self.menuItems = menuItems
        self.isDomainLink = isDomainLink
        self.makeLinkType = makeLinkType
        self.longHoverOnLink = longHoverOnLink
    }
    public convenience init() { self.init(processURL: { _ in }) }
    public func copyTitle(of link: Any, text: String) -> String { localizeLinkCopy(makeLinkType((link, text))) }
}
