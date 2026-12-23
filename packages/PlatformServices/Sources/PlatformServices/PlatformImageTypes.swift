public extension PlatformApplication {
    var readableImageTypes: [String] { imageTypes.compactMap { $0.parent == "public.image" ? $0.identifier : nil } }

    func typeIdentifier(forFileExtension fileExtension: String) -> String? {
        let fileExtension = fileExtension.lowercased()
        return imageTypes.first { $0.extensions.contains(fileExtension) }?.identifier
    }

    func typeIdentifier(_ type: String, conformsTo parent: String) -> Bool {
        type == parent || imageTypes.contains { $0.identifier == type && typeIdentifier($0.parent, conformsTo: parent) }
    }
}

private let imageTypes: [(identifier: String, parent: String, extensions: [String])] = [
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
    ("com.adobe.pdf", "public.data", ["pdf"]),
]
