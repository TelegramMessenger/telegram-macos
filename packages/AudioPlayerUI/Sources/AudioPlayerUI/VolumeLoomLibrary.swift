import AudioPlayerCore
import InAppSettings
import LoomCore
import LoomTelegram

enum VolumeLoomLibrary {
    static func make(player: @escaping () -> APController?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.audioVolume])
        libraries.implementAction("audioVolume.apply") { args, _ in
            guard let volume = args.first?.asDouble else { return }
            FastSettings.setVolumeRate(Float(volume))
            player()?.volume = FastSettings.volumeRate
        }
        return libraries
    }
}
