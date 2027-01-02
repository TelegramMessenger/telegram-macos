import Foundation

protocol VideoAvatarArgument {
    var asDouble: Double? { get }
    var asInt: Int? { get }
    var isTruthy: Bool { get }
    func field(_ name: String) -> Self?
}

struct VideoAvatarCrop: Equatable {
    let rect: CGRect
    let size: CGSize

    init?<Argument: VideoAvatarArgument>(_ crop: Argument, size: Argument) {
        guard let x = crop.field("x")?.asDouble, let y = crop.field("y")?.asDouble, let side = crop.field("side")?.asDouble,
              let width = size.field("width")?.asDouble, let height = size.field("height")?.asDouble,
              [x, y, side, width, height].allSatisfy(\.isFinite), side > 0, width > 0, height > 0 else { return nil }
        rect = CGRect(x: x, y: y, width: side, height: side)
        self.size = CGSize(width: width, height: height)
    }
}

struct VideoAvatarTrim: Equatable {
    let start: Double
    let end: Double
}

enum VideoAvatarCommand: Equatable {
    case playback(VideoAvatarTrim, position: Double, playing: Bool)
    case thumbnails(VideoAvatarCrop, count: Int, tile: Double)
    case preview(request: Int, frame: Double?, VideoAvatarCrop, VideoAvatarTrim, small: Double, animated: Bool)
    case export(request: Int, VideoAvatarCrop, VideoAvatarTrim, frame: Double?)
    case stop

    init?<Argument: VideoAvatarArgument>(_ name: String, args: [Argument]) {
        func trim(at index: Int) -> VideoAvatarTrim? {
            guard let start = args[index].asDouble, let end = args[index + 1].asDouble else { return nil }
            return VideoAvatarTrim(start: start, end: end)
        }
        switch name {
        case "playback":
            guard args.count >= 4, let trim = trim(at: 0), let position = args[2].asDouble, position.isFinite else { return nil }
            self = .playback(trim, position: position, playing: args[3].isTruthy)
        case "thumbnails":
            guard args.count >= 4, let crop = VideoAvatarCrop(args[0], size: args[1]), let count = args[2].asInt, count > 0, let tile = args[3].asDouble, tile > 0 else { return nil }
            self = .thumbnails(crop, count: count, tile: tile)
        case "preview":
            guard args.count >= 8, let request = args[0].asInt, let crop = VideoAvatarCrop(args[2], size: args[3]), let trim = trim(at: 4), let small = args[6].asDouble, small > 0 else { return nil }
            self = .preview(request: request, frame: args[1].asDouble, crop, trim, small: small, animated: args[7].isTruthy)
        case "export":
            guard args.count >= 6, let request = args[0].asInt, let crop = VideoAvatarCrop(args[1], size: args[2]), let trim = trim(at: 3) else { return nil }
            self = .export(request: request, crop, trim, frame: args[5].asDouble)
        case "stop":
            self = .stop
        default:
            return nil
        }
    }
}
