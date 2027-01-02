import Foundation
import InputDataUI
import LoomApp
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import TelegramRust

enum MapCamera {
    private static let (head, cell, most) = (12, 4, 1024)
    private static let names = ["level", "column", "row", "x", "y", "left", "right", "top", "bottom", "smallest", "largest"]

    private static func run(_ input: [Double], _ count: Int, _ call: ([Double], inout [Double]) -> UInt32) -> [Double]? {
        var output = [Double](repeating: 0, count: count)
        return call(input, &output) == TELEGRAM_RUST_DONE ? output : nil
    }

    static func tiles(_ arguments: [Value]) -> Value {
        guard let found = run(arguments.map { $0.asDouble ?? .nan }, head + cell * most, { telegram_map_tiles(0, $0, $0.count * 8, &$1, $1.count * 8) }) else { return .null }
        var answer = Dictionary(uniqueKeysWithValues: zip(names, found.prefix(names.count).map(Value.double)))
        answer["tiles"] = .list((0 ..< min(most, Int(found[head - 1]))).map { index in
            let tile = found[(head + index * cell)...].prefix(cell).map { $0 }
            return ["name": .string("\(Int(found[0]))/\(Int(tile[0]))/\(Int(tile[1]))"), "x": .double(tile[2]), "y": .double(tile[3])]
        })
        return .record(answer)
    }

    static func focus(_ place: PlatformCoordinate, span: Double, in size: CGSize) -> [Double]? {
        run([place.latitude, place.longitude, span, Double(size.width), Double(size.height)], 3) { telegram_map_focus(0, $0, $0.count * 8, &$1, $1.count * 8) }
    }

    static func place(_ place: PlatformCoordinate, meters: Double = 0) -> [String: Value]? {
        run([place.latitude, place.longitude, meters], 3) { telegram_map_place(0, $0, $0.count * 8, &$1, $1.count * 8) }.map { ["x": .double($0[0]), "y": .double($0[1]), "length": .double($0[2])] }
    }

    static func coordinate(x: Double, y: Double) -> PlatformCoordinate? {
        run([x, y], 2) { telegram_map_coordinate(0, $0, $0.count * 8, &$1, $1.count * 8) }.flatMap { PlatformCoordinate(latitude: $0[0], longitude: $0[1]) }
    }
}

final class MapLibrary: LoomBoundLibrary {
    init?(_ arguments: LoomScreenArguments) {}

    func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = screen.libraries ?? LoomLibraries([LoomTelegramLibraries.library("map")])
        libraries.implement("map.tiles", MapCamera.tiles)
        screen.libraries = libraries
    }
}

public final class MapPage: PlatformPreviewMap {
    private static let id = "location.map", locate = 15.0
    private static let document = try? LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument()

    let page: LoomApplicationPage
    private let pictures: MapPictures, location: PlatformLocation, source: Platform.MapTiles, timing: DesktopMapTiming
    private var pin: (pin: PlatformMapPin, coordinate: PlatformCoordinate)?, avatarRequest: PlatformObservation?, avatarScale: CGFloat = 0, pinNumber = 0
    private var user: PlatformLocationFix?, userRequest: PlatformObservation?, focusesUser: (span: Double, animated: Bool)?
    private var isDark = false, windowChange: PlatformObservation?

    public let host: PlatformHost
    public var onEvent: ((PlatformMapEvent) -> Void)?
    public private(set) var movesUnderPointer = false
    public var style = PlatformMapStyle.standard { didSet { if style != oldValue { reload() } } }
    public var showsUserLocation = false {
        didSet {
            guard showsUserLocation != oldValue else { return }
            (user, focusesUser) = (nil, nil)
            userRequest?.cancel()
            userRequest = nil
            showUser()
            if showsUserLocation { locate() }
        }
    }

    public init?(location: PlatformLocation, timing: DesktopMapTiming = .main, tiles: @escaping Platform.MapTiles) {
        guard let document = Self.document else { return nil }
        let libraries = LoomLibraries([LoomTelegramLibraries.library("map")])
        libraries.implement("map.tiles", MapCamera.tiles)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        pictures = MapPictures(timing)
        page = LoomApplicationPage(id: Self.id, document: document, context: context, initialState: [:], frame: .zero, images: pictures, trust: .app)
        guard let host = page.platformView as? PlatformHost else { return nil }
        (self.host, self.location, self.timing, source) = (host, location, timing, tiles)
        page.platformView.backgroundToken = "clear"
        page.onEvent = { [weak self] in self?.handle($0, $1) }
        reload()
        page.startSources()
        windowChange = host.observeHostWindow { [weak self] _ in self?.rescale() }
    }

    deinit { for observation in [windowChange, userRequest, avatarRequest] { observation?.cancel() } }

