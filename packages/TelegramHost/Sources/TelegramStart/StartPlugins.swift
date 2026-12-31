import AppWiring
#if os(Linux) || os(Windows)
import AudioDecodeXPC
#endif

enum StartPlugins {
    static let publisherKey = "w/Uof7JAicVr7HYPt5SC9YUfP7B6G3eZ/PAs3xI9t8o="
    static let repositoryURL = "https://raw.githubusercontent.com/TelegramMessenger/Loom-plugins/main/"

    static func activate(_ context: StartContext?, _ shared: StartShared) {
        #if os(Linux) || os(Windows)
        TelegramLoomPlugins.decodeSounds { try AudioDecodeClient.shared.decodeSync($0, fileExtension: $1) }
        #endif
        TelegramLoomPlugins.activate(context, passcode: shared.isPasscodeLocked, host: TelegramLoomPluginHost(
            publisherKey: publisherKey, repositoryURL: repositoryURL, refreshSurfaces: { [weak context] in context?.panes?.refreshPluginSurfaces() },
            overlayColumns: { [weak context] in context?.panes?.pluginColumns }, selectTab: { [weak context] in context?.panes?.selectPluginTab($0) ?? false }))
    }
}
