import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices

public final class PremiumScene: LoomSlotControl, LoomNativeAnimatedControl {
    private static let documents = ["goldenStar": "star", "premiumStar": "star", "businessCoin": "star", "affiliateCoin": "star",
                                    "diamond": "diamond", "swirlStars": "particles", "fasterStars": "particles", "badgeStars": "particles"]
    fileprivate let screen: LoomEmbeddedScreen
    private let interactive: Bool
    private var applied: [Value] = []
    private var playback: [String: Value] = [:]
    public var onEvent: ((String) -> Void)?

    public var nativeHost: LoomHost { screen.platformView }
    fileprivate var width: CGFloat? { playback["width"]?.asDouble.map { CGFloat($0) } }
    public var hitPolicy: LoomNativeHitPolicy { interactive ? .view : .none }
    public var drawsOutsideFrame: Bool { true }
    public var followsAncestorOpacity: Bool { playback["mode"] != nil }
    public var followsAncestorMotion: Bool { playback["mode"] != nil }

    static func look(_ image: String) -> (name: String, document: String)? {
        let name = image.split(separator: ":", maxSplits: 1).map(String.init)
        guard name.count == 2, name[0] == "scene" || name[0] == "premiumScene", let document = documents[name[1]] else { return nil }
        return (name[1], document)
    }

    public convenience init?(_ element: any LoomMediaSlot, environment: LoomUIEnvironment, account: AnyObject) {
        guard let look = Self.look(element.image) else { return nil }
        self.init(look.name, document: look.document, element: element, environment: environment, account: account)
    }

    public init?(_ name: String, document: String, element: any LoomMediaSlot, environment: LoomUIEnvironment, account: AnyObject) {
        let options = Self.options(element)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "scene.premium." + document, bundle: .module), environment: environment, account: account,
                                              frame: CGRect(origin: .zero, size: element.frame.size),
                                              state: ["look": .string(name), "playback": .record(LoomRecord(options)), "replay": options["replay"] ?? .int(0), "canvas": options["canvasScale"] ?? .int(1),
                                                      "opened": .double(LoomHostClock.now)], prefetchImages: false) else { return nil }
        self.screen = screen
        playback = options
        interactive = options["interactive"]?.isTruthy == true
        screen.platformView.layer?.zPosition = CGFloat(options["depth"]?.asDouble ?? 0)
        screen.platformView.setAccessibilityElement(false)
        screen.onEvent = { [weak self] name, _ in self?.onEvent?(name) }
    }

    public var motion: Value { screen.slotValue("m") ?? .null }

    public func fly(width: Double, speed: Double, cool: Bool) {
        if playback["mode"] != "transfer" {
            playback = ["mode": "transfer"]
            screen.handle("playback", [.record(LoomRecord(playback))])
        }
        apply(["width": width, "speed": speed, "cool": cool ? 1 : 0])
    }

    public func updateSlot(_ element: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        screen.platformView.isHidden = element.opacity == 0
        let backdrop = theme.colorOrNil(element.tint).flatMap(LoomColorHex.clampedSRGB)
        let options = Self.options(element)
        if options != playback {
            playback = options
            screen.handle("playback", [.record(LoomRecord(options))])
        }
        let next: [Value] = [.bool(element.value > 0), .string(backdrop ?? "#00000000"), options["effect"] ?? .null]
        guard next != applied else { return }
        applied = next
        screen.handle("show", next)
    }

    public func apply(_ values: [String: Double]) {
        screen.handle("values", [.record(LoomRecord(values.mapValues(Value.double)))])
    }

    public func handle(event name: String, arguments: [Value]) {
        screen.handle("keyEvent", [.string(name)] + arguments)
        onEvent?(name)
    }

    private static func options(_ element: any LoomMediaSlot) -> [String: Value] {
        guard case let .record(options) = element.playback else { return [:] }
        return Dictionary(uniqueKeysWithValues: options.map { ($0.key, $0.value) })
    }
}

public protocol DiamondFlightReceiver: AnyObject {
    func prepare(id: String)
    func receive(id: String, source: DiamondFlight?) -> Bool
}

public final class DiamondFlight {
    public let scene: PremiumScene
    public let view: any LoomPageView
    public private(set) weak var window: PlatformWindow?
    public let center: CGPoint
    public let width: CGFloat

    public init?(_ scene: PremiumScene) {
        let view = scene.screen.platformView, bounds = view.bounds
        guard let window = view.hostWindow, let side = scene.width else { return nil }
        let left = view.point(CGPoint(x: bounds.midX - side / 2, y: bounds.midY), toHost: nil)
        let right = view.point(CGPoint(x: bounds.midX + side / 2, y: bounds.midY), toHost: nil)
        (self.scene, self.view, self.window) = (scene, view, window)
        center = view.point(CGPoint(x: bounds.midX, y: bounds.midY), toHost: nil)
        width = hypot(right.x - left.x, right.y - left.y)
    }

    public func discard() { view.removeFromSuperview() }
}
