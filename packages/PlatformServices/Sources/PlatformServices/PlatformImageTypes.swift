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

private let mediaTypes: [(identifier: String, parent: String, extensions: [String])] = [
    ("public.image", "public.data", []),
    ("public.jpeg", "public.image", ["jpg", "jpeg"]),
    ("public.png", "public.image", ["png"]),
    ("public.heic", "public.image", ["heic"]),
    ("public.heif", "public.image", ["heif"]),
    ("public.tiff", "public.image", ["tiff", "tif"]),
    ("com.compuserve.gif", "public.image", ["gif"]),
    ("org.webmproject.webp", "public.image", ["webp"]),
    ("com.microsoft.bmp", "public.image", ["bmp"]),
    ("com.microsoft.ico", "public.image", ["ico"]),
    ("public.svg-image", "public.image", ["svg"]),
    ("public.audiovisual-content", "public.data", []),
    ("public.movie", "public.audiovisual-content", []),
    ("public.mpeg-4", "public.movie", ["mp4"]),
    ("com.apple.quicktime-movie", "public.movie", ["mov", "qt"]),
    ("com.adobe.pdf", "public.data", ["pdf"]),
]
