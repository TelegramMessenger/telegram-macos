import Foundation; import LoomApp
import Colors
@_exported import enum LoomUI.LoomHostedKeyframes
@_exported import class LoomUI.LoomKeyframePlayer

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

    @discardableResult
    public func play(_ event: String, _ arguments: [Value] = [], _ targets: [Target], completion: (() -> Void)? = nil) -> Bool {
        player.play(event, arguments, targets, completion: completion)
    }
}

public final class LoomMotionPlan {
    private let runtime: Rules
    private let id: String
    private let tokens: [String]

    public init(_ id: String, bundle: Bundle, tokens: [String] = []) {
        guard let document = try? LoomScreenSource.bundled(id: id, bundle: bundle).bundledDocument() else { preconditionFailure("Missing motion document \(id)") }
        (self.id, self.tokens, self.runtime) = (id, tokens, Rules(document: document, libraries: .standard, trust: .app))
    }

    public func callAsFunction(_ event: String, _ arguments: Value...) -> LoomRecord {
        for token in tokens { runtime.set(token, LoomSkinHost.token(token, screen: id).map(Value.int) ?? .null) }
        guard case let .record(result)? = runtime.run(event, arguments, reading: "result") else { return LoomRecord() }
        return result
    }
}
