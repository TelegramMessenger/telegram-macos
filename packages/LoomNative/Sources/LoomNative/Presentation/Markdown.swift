import Foundation
import AppKit
import Cocoa
import ColorPalette

private let controlStartCharactersSet = CharacterSet(charactersIn: "[")
private let controlCharactersSet = CharacterSet(charactersIn: "[]()*_-\\")

public final class MarkdownAttributeSet {
    public let font: NSFont
    public let textColor: NSColor
    public let additionalAttributes: [String: Any]
    
    public init(font: NSFont, textColor: NSColor, additionalAttributes: [String: Any] = [:]) {
        self.font = font
        self.textColor = textColor
        self.additionalAttributes = additionalAttributes
    }
}

public final class MarkdownAttributes {
    public let body: MarkdownAttributeSet
    public let bold: MarkdownAttributeSet
    public let link: MarkdownAttributeSet
    public let linkAttribute: (String) -> (String, Any)?
    
    public init(body: MarkdownAttributeSet, bold: MarkdownAttributeSet = MarkdownAttributeSet(font: .bold(.text), textColor: presentation.colors.grayText), link: MarkdownAttributeSet, linkAttribute: @escaping (String) -> (String, Any)?) {
        self.body = body
        self.link = link
        self.bold = bold
        self.linkAttribute = linkAttribute
    }
}

public final class MarkdownTemplateValues {
    private let prefix = "TGMDVALUE" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private var values: [(String, String)] = []
    private var remainingUnits = 400_000

    public init() {}

    public func insert(_ value: String) -> String {
        guard values.count < 256, remainingUnits > 0 else { return "" }
        let text = String(decoding: value.utf16.prefix(remainingUnits), as: UTF16.self)
        remainingUnits -= text.utf16.count
        let marker = prefix + "N\(values.count)END"
        values.append((marker, text))
        return marker
    }

    public func render(_ template: String, attributes: MarkdownAttributes, textAlignment: NSTextAlignment = .natural, transform: (NSAttributedString) -> NSAttributedString = { $0 }) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: transform(parseMarkdownIntoAttributedString(template, attributes: attributes, textAlignment: textAlignment)))
        for (marker, value) in values {
            var end = result.length
            while end > 0 {
                let range = (result.string as NSString).range(of: marker, options: .backwards, range: NSRange(location: 0, length: end))
                guard range.location != NSNotFound else { break }
                let available = max(0, 400_000 - result.length + range.length)
                result.replaceCharacters(in: range, with: String(decoding: value.utf16.prefix(available), as: UTF16.self))
                end = range.location
            }
        }
        return result
    }
}

public func escapedPlaintextForMarkdown(_ string: String) -> String {
    let nsString = string as NSString
    var remainingRange = NSMakeRange(0, nsString.length)
    let result = NSMutableString()
    while true {
        let range = nsString.rangeOfCharacter(from: controlCharactersSet, options: [], range: remainingRange)
        if range.location != NSNotFound {
            result.append("\\")
            result.append(nsString.substring(with: NSMakeRange(range.location, range.length)))
            remainingRange = NSMakeRange(range.location + range.length, remainingRange.location + remainingRange.length - (range.location + range.length))
        } else {
            result.append(nsString.substring(with: NSMakeRange(remainingRange.location, remainingRange.length)))
            break
        }
    }
    return result as String
}

public func paragraphStyleWithAlignment(_ alignment: NSTextAlignment) -> NSParagraphStyle {
    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.alignment = alignment
    return paragraphStyle
}

