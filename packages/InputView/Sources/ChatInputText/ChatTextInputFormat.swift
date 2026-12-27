import Foundation

private struct ChatTextInputSegment {
    let range: Range<Int>
    let hasStyle: Bool
    let hasCustomEmoji: Bool
}

private func chatTextInputSegments(_ state: Updated_ChatTextInputState, in range: Range<Int>, style: ChatTextInputStyle) -> [ChatTextInputSegment] {
    let covering = state.attributes.filter { $0.range.overlaps(range) }
    var bounds: Set<Int> = [range.lowerBound, range.upperBound]
    for attribute in covering {
        let clipped = attribute.range.clamped(to: range)
        bounds.insert(clipped.lowerBound)
        bounds.insert(clipped.upperBound)
    }
    var styles: [Int: Int] = [:], emoji: [Int: Int] = [:]
    for attribute in covering {
        let clipped = attribute.range.clamped(to: range)
        if style.matches(attribute) {
            styles[clipped.lowerBound, default: 0] += 1
            styles[clipped.upperBound, default: 0] -= 1
        }
        if case .animated = attribute {
            emoji[clipped.lowerBound, default: 0] += 1
            emoji[clipped.upperBound, default: 0] -= 1
        }
    }
    let sorted = bounds.sorted()
    var styleDepth = 0, emojiDepth = 0
    return zip(sorted, sorted.dropFirst()).map { lower, upper in
        styleDepth += styles[lower] ?? 0
        emojiDepth += emoji[lower] ?? 0
        return ChatTextInputSegment(range: lower ..< upper, hasStyle: styleDepth > 0, hasCustomEmoji: emojiDepth > 0)
    }
}

public func chatTextInputAddFormattingAttribute(_ state: Updated_ChatTextInputState, style: ChatTextInputStyle) -> Updated_ChatTextInputState {
    var selectionRange = state.selectionRange
    guard !selectionRange.isEmpty else { return state }
    let range = selectionRange.clamped(to: 0 ..< state.length)
    guard !range.isEmpty else { return state }
    let text = state.string as NSString
    var hasText = false
    var allTextHasAttribute = true
    var hasCustomEmoji = false
    var allCustomEmojiHaveAttribute = true

    for segment in chatTextInputSegments(state, in: range, style: style) {
        if segment.hasCustomEmoji {
            hasCustomEmoji = true
            if !segment.hasStyle {
                allCustomEmojiHaveAttribute = false
            }
            continue
        }
        if style == .quote && text.substring(with: NSRange(segment.range)).allSatisfy({ $0 == "\n" }) {
            continue
        }
        hasText = true
        if !segment.hasStyle {
            allTextHasAttribute = false
        }
    }

    guard hasText || hasCustomEmoji else {
        return state
    }

    let shouldRemoveAttribute = hasText ? allTextHasAttribute : allCustomEmojiHaveAttribute
    if shouldRemoveAttribute {
        return state.removing(style, in: range)
    }
    guard let attribute = style.attribute(range) else { return state }
    var result = (style == .quote ? state.removing(.quote, in: range) : state).adding(attribute)
    result.selectionRange = selectionRange
    if style == .quote {
        let newline = Updated_ChatTextInputState(string: "\n")
        let updated = result.string as NSString
        if range.upperBound != updated.length && updated.character(at: range.upperBound) != 0x0a && updated.character(at: range.upperBound - 1) != 0x0a {
            result = result.replacing(range.upperBound ..< range.upperBound, with: newline)
        }
        let current = result.string as NSString
        if range.lowerBound != 0 && current.character(at: range.lowerBound - 1) != 0x0a && current.character(at: range.lowerBound) != 0x0a {
            result = result.replacing(range.lowerBound ..< range.lowerBound, with: newline)
            selectionRange = range.lowerBound + 1 ..< range.upperBound + 1
        }
        result.selectionRange = selectionRange
    }
    return result
}

public func chatTextInputClearFormattingAttributes(_ state: Updated_ChatTextInputState, style: ChatTextInputStyle? = nil) -> Updated_ChatTextInputState {
    let selection = state.selectionRange.clamped(to: 0 ..< state.length)
    guard !selection.isEmpty else { return state }
    if let style {
        return state.removing(style, in: selection)
    }
    return state.removing(selection) { attribute in
        switch attribute {
        case .analyticsExcluded, .animated:
            return false
        default:
            return true
        }
    }
}

public func chatTextInputAddLinkAttribute(_ state: Updated_ChatTextInputState, selectionRange: Range<Int>, url: String, text: String, inheritedAnalyticsExclusion: Bool = false) -> Updated_ChatTextInputState {
    guard !selectionRange.isEmpty, selectionRange.lowerBound >= 0, selectionRange.upperBound <= state.length else { return state }
    let link = Updated_ChatTextInputState(string: text, attributes: [.url(0 ..< text.utf16.count, url)])
    var result = state.fragment(in: selectionRange).string.utf8.elementsEqual(text.utf8)
        ? [ChatTextInputStyle.mention, .date, .code, .pre].reduce(state) { $0.removing($1, in: selectionRange) }.adding(.url(selectionRange, url))
        : chatTextInputReplaceSelectedText(state, selectionRange: selectionRange, text: link, inheritedAnalyticsExclusion: inheritedAnalyticsExclusion)
    result.selectionRange = selectionRange.lowerBound ..< selectionRange.lowerBound + link.length
    return result
}

public func chatTextInputAddQuoteAttribute(_ state: Updated_ChatTextInputState, selectionRange: Range<Int>, collapsed: Bool = false, doNotUpdateSelection: Bool = false) -> Updated_ChatTextInputState {
    guard !selectionRange.isEmpty else { return state }
    var result = state.removing(.quote, in: selectionRange).adding(.quote(selectionRange, collapsed))
    result.selectionRange = doNotUpdateSelection ? state.selectionRange : selectionRange
    return result
}

public func chatTextInputReplaceSelectedText(_ state: Updated_ChatTextInputState, selectionRange: Range<Int>, text: Updated_ChatTextInputState, inheritedAnalyticsExclusion: Bool = false) -> Updated_ChatTextInputState {
    guard selectionRange.lowerBound >= 0, selectionRange.upperBound <= state.length else { return state }
    var hasExcludedAnalytics = inheritedAnalyticsExclusion
    if !hasExcludedAnalytics && !selectionRange.isEmpty {
        hasExcludedAnalytics = state.attributes.contains { attribute in
            if case let .analyticsExcluded(range) = attribute { return range.overlaps(selectionRange) }
            return false
        }
    }
    let replacement = hasExcludedAnalytics ? text.excludingAnalytics : text
    return state.replacing(selectionRange, with: replacement)
}

public func chatTextInputAddDateAttribute(_ state: Updated_ChatTextInputState, selectionRange: Range<Int>, date: Int32) -> Updated_ChatTextInputState {
    guard selectionRange.lowerBound >= 0, selectionRange.upperBound <= state.length else { return state }
    guard !selectionRange.isEmpty else { return state }
    var result = state.removing(.date, in: selectionRange).adding(.date(selectionRange, date))
    result.selectionRange = selectionRange
    return result
}
