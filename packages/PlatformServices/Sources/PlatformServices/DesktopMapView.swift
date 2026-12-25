import Foundation

public struct DesktopMapScene {
    public struct Piece {
        public let image: PlatformImage, frame: CGRect
    }

    public enum Pin {
        case icon(PlatformImage, CGRect), avatar(PlatformImage?, CGRect)
        public var frame: CGRect { switch self { case let .icon(_, frame), let .avatar(_, frame): return frame } }
    }

    public let pieces: [Piece], pin: Pin?, pinLabel: String?, user: CGPoint?, userRadius: CGFloat
}

public protocol DesktopMapSurface: AnyObject {
    var host: PlatformHost { get }
    var scale: CGFloat { get }
    var onInput: ((_ event: PlatformInputEvent, _ point: CGPoint) -> Void)? { get set }
    var onMagnify: ((_ change: CGFloat, _ point: CGPoint) -> Void)? { get set }
    var onPressPin: (() -> Void)? { get set }
    var onScaleChange: (() -> Void)? { get set }
    func show(_ scene: DesktopMapScene)
    func setAccessibilityLabel(_ label: String)
    func setAppearance(isDark: Bool)
    func roundCorners(_ radius: CGFloat)
}

public extension Platform {
    static var mapSurface: (() -> DesktopMapSurface)?
    static var mapTiles: DesktopMapView.Tiles = { _, _ in nil }
}

public extension PlatformServicing {
    private var desktopMap: DesktopMapView? { Platform.mapSurface.map { DesktopMapView($0(), location: Platform.current.location, tiles: Platform.mapTiles) } }

    func makeMapView(accessibilityLabel: String) -> PlatformMapView? {
        let map = desktopMap
        map?.setAccessibilityLabel(accessibilityLabel)
        return map
    }

    func makePreviewMap(showsPitchControl: Bool, showsBuildings: Bool) -> PlatformPreviewMap? {
        let map = desktopMap
        map?.showsUserLocation = true
        return map
    }
}

public final class DesktopMapView: PlatformPreviewMap {
    public typealias Tiles = (_ style: PlatformMapStyle, _ isDark: Bool) -> DesktopMapTileTransport?
    private enum Gesture { case press(at: CGPoint, last: CGPoint, onPin: Bool), drag(last: CGPoint), scroll }

    private static let (glide, settle, locate) = (0.3, 0.2, 15.0), slack: CGFloat = 4

    private let surface: DesktopMapSurface, location: PlatformLocation, source: Tiles, timing: DesktopMapTiming
    private var tiles: DesktopMapTiles?, camera = DesktopMapCamera(), size = CGSize()
    private var pin: (pin: PlatformMapPin, coordinate: PlatformCoordinate)?, avatar: PlatformImage?, avatarRequest: PlatformObservation?, avatarScale: CGFloat = 0, pinNumber = 0
    private var user: PlatformLocationFix?, userRequest: PlatformObservation?, focusesUser: (span: Double, animated: Bool)?
    private var gesture: Gesture?, isHandling = false, isChanging = false, isDark = false
    private var motion: (from: DesktopMapCamera, to: DesktopMapCamera, start: Double)?, timer: PlatformObservation?, layout: PlatformObservation?

    public var onEvent: ((PlatformMapEvent) -> Void)?
    public var host: PlatformHost { surface.host }
    public var movesUnderPointer: Bool { isHandling || gesture != nil }
    public var style = PlatformMapStyle.standard { didSet { if style != oldValue { reload() } } }
    public var showsUserLocation = false {
        didSet {
            guard showsUserLocation != oldValue else { return }
            (user, focusesUser) = (nil, nil)
            userRequest?.cancel()
            userRequest = nil
            if showsUserLocation { locate() } else { show() }
        }
    }

    public init(_ surface: DesktopMapSurface, location: PlatformLocation, timing: DesktopMapTiming = .main, tiles: @escaping Tiles) {
        (self.surface, self.location, self.timing, source) = (surface, location, timing, tiles)
        reload()
        surface.onInput = { [weak self] in self?.handle($0, self?.flipped($1) ?? $1) }
        surface.onMagnify = { [weak self] in self?.magnify($0, self?.flipped($1) ?? $1) }
        surface.onPressPin = { [weak self] in self?.pin?.pin.press?() }
        surface.onScaleChange = { [weak self] in self?.rescale() }
        layout = surface.host.observeLayout { [weak self] in self?.resize() }
        resize()
    }

