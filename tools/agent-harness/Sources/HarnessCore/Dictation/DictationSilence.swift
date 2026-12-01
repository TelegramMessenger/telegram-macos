import Foundation

public struct DictationSilence: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case mute
        case volume
    }

    public static let defaultsKey = "dictation.silenced"
    public static let startDelay: TimeInterval = 0.35

    public let device: String
    public let kind: Kind
    public let volume: Float

    public init(device: String, kind: Kind, volume: Float = 0) {
        self.device = device
        self.kind = kind
        self.volume = volume
    }

    public static func plan(muted: Bool?, volume: Float?, device: String) -> DictationSilence? {
        if let muted {
            return muted ? nil : DictationSilence(device: device, kind: .mute)
        }
        if let volume, volume > 0 {
            return DictationSilence(device: device, kind: .volume, volume: volume)
        }
        return nil
    }

    public func stillOurs(muted: Bool?, volume: Float?) -> Bool {
        switch kind {
        case .mute:
            return muted == true
        case .volume:
            return volume.map { $0 <= 0.001 } ?? false
        }
    }
}
