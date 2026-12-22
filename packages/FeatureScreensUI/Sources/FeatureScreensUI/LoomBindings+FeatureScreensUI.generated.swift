import LoomCore
import LoomTelegram

extension LoomBind {
    var app: AppLibrary { AppLibrary(libraries: libraries) }

    struct AppLibrary {
        let libraries: LoomLibraries

        func audioPlayback(_ body: @escaping (_ emit: LoomEmit) -> () -> Void) { libraries.bindSource("app.audioPlayback", body) }
    }
}
