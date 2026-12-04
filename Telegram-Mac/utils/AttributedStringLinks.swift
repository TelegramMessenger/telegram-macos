import Cocoa
import InputView
import Postbox
import TGUIKit
import TelegramCore
import TelegramTheme
import TelegramLinks
import ChatModeTypes
import TelegramUtils

extension NSMutableAttributedString {
    func detectLinks(type: ParsingType, onlyInApp: Bool = false, context: AccountContext? = nil, color: NSColor = theme.colors.link, openInfo: ((PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)? = nil, hashtag: ((String) -> Void)? = nil, command: ((String) -> Void)? = nil, applyProxy: ((ProxyServerSettings) -> Void)? = nil, dotInMention: Bool = false) -> Void {
        let copy = detectedTextLinks(in: self.string, type: type, dotInMention: dotInMention).map { $0.range }

        self.beginEditing()
        for range in copy {
            var addLinkAttrs: Bool = false

            if range.location != NSNotFound {
                let sublink = (self.string as NSString).substring(with: range)
                if let context = context {
                    let link = inApp(for: sublink as NSString, context: context, openInfo: openInfo, hashtag: hashtag, command: command, applyProxy: applyProxy)
                    if onlyInApp {
                        switch link {
                        case let .external(link, _):
                            let allowed = ["telegram.org", "telegram.dog", "telegram.me", "telegra.ph", "telesco.pe"]
                            if let url = URL(string: link) {
                                if let host = url.host, allowed.contains(host) {
                                    self.addAttribute(NSAttributedString.Key.link, value: inAppLink.external(link: sublink, false), range: range)
                                    addLinkAttrs = true
                                } else if allowed.contains(link) {
                                    self.addAttribute(NSAttributedString.Key.link, value: inAppLink.external(link: sublink, false), range: range)
                                    addLinkAttrs = true
                                }
                            } else {
                                continue
                            }
                        default:
                            self.addAttribute(NSAttributedString.Key.link, value: link, range: range)
                            addLinkAttrs = true
                        }
                    } else {
                        self.addAttribute(NSAttributedString.Key.link, value: link, range: range)
                        addLinkAttrs = true
                    }
                } else {
                    if !onlyInApp {
                        self.addAttribute(NSAttributedString.Key.link, value: inAppLink.external(link: sublink, false), range: range)
                        addLinkAttrs = true
                    }
                }
                if addLinkAttrs {
                    self.addAttribute(NSAttributedString.Key.foregroundColor, value: color, range: range)
                    self.addAttribute(.cursor, value: NSCursor.pointingHand, range: range)
                }
            }
        }
        self.endEditing()
    }
}
