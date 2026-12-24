import Foundation

public protocol MediaPlayerAudioTap: AnyObject {
    var tapIsActive: Bool { get }
    var tapActivation: Int { get }
    func feedAudioTap(_ data: Data, sampleIndex: Int64, restart: Bool)
}

public enum MediaPlayerAudioFeatureHooks {
    public static var makeTap: (() -> any MediaPlayerAudioTap)?

    public static func install(makeTap: @escaping () -> any MediaPlayerAudioTap) {
        self.makeTap = makeTap
    }
}