    private var scale: CGFloat { host.hostWindow?.backingScaleFactor ?? System.backingScale }

    private func handle(_ event: String, _ arguments: [Value]) {
        switch event {
        case "will":
            movesUnderPointer = arguments.first?.isTruthy == true
            if movesUnderPointer { focusesUser = nil }
            onEvent?(.regionWillChange)
        case "did":
            movesUnderPointer = false
            onEvent?(.regionDidChange)
        case "wanted":
            guard case let .list(tiles)? = arguments.first else { return }
            pictures.want(tiles.compactMap { if case let .record(tile) = $0 { tile["name"]?.asString } else { nil } })
        case "pin": pin?.pin.press?()
        default: break
        }
    }

    public func focus(_ coordinate: PlatformCoordinate?, span: Double, animated: Bool) {
        let place = coordinate ?? user.flatMap { PlatformCoordinate(latitude: $0.latitude, longitude: $0.longitude) }, size = host.bounds.size
        focusesUser = place == nil ? (span, animated) : nil
        guard let place, let view = MapCamera.focus(place, span: span, in: size) else { return }
        page.handle("focused", (view + [Double(size.width), Double(size.height)]).map(Value.double) + [.bool(animated)])
    }

    public func zoom(by factor: Double) {
        guard !host.bounds.isEmpty, factor.isFinite, factor > 0 else { return }
        focusesUser = nil
        page.handle("zoomedBy", [.double(1 / factor)])
    }

    public func coordinate(at point: CGPoint) -> PlatformCoordinate? {
        let size = host.bounds.size, down = host.isFlipped ? point.y : size.height - point.y
        guard case let .record(view)? = page.value(of: "view"), let x = view["x"]?.asDouble, let y = view["y"]?.asDouble, let side = view["side"]?.asDouble else { return nil }
        return MapCamera.coordinate(x: x + Double(point.x - size.width / 2) / side, y: y + Double(down - size.height / 2) / side)
    }

    public func setAccessibilityLabel(_ label: String) { page.platformView.setAccessibilityLabel(label) }
    public func roundCorners(_ radius: CGFloat) { page.set(["corner": .double(Double(radius))]) }

    public func setAppearance(isDark: Bool) {
        guard self.isDark != isDark else { return }
        self.isDark = isDark
        reload()
    }

    public func setPin(_ pin: PlatformMapPin, at coordinate: PlatformCoordinate) {
        let isSamePerson = self.pin.map { $0.coordinate != coordinate } ?? false
        if !isSamePerson { pictures.portrait = nil }
        self.pin = (pin, coordinate)
        loadAvatar()
    }

    private func loadAvatar() {
        avatarRequest?.cancel()
        (avatarRequest, avatarScale, pinNumber) = (nil, scale, pinNumber + 1)
        if case let .avatar(load?)? = pin?.pin.artwork {
            avatarRequest = load(avatarScale) { [weak self, pinNumber] image in
                guard let self, self.pinNumber == pinNumber else { return }
                self.pictures.portrait = image
                self.showPin()
            }
        } else { pictures.portrait = nil }
        showPin()
    }

    private func rescale() { if scale != avatarScale { loadAvatar() } }

    private func showPin() {
        guard let pin, var place = MapCamera.place(pin.coordinate) else { return }
        if case let .icon(image) = pin.pin.artwork { pictures.icon = image } else { pictures.icon = nil }
        place["icon"] = pictures.iconName.map(Value.string) ?? .null
        place["portrait"] = pictures.portraitName.map(Value.string) ?? .null
        place["label"] = pin.pin.accessibilityLabel.map(Value.string) ?? .null
        place["pressable"] = .bool(pin.pin.press != nil)
        page.set(["pin": .record(place)])
    }

    private func showUser() {
        let place = user.flatMap { fix in PlatformCoordinate(latitude: fix.latitude, longitude: fix.longitude).flatMap { MapCamera.place($0, meters: fix.accuracy) } }
        page.set(["user": place.map(Value.record) ?? .null])
    }

    private func reload() { page.set(["theme": .string(pictures.use(source(style, isDark) ?? source(.standard, isDark))), "dark": .bool(isDark)]) }

    private func locate() {
        userRequest = location.requestFix(accuracy: .street) { [weak self, deliver = timing.deliver] result in deliver { self?.located(result) } }
    }

    private func located(_ result: Result<PlatformLocationFix, PlatformLocationError>) {
        guard showsUserLocation else { return }
        switch result {
        case let .success(fix) where isNews(fix):
            user = fix
            showUser()
            onEvent?(.userLocation(fix))
            guard showsUserLocation else { return }
            if let focusesUser { focus(nil, span: focusesUser.span, animated: focusesUser.animated) }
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
}
