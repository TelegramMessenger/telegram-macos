import Foundation

public func youTubeStartTime(embedUrl: String, originalUrl: String) -> TimeInterval {
    guard let prefix = ["http://youtu.be/", "https://youtu.be/", "http://www.youtube.com/embed/", "https://www.youtube.com/embed/"].first(where: embedUrl.hasPrefix),
          embedUrl.dropFirst(prefix.count).prefix(while: { $0 != "?" }).unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0" ... "9").contains($0) || "-_=&#".unicodeScalars.contains($0)) }),
          let query = URL(string: originalUrl)?.query,
          let time = query.components(separatedBy: "&").map({ $0.components(separatedBy: "=") }).last(where: { $0.count > 1 && $0[0] == "t" })?.last else { return 0 }
    guard time.contains("s") else { return NSString(string: time).doubleValue }
    var position = 0.0, digits = ""
    for character in time.unicodeScalars {
        if ("0" ... "9").contains(character) { digits.unicodeScalars.append(character); continue }
        position += (Double(digits) ?? 0) * (["s": 1, "m": 60, "h": 3600][character] ?? 0)
        digits = ""
    }
    return position
}
