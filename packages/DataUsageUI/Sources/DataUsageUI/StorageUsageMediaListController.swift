import SwiftSignalKit
import TelegramContext
import InputDataUI

func StorageUsage_Block_MediaList<Context: AccountContextProtocol>(context: Context, tag: StorageUsageCollection, state: Signal<StorageUsageUIState, NoError>, updateState: @escaping StorageUsageUpdateState, refreshStorageStats: @escaping () -> Void) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let page = StorageUsageMediaListLoomLibrary.make(context: context, tag: tag, state: state, updateState: updateState, refreshStorageStats: refreshStorageStats)
    return LoomScreens.make(.bundled(id: "storage.medialist", bundle: .module), environment: environment, account: context, state: page.state, libraries: page.libraries, media: page.media, layers: page.layers, images: page.images) as? LoomScreenController
}
