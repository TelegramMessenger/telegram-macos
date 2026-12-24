#if os(Windows)
import Foundation
import PlatformWindowsTextNative

public final class WindowsSystemTextHost: WindowsTextHost {
    private static let maximumLanguages: Int32 = 256, maximumUnits = 1024

    public init() {}

    public var languages: [String] {
        var units = [UInt16](repeating: 0, count: Self.maximumUnits), found: [String] = []
        for index in 0 ..< Self.maximumLanguages {
            let length = platform_windows_text_language(index, &units, Int32(units.count))
            guard length > 0 else { break }
            let tag = String(decoding: units.prefix(Int(length)), as: UTF16.self)
            if !found.contains(tag) { found.append(tag) }
        }
        return found
    }

    public var maximumSide: Int { Int(platform_windows_text_maximum_side()) }

    public func read(_ picture: WindowsTextPicture, language: String) -> WindowsTextPage? {
        let name = Array(language.utf16)
        guard let width = Int32(exactly: picture.width), let height = Int32(exactly: picture.height), let length = Int32(exactly: name.count),
              let page = platform_windows_text_read(name, length, picture.gray, Int64(picture.gray.count), width, height) else { return nil }
        defer { platform_windows_text_close(page) }
        var lines: [[WindowsTextWord]] = [], line: Int32 = -1, place = platform_windows_text_place()
        var units = [UInt16](repeating: 0, count: Self.maximumUnits)
        for index in 0 ..< platform_windows_text_word_count(page) {
            let length = platform_windows_text_word(page, index, &place, &units, Int32(units.count))
            guard length > 0 else { continue }
            if place.line != line { lines.append([]) }
            line = place.line
            lines[lines.count - 1].append(WindowsTextWord(
                text: String(decoding: units.prefix(Int(length)), as: UTF16.self),
                frame: CGRect(x: Double(place.x), y: Double(place.y), width: Double(place.width), height: Double(place.height))
            ))
        }
        return WindowsTextPage(lines: lines, angle: platform_windows_text_angle(page))
    }
}
#endif
