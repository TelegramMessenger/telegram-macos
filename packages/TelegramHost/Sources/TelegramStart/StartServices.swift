#if os(Linux)
import InAppSettings
import LinuxServices
import MediaDecodeXPC
import PlatformServices
#endif

public enum StartServices {
    public static var autostart: (isOn: () -> Bool, set: (Bool) -> Void)?

    #if os(Linux)
    public static func options() -> LinuxServices.Options {
        LinuxServices.Options(shareSurface: StartFilms.shareSurface, passkeys: StartPasskeys.make(), input: WindowInput.start(), codeSigning: StartCodeSigning.make(), callSound: StartCallSound.make(), films: StartFilms.make(),
                              textScale: DeviceSettings.followDesktopTextScale)
    }

    public static func filmEncoders() -> PlatformMovieEncoders { MediaEncoders.movies() }
    #endif
}
