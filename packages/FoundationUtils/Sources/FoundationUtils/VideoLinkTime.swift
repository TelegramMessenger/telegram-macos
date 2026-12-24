import Foundation

public func youtubeStartTime(embedLink: String, originalLink: String) -> TimeInterval {
    let prefixes = ["http://youtu.be/", "https://youtu.be/", "http://www.youtube.com/embed/", "https://www.youtube.com/embed/"]
    guard let prefix = prefixes.first(where: embedLink.hasPrefix),
          embedLink.dropFirst(prefix.count).prefix(while: { $0 != "?" }).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_=&#".contains($0)) }),
          let query = URL(string: originalLink)?.query,
          let time = query.components(separatedBy: "&").map({ $0.components(separatedBy: "=") }).last(where: { $0.count > 1 && $0[0] == "t" })?.last else { return 0 }
    if let seconds = Double(time) { return seconds.isFinite && seconds > 0 ? seconds : 0 }
    var position = 0.0, digits = ""
    for character in time {
        if character.isASCII, character.isNumber {
            digits.append(character)
        } else {
            position += (Double(digits) ?? 0) * (["h": 3600, "m": 60, "s": 1][character] ?? 0)
            digits = ""
        }
    }
    return position + (Double(digits) ?? 0)
}
