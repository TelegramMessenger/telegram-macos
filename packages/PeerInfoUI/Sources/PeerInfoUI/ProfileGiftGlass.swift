import FoundationUtils
import Colors
import Foundation
import LoomCore
import LoomUI
import PeerInfoLayout
import PlatformServices

public struct ProfileGiftDropParameters: Equatable {
    public var geometry: SIMD4<Float>, motion: SIMD4<Float>, pullSquash: SIMD4<Float>, tint: SIMD4<Float>, extra: SIMD4<Float>
    public init(geometry: SIMD4<Float>, motion: SIMD4<Float>, pullSquash: SIMD4<Float>, tint: SIMD4<Float>, extra: SIMD4<Float>) {
        (self.geometry, self.motion, self.pullSquash, self.tint, self.extra) = (geometry, motion, pullSquash, tint, extra)
    }
}

public enum ProfileGiftDropPass: String, CaseIterable {
    case body = "profileGiftDropBodyFragment", front = "profileGiftDropFrontFragment", lensMap = "profileGiftLensMapFragment"
    case lensMask = "profileGiftLensMaskFragment", rim = "profileGiftLightFragment", club = "profileClubFragment"
}

public protocol ProfileGiftDropSurface: AnyObject {
    var layer: LoomHostLayer { get }
    var opacity: Float { get set }
    var contentsScale: CGFloat { get set }
    var isHidden: Bool { get set }
    func setCloneLayers(_ layers: [LoomHostLayer])
    func update(frame: CGRect, parameters: ProfileGiftDropParameters, stars: [Float], symbol: AnyObject?)
    func clear()
}

extension ProfileGiftDropSurface {
    func updateRim(size: CGSize, radius: CGFloat, opacity: CGFloat, scale: CGFloat, lights: [Float]) {
        let frame = CGRect(origin: .zero, size: size)
        (self.opacity, contentsScale) = (Float(opacity), scale)
        update(frame: frame, parameters: ProfileGiftDropParameters(geometry: SIMD4(Float(frame.width / 2), Float(frame.height / 2), Float(radius), Float(scale)), motion: .zero, pullSquash: .zero, tint: .zero, extra: .zero), stars: lights, symbol: nil)
    }

    func updateClub(in profile: LoomView, extendingTo backdrop: LoomView, mirror: LoomHostLayer, avatar: CGRect, night: CGFloat, pulse: ProfileOrbitPulse, fallback: PlatformColor, lights: [Float]) {
        let bounds = profile.bounds
        guard let window = profile.window, backdrop.window === window, backdrop.bounds.width > bounds.width, !backdrop.bounds.isEmpty else {
            mirror.isHidden = true
            updateClub(frame: bounds, avatar: avatar, night: night, pulse: pulse, fallback: fallback, lights: lights)
            return
        }
        let frame = profile.convert(backdrop.bounds, from: backdrop), offsetX = bounds.minX - frame.minX, offsetY = frame.maxY - bounds.maxY
        mirror.frame = backdrop.bounds
        updateClub(frame: frame, avatar: avatar.offsetBy(dx: offsetX, dy: offsetY), night: night, pulse: pulse, fallback: fallback, lights: ProfileGiftOrbitGeometry.moved(lights, x: offsetX, y: offsetY))
        mirror.isHidden = false
    }

    func hideClub() { guard !isHidden else { return }; isHidden = true; clear() }

    func updateClub(frame: CGRect, avatar: CGRect, night: CGFloat, pulse: ProfileOrbitPulse, fallback: PlatformColor, lights: [Float]) {
        isHidden = false
        let parameters = ProfileGiftDropParameters(
            geometry: SIMD4(Float(avatar.midX), Float(avatar.midY), Float(avatar.width / 2), 1),
            motion: SIMD4(Float(pulse.on * pulse.beat), Float(pulse.on * pulse.bass), 1, 0),
            pullSquash: SIMD4(Float(fallback.redComponent), Float(fallback.greenComponent), Float(fallback.blueComponent), 0),
            tint: .zero, extra: SIMD4(Float(night), 0, 0, 0))
        update(frame: frame, parameters: parameters, stars: lights, symbol: nil)
    }
}

private final class ProfileGiftLens {
    let layer: LoomHostLayer
    private let lens: PlatformGlassLens, map: any ProfileGiftDropSurface, mask: any ProfileGiftDropSurface
    private var amount: CGFloat = 0

    init?() {
        guard let map = PeerInfoUIHooks.shared.makeProfileGiftDropSurface(.lensMap),
              let mask = PeerInfoUIHooks.shared.makeProfileGiftDropSurface(.lensMask),
              let lens = Platform.current.glass.makeLens(map: map.layer, mask: mask.layer, blur: 0.5),
              let layer = lens.layer as? LoomHostLayer else { return nil }
        (self.map, self.mask, self.lens, self.layer) = (map, mask, lens, layer)
        map.contentsScale = 1
    }

