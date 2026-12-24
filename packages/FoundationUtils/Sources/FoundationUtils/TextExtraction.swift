import Foundation

private func encodedAnchor(in url: String) -> String? {
    let ascii = CharacterSet(charactersIn: "\u{0}" ... "\u{7F}")
    guard let marker = url.firstIndex(of: "#"), marker != url.startIndex,
          let address = url[..<marker].addingPercentEncoding(withAllowedCharacters: ascii),
          URLComponents(string: address) != nil else { return nil }
    let raw = String(url[url.index(after: marker)...])
    guard !raw.isEmpty, raw.removingPercentEncoding != nil else { return nil }
    let allowed = CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn: "%"))
    return raw.addingPercentEncoding(withAllowedCharacters: allowed)
}

public func extractAnchor(from text: String, matching url: String, links: [(range: Range<Int>, url: String?)] = []) -> String? {
    guard !url.isEmpty else { return nil }
    if url.contains("#") {
        return encodedAnchor(in: url)
    }

    let length = text.utf16.count
    var uncovered: [NSRange] = []
    var coveredEnd = 0
    for link in links.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
        guard link.range.lowerBound >= 0, link.range.upperBound <= length, !link.range.isEmpty,
              let range = Range(NSRange(location: link.range.lowerBound, length: link.range.count), in: text),
              range.lowerBound.samePosition(in: text.unicodeScalars) != nil,
              range.upperBound.samePosition(in: text.unicodeScalars) != nil else { continue }
        if coveredEnd < link.range.lowerBound {
            uncovered.append(NSRange(location: coveredEnd, length: link.range.lowerBound - coveredEnd))
        }
        coveredEnd = max(coveredEnd, link.range.upperBound)
        let address = link.url ?? String(text[range])
        if address.prefix(while: { $0 != "#" }) == url {
            return encodedAnchor(in: address)
        }
    }
    if coveredEnd < length {
        uncovered.append(NSRange(location: coveredEnd, length: length - coveredEnd))
    }

    let escapedURL = NSRegularExpression.escapedPattern(for: url)
    let pattern = "\(escapedURL)(#[\\p{L}\\p{M}\\p{N}_%-]+)?"
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    for span in uncovered {
        if let match = regex.firstMatch(in: text, range: span), let range = Range(match.range, in: text) {
            return encodedAnchor(in: String(text[range]))
        }
    }
    return nil
}
