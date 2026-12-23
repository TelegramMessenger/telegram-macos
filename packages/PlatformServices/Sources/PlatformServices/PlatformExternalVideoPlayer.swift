import Foundation

public protocol PlatformExternalVideoPlayer: AnyObject {
    var host: PlatformHost { get }
    func load(url: URL, onBufferingChanged: @escaping (Bool) -> Void)
    @discardableResult func play() -> Bool
    func pause()
    func seek(seconds: Double)
    func togglePlayPause()
    func toggleFullScreen()
}
