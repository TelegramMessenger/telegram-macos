import LoomCore
import LoomTelegram

enum ChannelIntroLoomLibrary {
    static func make(onNext: @escaping () -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.channelIntro])
        libraries.implementAction("channelIntro.next") { _, _ in
            onNext()
        }
        return libraries
    }
}
