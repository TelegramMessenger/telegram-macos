import Cocoa
import InputDataUI
import TelegramContext
import TGUIKit

func encryptedExportReady(context: (any AccountContextProtocol)?, box: ExportPasswordBox, folderURL: URL, environment: LoomUIEnvironment? = nil, window: Window? = nil) -> LoomModalController? {
    guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let content = EncryptedExportReadyLoomLibrary.make(context: context, box: box, folderURL: folderURL, window: window)
    return LoomScreens.make(.bundled(id: "chat.export.encrypted", bundle: .module), environment: environment, account: context, libraries: content.libraries, media: content.media) as? LoomModalController
}
