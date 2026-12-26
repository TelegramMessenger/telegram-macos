import AppWiring
import LoomAssetHelper

enum StartStore {
    static func install() {
        IsolatedLoomAssets.install()
        installLoomStoreHooks()
    }
}
