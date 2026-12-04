struct WallpaperSettings: Equatable {
    var colors: [UInt32] = []
    var intensity: Int32?
    var rotation: Int32?
}

struct MediaId: Equatable {
    var id: Int
    var stringRepresentation: String { String(id) }
}

struct MediaResource: Equatable {
    let id: MediaId
}

struct ImageRepresentation: Equatable {
    let resource: MediaResource
}

struct MediaFile: Equatable {
    let fileId: MediaId
    var id: MediaId? { fileId }
}

enum Wallpaper: Equatable {
    case none
    case builtin
    case color(UInt32)
    case gradient(Int64?, [UInt32], Int32?)
    case file(String, MediaFile, WallpaperSettings, Bool, Int?)
    case image([ImageRepresentation], WallpaperSettings)
    case custom(ImageRepresentation, Bool)
    case emoticon(String)
}
