import CoreGraphics

public enum LoomPluginLimits {
    public static let nodes = 1024
    public static let expressions = 4096
    public static let actions = 512
    public static let sources = 32
    public static let stateSlots = 256
    public static let documentBytes = 1024 * 1024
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
    public static let slowUpdateMilliseconds: Double = 33
    public static let slowUpdatesInARow = 5
    public static let maxUpdateMilliseconds: Double = 500
    public static let maxStrictUpdateMilliseconds: Double = 100
    public static let overlayEntries = 4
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
}