public func parseMarkdownIntoAttributedString(_ string: String, attributes: MarkdownAttributes, textAlignment: NSTextAlignment = .natural) -> NSAttributedString {
    let nsString = string as NSString
    let result = NSMutableAttributedString()
    var remainingRange = NSMakeRange(0, nsString.length)
    var linkScan = MarkdownLinkScan()
    
    var bodyAttributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key.font: attributes.body.font, NSAttributedString.Key.foregroundColor: attributes.body.textColor, NSAttributedString.Key.paragraphStyle: paragraphStyleWithAlignment(textAlignment)]
    if !attributes.body.additionalAttributes.isEmpty {
        for (key, value) in attributes.body.additionalAttributes {
            bodyAttributes[NSAttributedString.Key(rawValue: key)] = value
        }
    }
    
    while true {
        let range = nsString.rangeOfCharacter(from: controlStartCharactersSet, options: [], range: remainingRange)
        if range.location != NSNotFound {
            if range.location != remainingRange.location {
                result.append(NSAttributedString(string: nsString.substring(with: NSMakeRange(remainingRange.location, range.location - remainingRange.location)), attributes: bodyAttributes))
                remainingRange = NSMakeRange(range.location, remainingRange.location + remainingRange.length - range.location)
            }
            
            let character = nsString.character(at: range.location)
            if character == UInt16(("[" as UnicodeScalar).value) {
                remainingRange = NSMakeRange(range.location + range.length, remainingRange.location + remainingRange.length - (range.location + range.length))
                if let (parsedLinkText, parsedLinkContents) = parseLink(string: nsString, remainingRange: &remainingRange, scan: &linkScan) {
                    var linkAttributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key.font: attributes.link.font, NSAttributedString.Key.foregroundColor: attributes.link.textColor, NSAttributedString.Key.paragraphStyle: paragraphStyleWithAlignment(textAlignment)]
                    if !attributes.body.additionalAttributes.isEmpty {
                        for (key, value) in attributes.link.additionalAttributes {
                            linkAttributes[NSAttributedString.Key(rawValue: key)] = value
                        }
                    }
                    if let (attributeName, attributeValue) = attributes.linkAttribute(parsedLinkContents) {
                        linkAttributes[NSAttributedString.Key(rawValue: attributeName)] = attributeValue
                    }
                    result.append(NSAttributedString(string: parsedLinkText, attributes: linkAttributes))
                }
            } else if character == UInt16(("*" as UnicodeScalar).value) {
                if range.location + 1 != remainingRange.length {
                    let nextCharacter = nsString.character(at: range.location + 1)
                    if nextCharacter == character {
                        remainingRange = NSMakeRange(range.location + range.length + 1, remainingRange.location + remainingRange.length - (range.location + range.length + 1))
                        
                        if let bold = parseBold(string: nsString, remainingRange: &remainingRange) {
                            var boldAttributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key.font: attributes.bold.font, NSAttributedString.Key.foregroundColor: attributes.bold.textColor, NSAttributedString.Key.paragraphStyle: paragraphStyleWithAlignment(textAlignment)]
                            if !attributes.body.additionalAttributes.isEmpty {
                                for (key, value) in attributes.bold.additionalAttributes {
                                    boldAttributes[NSAttributedString.Key(rawValue: key)] = value
                                }
                            }
                            result.append(NSAttributedString(string: bold, attributes: boldAttributes))
                        } else {
                            result.append(NSAttributedString(string: nsString.substring(with: NSMakeRange(remainingRange.location, 1)), attributes: bodyAttributes))
                            remainingRange = NSMakeRange(range.location + 1, remainingRange.length - 1)
                        }
                    } else {
                        result.append(NSAttributedString(string: nsString.substring(with: NSMakeRange(remainingRange.location, 1)), attributes: bodyAttributes))
                        remainingRange = NSMakeRange(range.location + 1, remainingRange.length - 1)
                    }
                } else {
                    result.append(NSAttributedString(string: nsString.substring(with: NSMakeRange(remainingRange.location, 1)), attributes: bodyAttributes))
                    remainingRange = NSMakeRange(range.location + 1, remainingRange.length - 1)
                }
            }
        } else {
            if remainingRange.length != 0 {
                result.append(NSAttributedString(string: nsString.substring(with: NSMakeRange(remainingRange.location, remainingRange.length)), attributes: bodyAttributes))
            }
            break
        }
    }
    return result
}

private struct MarkdownDelimiterScan {
    private var searchedFrom = Int.max
    private var found: Int?

    mutating func nextUnescaped(_ delimiter: UInt16, from start: Int, in string: NSString, limit: Int) -> Int? {
        if start >= searchedFrom, found.map({ start <= $0 }) ?? true {
            return found
        }
        let escape = UInt16(("\\" as UnicodeScalar).value)
        var index = start
        var result: Int?
        while index < limit {
            if string.character(at: index) == delimiter, !(index > 0 && string.character(at: index - 1) == escape) {
                result = index
                break
            }
            index += 1
        }
        searchedFrom = start
        found = result
        return result
    }
}

private struct MarkdownLinkScan {
    var closingSquareBrace = MarkdownDelimiterScan()
    var closingRoundBrace = MarkdownDelimiterScan()
}

private func parseLink(string: NSString, remainingRange: inout NSRange, scan: inout MarkdownLinkScan) -> (text: String, contents: String)? {
    var localRemainingRange = remainingRange
    let maxRange = NSMaxRange(remainingRange)

    guard let closeBracket = scan.closingSquareBrace.nextUnescaped(UInt16(("]" as UnicodeScalar).value), from: localRemainingRange.location, in: string, limit: maxRange) else {
        return nil
    }

    localRemainingRange = NSMakeRange(closeBracket + 1, maxRange - (closeBracket + 1))

    guard localRemainingRange.length > 0,
          string.character(at: localRemainingRange.location) == UInt16(("(" as UnicodeScalar).value) else {
        return nil
    }

    guard let closeParen = scan.closingRoundBrace.nextUnescaped(UInt16((")" as UnicodeScalar).value), from: localRemainingRange.location + 1, in: string, limit: maxRange) else {
        return nil
    }

    let linkTextRange = NSRange(location: remainingRange.location, length: closeBracket - remainingRange.location)
    let linkContentRange = NSRange(location: localRemainingRange.location + 1, length: closeParen - (localRemainingRange.location + 1))

    let rawText = string.substring(with: linkTextRange)
    let rawContents = string.substring(with: linkContentRange)

    func unescape(_ s: String) -> String {
        var result = ""
        var escape = false
        for c in s {
            if escape {
                result.append(c)
                escape = false
            } else if c == "\\" {
                escape = true
            } else {
                result.append(c)
            }
        }
        return result
    }

    remainingRange = NSMakeRange(closeParen + 1, maxRange - (closeParen + 1))

    return (unescape(rawText), unescape(rawContents))
}


private func parseBold(string: NSString, remainingRange: inout NSRange) -> String? {
    var localRemainingRange = remainingRange
    let closingRange = string.range(of: "**", options: [], range: localRemainingRange)
    if closingRange.location != NSNotFound {
        localRemainingRange = NSMakeRange(closingRange.location + closingRange.length, remainingRange.location + remainingRange.length - (closingRange.location + closingRange.length))
        
        let result = string.substring(with: NSRange(location: remainingRange.location, length: closingRange.location - remainingRange.location))
        remainingRange = localRemainingRange
        return result
    }
    return nil
}

