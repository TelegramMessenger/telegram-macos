import ExportArchive
import Foundation
import PlatformServices
import InputDataUI
import TelegramContext

func encryptedExportReady(context: (any AccountContextProtocol)?, box: ExportPasswordBox, folderURL: URL, environment: LoomUIEnvironment? = nil) -> LoomScreenModal? {
    guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let viewer = folderURL.appendingPathComponent(EncryptedWebExport.viewerFileName)
    return LoomScreens.make(.bundled(id: "chat.export.encrypted", bundle: .module), environment: environment, account: context,
        state: ["data": .record([
            "ready": .bool(true), "copied": .bool(box.copied), "secret": .string(box.password),
            "viewerName": .string(EncryptedWebExport.viewerFileName), "dataFolderName": .string(EncryptedWebExport.dataFolderName)
        ])], onResult: { action in
            switch action.asString {
            case "copy": box.copy()
            case "open": openInDefaultBrowser(viewer)
            case "reveal": Platform.current.workspace.activateFileViewerSelecting([viewer])
            default: break
            }
        }) as? LoomScreenModal
}
