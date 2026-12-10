import CoreGraphics
import Foundation
import LoomAssetWire
import LoomCore
import LoomModelPayload

public struct LoomPluginBudget: Equatable {
    public let sourceBytes: Int
    public let packageBytes: Int
    public let nodes: Int
    public let expressions: Int
    public let actions: Int
    public let sources: Int
    public let stateSlots: Int
    public let documentBytes: Int
    public let modelAssets: Int
    public let modelClips: Int
    public let audioAssets: Int
    public let audioBytes: Int
    public let decodedAudioBytes: Int
    public let assetHashes: Int

    public static let initial = LoomPluginBudget(
        sourceBytes: 64 << 10, packageBytes: 8 << 20, nodes: 1024, expressions: 4096, actions: 512, sources: 32, stateSlots: 256,
        documentBytes: 1 << 20, modelAssets: 16, modelClips: 32, audioAssets: 32, audioBytes: 6 << 20, decodedAudioBytes: 48 << 20, assetHashes: 64)
    public static let doubled = LoomPluginBudget(
        sourceBytes: LoomAssetArchivePayload.maximumSourceBytes, packageBytes: LoomAssetArchivePayload.maximumInputBytes,
        nodes: 2048, expressions: 8192, actions: 1024, sources: 64, stateSlots: 512, documentBytes: 2 << 20, modelAssets: 32,
        modelClips: ModelPreviewLimits.plugin.maxAnimationClips, audioAssets: 64, audioBytes: 12 << 20, decodedAudioBytes: 96 << 20, assetHashes: 128)

    public static func engine(_ version: LoomPluginVersion) -> LoomPluginBudget {
        version < LoomPluginEngine.characters ? .initial : .doubled
    }

    public func overrun(_ document: Document) -> String? {
        let counts = [("nodes", document.nodes.count, nodes), ("expressions", document.exprs.count, expressions), ("actions", document.actions.count, actions),
                      ("sources", document.sources.count, sources), ("state slots", document.state.count, stateSlots)]
        return counts.first { $0.1 > $0.2 }.map { "\($0.1) \($0.0) (limit \($0.2))" }
    }

    func admit(files: [String: Data]) throws {
        let total = files.values.reduce(0) { $0 + $1.count }
        if total > packageBytes {
            throw refusal("The package holds \(total) bytes (limit \(packageBytes))", fitsDoubled: total <= Self.doubled.packageBytes)
        }
        for (path, data) in files.sorted(by: { $0.key < $1.key }) where !path.hasPrefix("assets/") && path != "signature.json" && data.count > sourceBytes {
            throw refusal("\(path) is \(data.count) bytes (limit \(sourceBytes) per file outside assets/)", fitsDoubled: data.count <= Self.doubled.sourceBytes)
        }
    }

    func refusal(_ problem: String, fitsDoubled: Bool) -> LoomPluginError {
        guard self != Self.doubled, fitsDoubled else { return .budget(problem) }
        let version = LoomPluginEngine.characters
        return .budget("\(problem) before engine \(version). Set \"minimumEngineVersion\": \"\(version)\" for twice the room; older Telegram versions then refuse the plugin with \"Update Telegram\".")
    }
}

public enum LoomPluginLimits {
    public static let liveElements = 4096
    public static let accessoryLiveElements = 128
    public static let documents = 32
    public static let extensions = 32
    public static let telegramResponseBytes = 4 * 1024 * 1024
    public static let telegramRetainedBytes = 8 * 1024 * 1024
    public static let hostImagePixelDimension = 256
    public static let imagePixelsPerView = 4 * 1024 * 1024
    public static let assetImageBytes = 2 * 1024 * 1024
    public static let assetImagePixelDimension = 2048
    public static let stateBytes = 8 * 1024 * 1024
    #if DEBUG
    static let latencyScale: Double = 4
    #else
    static let latencyScale: Double = 1
    #endif
    public static let slowUpdateMilliseconds: Double = 33 * latencyScale
    public static let slowUpdatesInARow = 5
    public static let maxUpdateMilliseconds: Double = 500 * latencyScale
    public static let maxStrictUpdateMilliseconds: Double = 100 * latencyScale
    public static let overlayEntries = 4
    public static let chatHeaderScope = 32
    public static let overlaysPerTarget = 2
    public static let overlayLiveElements = 256
    public static let overlayEmitters = 4
    public static let overlayEmitterCells = 4
    public static let overlayParticles = 500
    public static let overlayParticleBirthRate = 60.0
    public static let overlayParticleLifetime = 12.0
    public static let overlayParticleLifetimeRange = 4.0
    public static let overlayParticleSize = 48.0
    public static let overlayParticleScale = 4.0
    public static let overlayShaders = 2
    public static let overlayScenes = 1
    public static let overlayInteractiveSide: CGFloat = 360
    public static let overlayInteractiveCoverage: CGFloat = 0.25
    public static let overlayInteractiveOpacity: Float = 0.5
    public static let overlayPayloadFields = 8
    public static let overlayPayloadTextBytes = 256
    public static let overlaySignalsPerSecond = 4
    public static let rememberedKeys = 8
    public static let rememberedValueBytes = 512
    public static let overlaySignalBytes = 4 * 1024
    public static let snapshotPixelDimension = 2048
    public static let snapshotPreviewDimension = 640
    public static let snapshotRenderPixels = 8 * 1024 * 1024
    public static let snapshotScale: ClosedRange<Double> = 1...3
    public static let snapshotLifetime: Double = 300
    public static let snapshotInterval: Double = 1
    public static let snapshotsPerPlugin = 2
    public static let snapshots = 8
    public static let snapshotBytes = 16 * 1024 * 1024
    public static let snapshotMinimumSide: CGFloat = 16
    public static let shareActionWindow: Double = 5
    public static let shareCancelCooldown: Double = 10
    public static let shareTextBytes = 700
    public static let shareURLBytes = 300
}