    func update(center: CGPoint, bodyFrame: CGRect, parameters: ProfileGiftDropParameters) {
        let radius = CGFloat(parameters.geometry.z), scale = CGFloat(parameters.geometry.w)
        amount = ProfileGiftOrbitGeometry.lensAmount(radius: radius, current: amount)
        let frame = ProfileGiftOrbitGeometry.lensFrame(center: center, radius: radius, amount: amount)
        lens.update(frame: frame, amount: amount, scale: scale)
        var mapParameters = parameters
        mapParameters.geometry = SIMD4(Float(center.x - frame.minX), Float(center.y - frame.minY), mapParameters.geometry.z, 1)
        (mapParameters.tint.w, mapParameters.extra.z, mapParameters.extra.w) = (0.7, Float(amount), 1.47)
        map.update(frame: CGRect(origin: .zero, size: frame.size), parameters: mapParameters, stars: [], symbol: nil)
        mask.contentsScale = scale
        mask.update(frame: bodyFrame.offsetBy(dx: -frame.minX, dy: -frame.minY), parameters: parameters, stars: [], symbol: nil)
    }
}

final class ProfileGiftGlass {
    private let body: any ProfileGiftDropSurface, front: any ProfileGiftDropSurface, color: SIMD3<Float>
    private var lens: ProfileGiftLens? { willSet { lens?.layer.removeFromSuperlayer() } }
    private var symbol: AnyObject?, hasLens = false
    private let host = SimpleLayer(), foreground = SimpleLayer()
    var back: LoomHostLayer { host }
    var cover: LoomHostLayer { foreground }

    init?(tint: PlatformColor) {
        guard let body = PeerInfoUIHooks.shared.makeProfileGiftDropSurface(.body),
              let front = PeerInfoUIHooks.shared.makeProfileGiftDropSurface(.front) else { return nil }
        (self.body, self.front) = (body, front)
        let tint = tint.sRGB
        color = SIMD3<Float>(Float(tint.redComponent), Float(tint.greenComponent), Float(tint.blueComponent))
        if let layer = body.layer.appKitLayer { host.addSublayer(layer) }
        if let layer = front.layer.appKitLayer { foreground.addSublayer(layer) }
    }

    func setSymbol(_ image: LoomPixelImage) -> Bool {
        guard symbol == nil, let atlas = PeerInfoUIHooks.shared.makeProfileGiftSymbolAtlas(image) else { return false }
        symbol = atlas
        return true
    }

    func release() { body.clear(); front.clear(); lens = nil; hasLens = false }

    private func rasterOffset(scale: CGFloat) -> CGPoint {
        guard let parent = host.superlayer else { return .zero }
        var root = parent
        while let next = root.superlayer { root = next }
        let position = host.position
        let local = parent.convert(ProfileGiftOrbitGeometry.snapped(root.convert(position, from: parent), scale: scale), from: root)
        return CGPoint(x: local.x - position.x, y: local.y - position.y)
    }

    func update(radius: CGFloat, scale: CGFloat, time: Double, moment: ProfileOrbitMoment, stars: [Float], showsLens: Bool) {
        let rasterOffset = rasterOffset(scale: scale)
        let center = CGPoint(x: radius, y: radius)
        let pull = ProfileGiftOrbitGeometry.liquidPull(moment.pull, radius: radius, orbitRadius: moment.radius)
        let grow = min(max(moment.grow, 0), 1)
        let halfSide = ((radius * 1.22 + 1.2 * hypot(pull.width, pull.height) + 24) / 8).rounded(.up) * 8
        let frame = CGRect(x: center.x - halfSide + rasterOffset.x, y: center.y - halfSide + rasterOffset.y,
                           width: halfSide * 2, height: halfSide * 2)
        let parameters = ProfileGiftDropParameters(
            geometry: SIMD4<Float>(Float(halfSide - rasterOffset.x), Float(halfSide - rasterOffset.y), Float(radius), Float(scale)),
            motion: SIMD4<Float>(Float(time.truncatingRemainder(dividingBy: 3_600)), Float((time * 0.9).truncatingRemainder(dividingBy: 3_600)),
                                 Float(1.05 * (1 - 0.45 * grow) * moment.liquid), Float(0.08 * min(max(-moment.z / 100, 0), 1))),
            pullSquash: SIMD4<Float>(Float(pull.width), Float(pull.height), Float(moment.squash.width), Float(moment.squash.height)),
            tint: SIMD4<Float>(color.x, color.y, color.z, Float(1 + min(max(moment.grow, 0), 1.2))),
            extra: SIMD4<Float>(Float(min(moment.glow, 1.4)), symbol == nil ? 0 : 1, 0, 0)
        )
        body.contentsScale = scale
        front.contentsScale = scale
        body.update(frame: frame, parameters: parameters, stars: stars, symbol: symbol)
        front.update(frame: frame, parameters: parameters, stars: stars, symbol: symbol)

        if showsLens != hasLens {
            hasLens = showsLens
            lens = showsLens ? ProfileGiftLens() : nil
            if let layer = lens?.layer.appKitLayer { host.insertSublayer(layer, at: 0) }
        }
        lens?.update(center: center, bodyFrame: frame, parameters: parameters)
    }
}
