import Foundation; import LoomApp
import Colors
@_exported import enum LoomUI.LoomHostedKeyframes
@_exported import class LoomUI.LoomKeyframePlayer

public extension LoomKeyframePlayer {
    static let host = LoomKeyframePlayer(bundled: "ui.host.motion", bundle: .module)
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