    deinit {
        for observation in [layout, timer, userRequest, avatarRequest] { observation?.cancel() }
        tiles?.stop()
    }

    public func focus(_ coordinate: PlatformCoordinate?, span: Double, animated: Bool) {
        let place = coordinate ?? user.flatMap { PlatformCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
        focusesUser = place == nil ? (span, animated) : nil
        guard let place, span.isFinite, span > 0 else { return }
        resize()
        move(to: DesktopMapCamera(place, span: span, in: size), animated: animated)
    }

    public func zoom(by factor: Double) {
        guard size.width > 0, size.height > 0, factor.isFinite, factor > 0 else { return }
        focusesUser = nil
        move(to: (motion?.to ?? camera).zoomed(by: -log2(factor), around: CGPoint(x: size.width / 2, y: size.height / 2), in: size), animated: true)
    }

    public func coordinate(at point: CGPoint) -> PlatformCoordinate? { camera.coordinate(at: flipped(point), in: size) }

    public func setAccessibilityLabel(_ label: String) { surface.setAccessibilityLabel(label) }
    public func roundCorners(_ radius: CGFloat) { surface.roundCorners(radius) }

    public func setAppearance(isDark: Bool) {
        surface.setAppearance(isDark: isDark)
        guard self.isDark != isDark else { return }
        self.isDark = isDark
        reload()
    }

    public func setPin(_ pin: PlatformMapPin, at coordinate: PlatformCoordinate) {
        let isSamePerson = self.pin.map { $0.coordinate != coordinate } ?? false
        if !isSamePerson { avatar = nil }
        self.pin = (pin, coordinate)
        loadAvatar()
        show()
    }

    private func loadAvatar() {
        avatarRequest?.cancel()
        (avatarRequest, avatarScale, pinNumber) = (nil, surface.scale, pinNumber + 1)
        guard case let .avatar(load?)? = pin?.pin.artwork else {
            avatar = nil
            return
        }
        avatarRequest = load(avatarScale) { [weak self, pinNumber] image in
            guard let self, self.pinNumber == pinNumber else { return }
            self.avatar = image
            self.show()
        }
    }

    private func rescale() {
        if surface.scale != avatarScale { loadAvatar() }
        show()
    }

    private func flipped(_ point: CGPoint) -> CGPoint { surface.host.isFlipped ? point : CGPoint(x: point.x, y: size.height - point.y) }

    private func reload() {
        tiles?.stop()
        tiles = (source(style, isDark) ?? source(.standard, isDark)).map { DesktopMapTiles($0, timing: timing) }
        tiles?.onChange = { [weak self] in self?.show() }
        show()
    }

    private func resize() {
        let next = surface.host.bounds.size
        guard !NSEqualSizes(next, size) else { return }
        size = next
        camera = camera.kept(in: size)
        if let (from, to, start) = motion { motion = (from.kept(in: size), to.kept(in: size), start) }
        show()
    }

    private func begin() {
        if isChanging { end() }
        isChanging = true
        onEvent?(.regionWillChange)
    }

    private func end() {
        guard isChanging else { return }
        isChanging = false
        onEvent?(.regionDidChange)
    }

    private func stopMotion() {
        timer?.cancel()
        (timer, motion) = (nil, nil)
    }

    private func move(to target: DesktopMapCamera, animated: Bool) {
        stopMotion()
        gesture = nil
        begin()
        let near = max(exp2(-camera.zoom), exp2(-target.zoom)) * 4 * Double(max(size.width, size.height)) / DesktopMapCamera.tileSide
        guard animated, abs(DesktopMapCamera.nearest(target.x - camera.x)) < near, abs(target.y - camera.y) < near else {
            camera = target
            show()
            return end()
        }
        motion = (camera, target, timing.now())
        step()
    }

    private func step() {
        guard let motion else { return }
        let time = min(1, max(0, (timing.now() - motion.start) / Self.glide)), eased = time * time * (3 - 2 * time)
        camera = time < 1 ? motion.from.between(motion.to, eased).kept(in: size) : motion.to
        show()
        if time < 1 {
            timer = timing.after(1.0 / 60) { [weak self] in self?.step() }
        } else {
            stopMotion()
            end()
        }
    }

    private func isOnPin(_ point: CGPoint) -> Bool { pinFrame?.covers(point) == true }

    private func handle(_ event: PlatformInputEvent, _ point: CGPoint) {
        isHandling = true
        defer { isHandling = false }
        switch event.kind {
        case .mouseDown:
            if motion != nil || gesture != nil { stopMotion(); show(); end() }
            let onPin = isOnPin(point) && pin?.pin.press != nil
            gesture = .press(at: point, last: point, onPin: onPin)
            if event.clickCount == 2, !onPin { zoom(around: point) }
        case .mouseMoved:
            if case .drag? = gesture { end() }
            if case .scroll? = gesture {} else { gesture = nil }
        case .mouseDragged:
            switch gesture {
            case let .press(start, last, onPin)?:
                guard hypot(point.x - start.x, point.y - start.y) >= Self.slack else { return gesture = .press(at: start, last: point, onPin: onPin) }
                gesture = .drag(last: point)
                begin()
                pan(CGPoint(x: point.x - last.x, y: point.y - last.y))
            case let .drag(last)?:
                gesture = .drag(last: point)
                pan(CGPoint(x: point.x - last.x, y: point.y - last.y))
            default: break
            }
        case .mouseUp:
            let finished = gesture
            if case .scroll? = finished { return }
            gesture = nil
            switch finished {
            case .drag?: end()
            case .press(_, _, true)? where isOnPin(point): pin?.pin.press?()
            default: break
            }
        case .scroll: scroll(event, point)
        default: break
        }
    }

    private func zoom(around point: CGPoint) {
        focusesUser = nil
        move(to: camera.zoomed(by: 1, around: point, in: size), animated: true)
    }

    private func pan(_ offset: CGPoint) {
        focusesUser = nil
        camera = camera.moved(by: offset, in: size)
        show()
    }

    private func scroll(_ event: PlatformInputEvent, _ point: CGPoint) {
        let (dx, dy) = (event.scrollingDeltaX, event.scrollingDeltaY), pans = event.hasPreciseScrollingDeltas && event.modifiers.isDisjoint(with: [.control, .command])
        switch gesture { case .press?, .drag?: return; default: break }
        if dx != 0 || dy != 0 {
            startScroll()
            if pans { pan(CGPoint(x: dx, y: dy)) } else { zoom(by: event.hasPreciseScrollingDeltas ? Double(dy) * 0.01 : max(-1, min(1, Double(dy) * 0.5)), at: point) }
        }
        settleScroll()
    }

    private func magnify(_ change: CGFloat, _ point: CGPoint) {
        switch gesture { case .press?, .drag?: return; default: break }
        guard change.isFinite, change > -1, change != 0 else { return }
        isHandling = true
        defer { isHandling = false }
        startScroll()
        zoom(by: log2(1 + Double(change)), at: point)
        settleScroll()
    }

    private func zoom(by change: Double, at point: CGPoint) {
        focusesUser = nil
        camera = camera.zoomed(by: change, around: point, in: size)
        show()
    }

    private func startScroll() {
        if motion != nil { stopMotion(); end() }
        guard gesture == nil else { return }
        gesture = .scroll
        begin()
    }

    private func settleScroll() {
        guard case .scroll? = gesture else { return }
        timer?.cancel()
        timer = timing.after(Self.settle) { [weak self] in
            guard let self, case .scroll? = self.gesture else { return }
            self.gesture = nil
            self.end()
        }
    }

    private func locate() {
        userRequest = location.requestFix(accuracy: .street) { [weak self, deliver = timing.deliver] result in deliver { self?.located(result) } }
    }

    private func located(_ result: Result<PlatformLocationFix, PlatformLocationError>) {
        guard showsUserLocation else { return }
        switch result {
        case let .success(fix) where isNews(fix):
            user = fix
            onEvent?(.userLocation(fix))
            guard showsUserLocation else { return }
            if let focusesUser { focus(nil, span: focusesUser.span, animated: focusesUser.animated) } else { show() }
        case .success, .failure(.unavailable): break
        case .failure:
            onEvent?(.locationDenied)
            return
        }
        userRequest = timing.after(Self.locate) { [weak self] in self?.locate() }
    }

    private func isNews(_ fix: PlatformLocationFix) -> Bool {
        guard let user, let old = PlatformCoordinate(latitude: user.latitude, longitude: user.longitude), let new = PlatformCoordinate(latitude: fix.latitude, longitude: fix.longitude) else { return true }
        return old.distance(to: new) > user.accuracy || fix.accuracy <= user.accuracy / 2 && fix.accuracy < user.accuracy
    }

    private var pinFrame: CGRect? { pin.map { frame(of: $0.pin, at: camera.point(of: $0.coordinate, in: size)) } }

    private func frame(of pin: PlatformMapPin, at point: CGPoint) -> CGRect {
        switch pin.artwork {
        case .icon: return NSMakeRect(point.x - 20, point.y - 46, 40, 46)
        case .avatar: return NSMakeRect(point.x - 21, point.y - 21, 42, 42)
        }
    }

    private func show() {
        guard size.width > 0, size.height > 0 else { return }
        let visible = camera.tiles(in: size)
        tiles?.request((motion?.to ?? camera).tiles(in: size).map(\.tile))
        let place = pinFrame.flatMap { frame -> DesktopMapScene.Pin? in
            guard let pin else { return nil }
            if case let .icon(image) = pin.pin.artwork { return .icon(image, frame) }
            return .avatar(avatar, frame)
        }
        let me = user.flatMap { fix in PlatformCoordinate(latitude: fix.latitude, longitude: fix.longitude).map { (camera.point(of: $0, in: size), fix) } }
        surface.show(DesktopMapScene(pieces: tiles.map { pieces(visible, $0) } ?? [], pin: place, pinLabel: pin?.pin.accessibilityLabel, user: me?.0,
                                     userRadius: me.map { CGFloat($0.1.accuracy * camera.side / (40_075_016.7 * max(0.01, cos($0.1.latitude * .pi / 180)))) } ?? 0))
    }

    private func pieces(_ visible: [(tile: DesktopMapTile, frame: CGRect)], _ tiles: DesktopMapTiles) -> [DesktopMapScene.Piece] {
        var (under, over): ([(zoom: Int, piece: DesktopMapScene.Piece)], [DesktopMapScene.Piece]) = ([], [])
        var placed: Set<[Int]> = []
        for (tile, frame) in visible {
            if let image = tiles.image(tile) { over.append(DesktopMapScene.Piece(image: image, frame: frame)); continue }
            for level in stride(from: tile.zoom - 1, through: max(0, tile.zoom - 6), by: -1) {
                let steps = 1 << (tile.zoom - level), wide = DesktopMapTile(zoom: level, x: tile.x / steps, y: tile.y / steps)
                guard let image = tiles.image(wide) else { continue }
                let whole = NSMakeRect(frame.origin.x - CGFloat(tile.x % steps) * frame.size.width, frame.origin.y - CGFloat(tile.y % steps) * frame.size.height, frame.size.width * CGFloat(steps), frame.size.height * CGFloat(steps))
                if placed.insert([level, wide.x, wide.y, Int((NSMidX(whole) / whole.size.width).rounded(.down))]).inserted { under.append((level, DesktopMapScene.Piece(image: image, frame: whole))) }
                break
            }
            for part in 0 ..< 4 {
                let (column, row) = (part % 2, part / 2)
                guard let image = tiles.image(DesktopMapTile(zoom: tile.zoom + 1, x: tile.x * 2 + column, y: tile.y * 2 + row)) else { continue }
                under.append((tile.zoom + 1, DesktopMapScene.Piece(image: image, frame: NSMakeRect(frame.origin.x + CGFloat(column) * frame.size.width / 2, frame.origin.y + CGFloat(row) * frame.size.height / 2, frame.size.width / 2, frame.size.height / 2))))
            }
        }
        return under.sorted { $0.zoom < $1.zoom }.map(\.piece) + over
    }
}
