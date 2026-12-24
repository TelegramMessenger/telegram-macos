import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

public final class PremiumScene: LoomHostProvider {
    private static let documents = ["goldenStar": "star", "premiumStar": "star", "businessCoin": "star", "affiliateCoin": "star",
                                    "diamond": "diamond", "swirlStars": "particles", "fasterStars": "particles", "badgeStars": "particles"]
    private let screen: LoomEmbeddedScreen
    private let interactive: Bool
    private var applied: [Value] = []

    public var nativeHost: LoomHost { screen.view }
    public var hitPolicy: LoomNativeHitPolicy { interactive ? .view : .none }
    public var drawsOutsideFrame: Bool { true }

    static func look(_ image: String) -> (name: String, document: String)? {
        let name = image.split(separator: ":", maxSplits: 1).map(String.init)
        guard name.count == 2, name[0] == "scene" || name[0] == "premiumScene", let document = documents[name[1]] else { return nil }
        return (name[1], document)
    }

    public init?(_ element: Element, environment: LoomUIEnvironment, account: AnyObject) {
        guard let look = Self.look(element.style.image) else { return nil }
        let options = Self.options(element)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "scene.premium." + look.document, bundle: .module), environment: environment, account: account,
                                              frame: CGRect(origin: .zero, size: element.frame.size),
                                              state: ["look": .string(look.name), "replay": options["replay"] ?? .int(0), "canvas": options["canvasScale"] ?? .int(1),
                                                      "opened": .double(ProcessInfo.processInfo.systemUptime)], prefetchImages: false) else { return nil }
        self.screen = screen
        interactive = options["interactive"]?.isTruthy == true
        screen.view.layer?.zPosition = CGFloat(options["depth"]?.asDouble ?? 0)
        screen.view.setAccessibilityElement(false)
    }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        screen.view.isHidden = element.style.opacity == 0
        let backdrop = theme.colorOrNil(element.style.tint).flatMap(LoomColorHex.clampedSRGB)
        let next: [Value] = [.bool(element.style.value > 0), .string(backdrop ?? "#00000000"), Self.options(element)["effect"] ?? .null]
        guard next != applied else { return }
        applied = next
        screen.handle("show", next)
    }

    private static func options(_ element: Element) -> [String: Value] {
        guard case let .record(options) = element.style.playback else { return [:] }
        return Dictionary(uniqueKeysWithValues: options.map { ($0.key, $0.value) })
    }
}
