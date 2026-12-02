import TGUIKit
import Postbox
import TelegramContext
import InputDataUI

public func StorageUsageController<Context: AccountContextProtocol>(_ context: Context, peerId: PeerId? = nil) -> ViewController? {
    storageUsageScreen(context, peerId: peerId, updateMainState: nil)
}

func storageUsageScreen<Context: AccountContextProtocol>(_ context: Context, peerId: PeerId?, updateMainState: StorageUsageUpdateState?) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let loom = StorageUsageLoom(context: context, peerId: peerId, updateMainState: updateMainState)
    return LoomScreens.make(.bundled(id: "storage.usage", bundle: .module), environment: environment, account: context, libraries: loom.libraries, media: loom.media, images: loom.avatars, hostTextRegistry: loom.hostTextRegistry, meta: loom.meta)
}
