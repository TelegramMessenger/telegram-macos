import Foundation

public final class ImageFormatRestriction {
    public static let allowedTypes = ["public.jpeg", "public.png", "com.compuserve.gif", "public.heic", "public.heif", "org.webmproject.webp", "public.tiff", "com.apple.icns"]
    private let lock = NSLock()
    private var applied = false

    public init() {}

    public func apply(if requested: Bool = true, using install: ([String]) -> Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if requested && !applied { applied = install(Self.allowedTypes) }
        return applied
    }
}

public extension PlatformApplication {
    var readableImageTypes: [String] { mediaTypes.compactMap { $0.parent == "public.image" ? $0.identifier : nil } }

    func typeIdentifier(forFileExtension fileExtension: String) -> String? {
        let fileExtension = fileExtension.lowercased()
        return mediaTypes.first { $0.extensions.contains(fileExtension) }?.identifier
    }

    func preferredFilenameExtension(forTypeIdentifier type: String) -> String? {
        mediaTypes.first { $0.identifier == type }?.extensions.first
    }

    func typeIdentifier(_ type: String, conformsTo parent: String) -> Bool {
        type == parent || mediaTypes.contains { $0.identifier == type && typeIdentifier($0.parent, conformsTo: parent) }
    }
}

package func mediaFileExtensions(for parent: String) -> [String] {
    if parent == "public.audio" { return ["mp3", "m4a", "aac", "ogg", "oga", "opus", "flac", "wav"] }
    return mediaTypes.filter { $0.parent == parent }.flatMap(\.extensions)
}

public enum MediaFileKinds {
    public static let filmExtensions = mediaFileExtensions(for: "public.movie")
        + ["mpg", "mpeg", "mpe", "m1v", "m2v", "mts", "m2ts", "ogv", "flv", "wmv", "asf", "vob", "dv", "dif", "moov"]
    public static let soundExtensions = ["mp3", "wav", "m4a", "ogg", "aac", "aiff", "aif", "flac", "caf", "opus"]

    private static let typesSentAsMedia: Set<String> = ["video/mp4", "video/mov", "video/quicktime", "video/m4v", "video/x-m4v"]
    private static let typesShownAsFilm = typesSentAsMedia.union(["video/avi", "video/x-msvideo"])

    public static func isSentAsFilm(mimeType: String) -> Bool { typesSentAsMedia.contains(essence(mimeType)) }
    public static func isShownAsFilm(mimeType: String) -> Bool { typesShownAsFilm.contains(essence(mimeType)) }

    private static func essence(_ mimeType: String) -> String {
        mimeType.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
    }
}

private let mediaTypes: [(identifier: String, parent: String, extensions: [String])] = [
    ("public.image", "public.data", []),
    ("public.jpeg", "public.image", ["jpg", "jpeg", "jpe", "jfif"]),
    ("public.png", "public.image", ["png"]),
    ("public.heic", "public.image", ["heic"]),
    ("public.heif", "public.image", ["heif"]),
    ("public.tiff", "public.image", ["tiff", "tif"]),
    ("com.compuserve.gif", "public.image", ["gif"]),
    ("org.webmproject.webp", "public.image", ["webp"]),
    ("com.microsoft.bmp", "public.image", ["bmp"]),
    ("com.microsoft.ico", "public.image", ["ico"]),
    ("com.adobe.photoshop-image", "public.image", ["psd"]),
    ("public.svg-image", "public.image", ["svg"]),
    ("public.audiovisual-content", "public.data", []),
    ("public.movie", "public.audiovisual-content", []),
    ("public.mpeg-4", "public.movie", ["mp4", "mpg4"]),
    ("public.3gpp", "public.movie", ["3gp", "3gpp"]),
    ("public.3gpp2", "public.movie", ["3g2", "3gp2"]),
    ("com.apple.quicktime-movie", "public.movie", ["mov", "qt"]),
    ("com.apple.m4v-video", "public.movie", ["m4v"]),
    ("org.matroska.mkv", "public.movie", ["mkv"]),
    ("org.webmproject.webm", "public.movie", ["webm"]),
    ("public.avi", "public.movie", ["avi"]),
    ("com.adobe.pdf", "public.data", ["pdf"]),
]
