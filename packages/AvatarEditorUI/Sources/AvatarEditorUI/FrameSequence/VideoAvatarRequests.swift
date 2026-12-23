struct VideoAvatarRequests {
    enum Kind {
        case playback, thumbnails, preview
    }

    private var latest: [Kind: Int] = [:]
    private var crop: VideoAvatarCrop?
    private var revision = 0

    mutating func begin(_ kind: Kind) -> Int {
        latest[kind, default: 0] += 1
        return latest[kind, default: 0]
    }

    func isLatest(_ request: Int, _ kind: Kind) -> Bool { latest[kind] == request }

    func needsThumbnails(for crop: VideoAvatarCrop) -> Bool { self.crop != crop }

    mutating func beginThumbnails(for crop: VideoAvatarCrop) -> Int {
        self.crop = crop
        return begin(.thumbnails)
    }

    mutating func nextRevision() -> Int {
        revision += 1
        return revision
    }

    mutating func stop() {
        for kind in [Kind.playback, .thumbnails, .preview] { _ = begin(kind) }
        crop = nil
    }
}

struct VideoAvatarImages<Image> {
    var thumbnails: [Image] = []
    var cover: Image?
    var coverSmall: Image?

    static func handles(_ name: String) -> Bool { name.hasPrefix("videoAvatar:") }

    func image(named name: String) -> (image: Image?, animated: Bool)? {
        let parts = name.split(separator: ":")
        guard parts.count > 1 else { return nil }
        switch parts[1] {
        case "cover": return (cover, false)
        case "coverSmall": return (coverSmall, false)
        case "thumb":
            let index = parts.count > 2 ? Int(parts[2]) : nil
            return (index.flatMap { thumbnails.indices.contains($0) ? thumbnails[$0] : nil }, true)
        default: return (nil, false)
        }
    }
}
