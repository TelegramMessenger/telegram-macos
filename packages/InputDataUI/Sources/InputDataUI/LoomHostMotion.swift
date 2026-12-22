import QuartzCore
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import LoomUI

public extension CAMediaTimingFunctionName {
    var loomMotionCurve: String { self == .easeInEaseOut ? "easeInOut" : rawValue }
}

public final class LoomHostMotion {
    public typealias Target = LoomKeyframePlayer.Target
    public static let host = LoomHostMotion("ui.host.motion", bundle: .module)
    private let player: LoomKeyframePlayer

    public init(_ id: String, bundle: Bundle) {
        #if DEBUG
        let document = try? LoomScreenSource.bundled(id: id, bundle: bundle).developmentDocument()
        #else
        let document = try? LoomScreenSource.bundled(id: id, bundle: bundle).bundledDocument()
        #endif
        player = LoomKeyframePlayer(document: document)
    }

    public static func visualPosition(of layer: CALayer?) -> CGPoint? {
        layer.map { CGPoint(x: $0.position.x + $0.transform.m41, y: $0.position.y + $0.transform.m42) }
    }

    public static func stop(on layer: CALayer?) {
        for key in layer?.animationKeys() ?? [] where key.hasPrefix("loom.mirror.") { layer?.removeAnimation(forKey: key) }
    }

    @discardableResult
    public func play(_ event: String, _ arguments: [Value] = [], _ targets: [Target], completion: (() -> Void)? = nil) -> Bool {
        player.play(event, arguments, targets, completion: completion)
    }
}

public final class LoomMotionPlan {
    private let runtime: LoomRuntime
    private let id: String
    private let tokens: [String]

    public init(_ id: String, bundle: Bundle, tokens: [String] = []) {
        guard let document = try? LoomScreenSource.bundled(id: id, bundle: bundle).bundledDocument() else { preconditionFailure("Missing motion document \(id)") }
        (self.id, self.tokens, self.runtime) = (id, tokens, LoomRuntime(document: document, libraries: .standard, trust: .app))
    }

    public func callAsFunction(_ event: String, _ arguments: Value...) -> LoomRecord {
        for token in tokens { runtime.set(token, LoomSkinHost.token(token, screen: id).map(Value.int) ?? .null) }
        guard runtime.handle(event, arguments), case let .record(result)? = runtime.value(of: "result") else { return LoomRecord() }
        return result
    }
}
