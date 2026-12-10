import Foundation
import AppKit
import IdentifiedEquatable
import TGUIKit
import Localization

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

    var image: NSImage {
        guard let image = Bundle.module.image(forResource: NSImage.Name(rawValue)) else {
            preconditionFailure("Missing call image: \(rawValue)")
        }
        return image
    }
}

enum PeerCallActionType: Int32 {
    case end = 100
    case redial = 99
    case accept = 98
    case mute = 97
    case screencast = 96
    case video = 95

    var title: String {
        switch self {
        case .end:
            return L.call.end
        case .redial:
            return L.call.recall
        case .accept:
            return L.call.accept
        case .mute:
            return L.call.mute
        case .screencast:
            return L.call.screen
        case .video:
            return L.call.video
        }
    }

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

struct PeerCallAction: ValueComparable, ValueEquatable, Identifiable {
    func isValueLess(than rhs: PeerCallAction) -> Bool {
        return self.stableId.rawValue < rhs.stableId.rawValue
    }

    func isValueEqual(to rhs: PeerCallAction) -> Bool {
        return self.stableId == rhs.stableId && self.enabled == rhs.enabled && self.active == rhs.active && self.interactive == rhs.interactive && self.loading == rhs.loading && self.attract == rhs.attract
    }

    let stableId: PeerCallActionType

    var text: String?

    var normal: CGImage
    var activeImage: CGImage?
    var image: CGImage? {
        if active, interactive {
            return activeImage
        } else {
            return normal
        }
    }

    var active: Bool = false
    var loading: Bool = false
    var enabled: Bool = true
    var interactive: Bool = true
    var attract: Bool = false
    var action: () -> Void
}

private let actionSize = NSMakeSize(50, 50)

func makeNormalAction(_ image: NSImage) -> CGImage {
    let img = image._cgImage!
    return generateImage(actionSize, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.round(size, size.height / 2)
        ctx.draw(img, in: size.bounds.focus(img.systemSize))
    }, scale: System.backingScale)!
}

func makeActiveAction(_ image: NSImage) -> CGImage {
    let img = image._cgImage!
    return generateImage(actionSize, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.round(size, size.height / 2)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: size.bounds)

        ctx.clip(to: size.bounds.focus(img.systemSize), mask: img)

        ctx.setBlendMode(.clear)
        ctx.fill(size.bounds)
    }, scale: System.backingScale)!
}

private struct ActionImageKey: Hashable {
    let type: PeerCallActionType
    let interactive: Bool
    let scale: CGFloat
}

private var actionImageCache: [ActionImageKey: (normal: CGImage, active: CGImage?)] = [:]

private func actionImages(type: PeerCallActionType, resource: PeerCallImageResource, interactive: Bool) -> (normal: CGImage, active: CGImage?) {
    let key = ActionImageKey(type: type, interactive: interactive, scale: System.backingScale)
    if let cached = actionImageCache[key] {
        return cached
    }
    let image = resource.image
    let images: (normal: CGImage, active: CGImage?) = (!interactive ? image._cgImage! : makeNormalAction(image), !interactive ? nil : makeActiveAction(image))
    actionImageCache[key] = images
    return images
}

func makeAction(type: PeerCallActionType, text: String, resource: PeerCallImageResource, active: Bool = false, enabled: Bool = true, loading: Bool = false, interactive: Bool = true, attract: Bool = false, action: @escaping () -> Void) -> PeerCallAction {
    let images = actionImages(type: type, resource: resource, interactive: interactive)
    return .init(stableId: type, text: text, normal: images.normal, activeImage: images.active, active: active, loading: loading, enabled: enabled, interactive: interactive, attract: attract, action: action)
}
