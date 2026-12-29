import InAppSettings
import TelegramCore
import TelegramMedia

package func makeGalleryPlayer(engine: TelegramEngine, reference: FileMediaReference, isProtected: Bool) -> UniversalVideoContentView {
    let account = engine.account
    if isHLSVideo(file: reference.media), let hlsPlayer = HLSVideoNativeContentView(engine: engine, userLocation: reference.userLocation, fileReference: reference, baseRate: FastSettings.playingVideoRate, volume: FastSettings.volumeRate, initialQuality: FastSettings.videoQuality, preventsCapture: isProtected) {
        return hlsPlayer
    }
    return NativeMediaPlayer(engine: TelegramEngine(account: account), reference: reference, chunked: shouldUseChunkedVideoPlayer(file: reference.media), preventsCapture: isProtected)
}

package extension UniversalVideoContentView {
    var isAdaptive: Bool { self is HLSVideoNativeContentView }
}
