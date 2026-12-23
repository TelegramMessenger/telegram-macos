import Foundation

struct InstantPageInlineSpace: Equatable {
    enum EmojiContext { case body, button, buttonWithBodySize }

    let width: CGFloat
    let ascent: CGFloat
    let descent: CGFloat

    static func emoji(ascender: CGFloat, descender: CGFloat, pointSize: CGFloat, context: EmojiContext) -> Self {
        let padding = context == .button ? 0 : 4 * pointSize / 17
        return Self(width: ascender - descender + padding, ascent: ascender, descent: context == .body ? descender : -descender)
    }

    func metrics<Value>(using spacer: (CGFloat, CGFloat, CGFloat) -> AnyObject?) -> Value? {
        guard let value = spacer(width, ascent, descent) else { return nil }
        return value as? Value
    }
}
