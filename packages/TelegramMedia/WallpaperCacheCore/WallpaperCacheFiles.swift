import Foundation

public enum WallpaperCacheFiles {
    /// Normalize the light file on every visit, but only read it back for decoding when dark is missing.
    public static func prepare(light: String, dark: String, exists: (String) -> Bool, source: () -> Data?,
                               read: (String) -> Data?, write: (Data, String) -> Void,
                               normalize: (String) -> Void, makeDark: (Data) -> Data?) {
        if !exists(light), let original = source() { write(original, light) }
        normalize(light)
        guard !exists(dark), let lightData = read(light), let darkData = makeDark(lightData) else { return }
        write(darkData, dark)
    }
}

public enum WallpaperCacheEncoding: Equatable {
    case png, jpeg, tiff

    public init(isPattern: Bool, floatingPoint: Bool) {
        self = floatingPoint ? .tiff : isPattern ? .png : .jpeg
    }
}

public func pngHeaderChannelDepth(_ header: Data) -> Int? {
    let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52]
    guard header.count >= 25, header.prefix(signature.count).elementsEqual(signature) else {
        return nil
    }
    let depth = Int(header[header.startIndex + 24])
    return [1, 2, 4, 8, 16].contains(depth) ? depth : nil
}
