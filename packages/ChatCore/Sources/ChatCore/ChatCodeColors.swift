import ChatHistoryModel
import Colors
import Foundation
import InstantPageRendering
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import TelegramCore
import TelegramTheme

public func codeSyntaxColors(_ text: String, _ range: NSRange, _ language: String?, message: Message? = nil, isIncoming: Bool = false, bubbled: Bool = false, look: TelegramPresentationTheme,
                             cached: [CodeSyntaxKey: CodeSyntaxResult] = [:], load: @escaping (CodeSyntaxKey, SyntaxterTheme) -> Void = { _, _ in }) -> [(range: NSRange, color: PlatformColor)] {
    let length = (text as NSString).length
    guard let language, let language = CodeSyntax.language(language),
          range.location >= 0, range.length > 0, range.length <= 64 * 1024,
          range.location <= length, range.length <= length - range.location else { return [] }
    let code = (text as NSString).substring(with: range)
    let theme = SyntaxterTheme(colors: generateSyntaxThemeParams(look, bubbled: bubbled, isIncoming: isIncoming))
    let cachedData: CodeSyntaxResult?
    if let messageId = message?.id {
        let key = CodeSyntaxKey(messageId: messageId, range: range, language: language, code: code, colors: theme.colors)
        cachedData = cached[key]
        DispatchQueue.main.async { load(key, theme) }
    } else {
        cachedData = .init(highlight: CodeSyntax.cachedSyntax(code: code, language: language, theme: theme))
    }
    var parts: [(range: NSRange, color: PlatformColor)] = []
    if let highlight = cachedData?.highlight {
        CodeSyntax.apply(highlight, to: text, offset: range.location) { part, color in
            parts.append((part, color))
        }
    }
    return parts
}

public func generateSyntaxThemeParams(_ presentationTheme: TelegramPresentationTheme, bubbled: Bool, isIncoming: Bool) -> [String: PlatformColor] {
    let adjust: (PlatformColor) -> PlatformColor = presentationTheme.colors.isDark ? { $0.lighter(amount: 0.05) } : { $0.darker(amount: 0.15) }
    let textColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).text)
    let grayColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).grayText)
    let redColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).redUI)
    let greenColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).greenUI)
    let blueColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).link)
    let purpleColor = presentationTheme.colors.isDark ? adjust(presentationTheme.colors.peerAvatarVioletTop) : blueColor.darker(amount: 0.15)
    return [
        "comment": grayColor,
        "block-comment": grayColor,
        "prolog": grayColor,
        "doctype": grayColor,
        "cdata": grayColor,
        "punctuation": grayColor,
        "property": purpleColor,
        "tag": greenColor,
        "boolean": greenColor,
        "number": greenColor,
        "constant": redColor,
        "symbol": redColor,
        "deleted": redColor,
        "selector": redColor,
        "attr-name": redColor,
        "string": textColor,
        "char": purpleColor,
        "builtin": textColor,
        "inserted": greenColor,
        "operator": blueColor,
        "entity": blueColor,
        "url": blueColor,
        "atrule": textColor,
        "attr-value": blueColor,
        "keyword": blueColor,
        "function-definition": greenColor,
        "class-name": redColor
    ]
}
