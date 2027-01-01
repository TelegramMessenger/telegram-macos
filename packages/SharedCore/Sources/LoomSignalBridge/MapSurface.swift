import Colors
import Foundation
import LoomApp; import LoomCore
import LoomUI
import PlatformServices

final class MapSurface: DesktopMapSurface {
    private static let locationBlue = PlatformColor(0x007aff)

    private let page = MapSurface.makePage(), pin = MapSurface.makePage(), slot = LoomLayerSlot()
    private let picture = SimpleLayer(), tiles = SimpleLayer(), accuracy = MapSurface.disc(locationBlue.withAlphaComponent(0.15)), user = MapSurface.disc(.white, CGRect(x: 0, y: 0, width: 22, height: 22))
    private let icon = SimpleLayer(), portrait = SimpleLayer(), face = MapSurface.disc(nil, CGRect(x: 1, y: 1, width: 40, height: 40))
    private var shown: [LoomPixelImage?] = []

    var onInput: ((_ event: PlatformInputEvent, _ point: CGPoint) -> Void)?
    var onMagnify: ((_ change: CGFloat, _ point: CGPoint) -> Void)?
    var onPressPin: (() -> Void)?
    var onScaleChange: (() -> Void)?
    private var view: any LoomPageView { page.platformView }
    private var pinView: any LoomPageView { pin.platformView }
    var host: PlatformHost { (view as LoomHost) as! PlatformHost }
    var scale: CGFloat { view.window?.backingScaleFactor ?? System.backingScale }

    private static func makePage() -> LoomApplicationPage {
        let page = LoomApplicationPage(id: "map.surface", document: Document(nodes: [Node(kind: .spacer)]), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: .zero, trust: .app)
        page.startSources()
        page.platformView.backgroundToken = "clear"
        return page
    }

    private static func ink(_ color: PlatformColor) -> LoomColor { .loomSRGB(red: color.sRGB.redComponent, green: color.sRGB.greenComponent, blue: color.sRGB.blueComponent, alpha: color.alpha) }
    private static func disc(_ color: PlatformColor?, _ frame: CGRect = .zero) -> SimpleLayer {
        let disc = SimpleLayer(), mask = SimpleLayer()
        (mask.name, mask.backgroundColor, disc.mask, disc.backgroundColor) = (LoomKeyframeMirrorSampling.maskName, ink(.white), mask, color.map(ink))
        place(disc, frame)
        return disc
    }

    private static func place(_ disc: SimpleLayer, _ frame: CGRect) {
        disc.frame = frame
        disc.mask?.frame = disc.bounds
        disc.mask?.cornerRadius = frame.width / 2
    }

    private static func pixels(_ image: PlatformImage?) -> LoomPixelImage? { image.flatMap { Platform.current.textStyles.native($0) }.map { $0 as! LoomPixelImage } }

    init() {
        user.addSublayer(Self.disc(Self.locationBlue, CGRect(x: 3, y: 3, width: 16, height: 16)))
        let ring = CGRect(x: 0, y: 0, width: 42, height: 42), shade = LoomMenuShadowLayer(radius: 2.5, opacity: 0.3)
        shade.update(roundedRect: ring, cornerRadius: 21)
        for part in [shade, Self.disc(.white, ring), face] { portrait.addSublayer(part) }
        picture.masksToBounds = true
        for part in [tiles, accuracy, user, icon, portrait] { picture.addSublayer(part) }
        slot.view.layer?.addSublayer(picture)
        for part in [slot.view, pinView] { view.addSubview(part) }
        pinView.isHidden = true
        pinView.allowsHitTest = { _ in false }
        Hosts.current.setAccessibility(pinView, role: .button, actions: nil)
        #if !os(macOS) || LOOM_PORTABLE
        (pinView as? LoomView)?.hostAccessibilityIsElement = { true }
        (pinView as? LoomView)?.accessibility.press = { [weak self] in
            self?.onPressPin?()
            return self?.onPressPin != nil
        }
        #endif
        view.onHostLayout = { [weak self] in self?.layout() }
        view.onWindowChange = { [weak self] _ in self?.onScaleChange?() }
        view.onHostPrimaryPointer = { [weak self] in self?.pass($0, at: $1) ?? false }
        view.onHostScrollWheel = { [weak self] event in self.map { $0.pass(event, at: $0.view.convert(event.locationInWindow, from: nil)) } ?? false }
        view.onHostMagnify = { [weak self] event in
            guard let self, let onMagnify else { return false }
            onMagnify(event.magnification, view.convert(event.locationInWindow, from: nil))
            return true
        }
        setAppearance(isDark: false)
    }

    private func layout() {
        slot.view.frame = view.bounds
        picture.frame = view.bounds
    }

    private func pass(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        guard let onInput, let event = event.platformEvent else { return false }
        onInput(event, point)
        return true
    }

    func setAccessibilityLabel(_ label: String) { view.setAccessibilityLabel(label) }
    func setAppearance(isDark: Bool) { picture.backgroundColor = Self.ink(PlatformColor(isDark ? 0x2c2c2e : 0xf4f4f4)) }
    func roundCorners(_ radius: CGFloat) { picture.cornerRadius = radius }

    func show(_ scene: DesktopMapScene) {
        showTiles(scene.pieces)
        for part in [accuracy, user] { part.isHidden = scene.user == nil }
        if let place = scene.user {
            Self.place(accuracy, CGRect(origin: place, size: .zero).insetBy(dx: -scene.userRadius, dy: -scene.userRadius))
            user.position = place
        }
        showPin(scene.pin, label: scene.pinLabel)
    }

    private func showTiles(_ pieces: [DesktopMapScene.Piece]) {
        while shown.count < pieces.count {
            tiles.addSublayer(SimpleLayer())
            shown.append(nil)
        }
        for (index, layer) in (tiles.sublayers ?? []).enumerated() {
            let piece = pieces.indices.contains(index) ? pieces[index] : nil, image = Self.pixels(piece?.image)
            layer.isHidden = piece == nil
            if shown[index] !== image { (shown[index], layer.contents) = (image, image) }
            piece.map { layer.frame = onPixels($0.frame) }
        }
    }

    private func onPixels(_ frame: CGRect) -> CGRect {
        let scale = scale, left = (frame.minX * scale).rounded() / scale, top = (frame.minY * scale).rounded() / scale
        return CGRect(x: left, y: top, width: (frame.maxX * scale).rounded() / scale - left, height: (frame.maxY * scale).rounded() / scale - top)
    }

    private func showPin(_ pin: DesktopMapScene.Pin?, label: String?) {
        (icon.isHidden, portrait.isHidden, pinView.isHidden) = (true, true, pin == nil)
        pinView.setAccessibilityLabel(label)
        guard let pin else { return }
        pinView.frame = pin.frame
        switch pin {
        case let .icon(image, frame): (icon.contents, icon.frame, icon.isHidden) = (Self.pixels(image), frame, false)
        case let .avatar(image, frame): (face.contents, portrait.frame, portrait.isHidden) = (Self.pixels(image), frame, false)
        }
    }
}
