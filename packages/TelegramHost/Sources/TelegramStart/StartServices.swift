#if os(Linux)
import LinuxServices
import PlatformServices
#endif

public enum StartServices {
    #if os(Linux)
    /// What the program of the Linux app installs under itself, in one place so that a test sees it.
    public static func options() -> LinuxServices.Options {
        LinuxServices.Options(shareSurface: StartFilms.shareSurface, passkeys: StartPasskeys.make(), input: WindowInput.start(), codeSigning: StartCodeSigning.make(), callSound: StartCallSound.make(), films: StartFilms.make())
    }
    #endif
}
