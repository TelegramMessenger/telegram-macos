import Foundation

public enum PlatformMediaPlaybackRules {
    public static let shortestInterval = 1.0 / 120.0

    public static func time(_ seconds: Double) -> Double { seconds.isFinite ? max(0, seconds) : 0 }
    public static func tolerance(_ seconds: Double) -> Double { seconds > 0 ? seconds : 0 }
    public static func interval(_ seconds: Double) -> Double { seconds.isFinite ? max(shortestInterval, seconds) : 1 }
    public static func gravity(fill: Bool) -> PlatformSampleGravity { fill ? .resizeAspectFill : .resizeAspect }
}
