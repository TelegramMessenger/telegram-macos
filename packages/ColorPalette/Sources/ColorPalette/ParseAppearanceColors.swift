import Foundation
import PlatformServices

private let paletteSizeLimit = 1024 * 1024

public func importPalette(_ path: String) -> ColorPalette? {
    let file = URL(fileURLWithPath: path).followingLinks
    guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= paletteSizeLimit,
          let data = try? String(contentsOf: file) else { return nil }
    return importPalette(contents: data)
}

public func importPalette(contents data: String) -> ColorPalette? {
    return try? PaletteFile(text: data).palette()
}
