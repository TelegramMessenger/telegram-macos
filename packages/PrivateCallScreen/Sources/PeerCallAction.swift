import AppKit
import LoomAppKit
import LoomCore
import LoomUI

private let peerCallVectors: LoomVectorTable? = {
    guard let url = Bundle.module.url(forResource: "icons", withExtension: "lvt", subdirectory: "Icons"), let data = try? Data(contentsOf: url) else {
        return nil
    }
    return try? LoomVectorTable(bytes: [UInt8](data))
}()

private var peerCallVectorImages: [String: NSImage] = [:]

func peerCallImage(_ name: String) -> NSImage? {
    if let cached = peerCallVectorImages[name] {
        return cached
    }
    guard let table = peerCallVectors, let vector = table.vector(named: name), let image = LoomIconRaster.shared.nsImage(vector, scaling: table.scaling(named: name) ?? .vector) else {
        return nil
    }
    peerCallVectorImages[name] = image
    return image
}

enum PeerCallImageResource: String, CaseIterable {
    case icAccept = "ic_accept"
    case icAddPeople = "ic_add_people"
    case icDecline = "ic_decline"
    case icMicrophoneoff = "ic_microphoneoff"
    case icMute = "ic_mute"
    case icRedial = "ic_redial"
    case icScreen = "ic_screen"
    case icSettings = "ic_settings"
    case icVideo = "ic_video"
}

enum PeerCallActionType: Int32 {
    case end = 100
    case redial = 99
    case accept = 98
    case mute = 97
    case screencast = 96
    case video = 95

    var resource: PeerCallImageResource {
        switch self {
        case .end:
            return .icDecline
        case .redial:
            return .icRedial
        case .accept:
            return .icAccept
        case .mute:
            return .icMute
        case .screencast:
            return .icScreen
        case .video:
            return .icVideo
        }
    }
}

extension PeerCallActionType {
    static let all: [PeerCallActionType] = [.video, .screencast, .mute, .accept, .redial, .end]

    var id: String {
        switch self {
        case .end: return "end"
        case .redial: return "redial"
        case .accept: return "accept"
        case .mute: return "mute"
        case .screencast: return "screencast"
        case .video: return "video"
        }
    }
}

private struct ActionImageKey: Hashable {
    let resource: PeerCallImageResource
    let scale: CGFloat
}

private var actionImageCache: [ActionImageKey: (normal: CGImage, active: CGImage?)] = [:]

func peerCallArtwork(_ name: String) -> CGImage {
    guard let image = peerCallImage(name),
          let representation = image.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: System.backingScale)]) else {
        preconditionFailure("Missing call artwork: \(name)")
    }
    return representation
}

func peerCallActionImages(_ type: PeerCallActionType) -> (normal: CGImage, active: CGImage?) {
    let resource = type.resource
    let key = ActionImageKey(resource: resource, scale: System.backingScale)
    if let cached = actionImageCache[key] {
        return cached
    }
    let images: (normal: CGImage, active: CGImage?)
    if [.icMute, .icScreen, .icVideo].contains(resource) {
        images = (peerCallArtwork(resource.rawValue + "_normal"), peerCallArtwork(resource.rawValue + "_active"))
    } else {
        images = (peerCallArtwork(resource.rawValue), nil)
    }
    actionImageCache[key] = images
    return images
}
