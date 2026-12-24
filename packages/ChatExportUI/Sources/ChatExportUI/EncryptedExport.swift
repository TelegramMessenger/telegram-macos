import ChatExport
import ApiCredentials
import ExportArchive
import Foundation
import PlatformServices
import InputDataUI
import TelegramContext

var exportStagingRoot: URL {
    let container = ApiEnvironment.containerURL ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    return container.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
}

public func sweepExportStaging() {
    DispatchQueue.global(qos: .utility).async {
        ExportStagingDirectory.sweep(root: exportStagingRoot)
    }
}

func encryptedExportReady(context: (any AccountContextProtocol)?, box: ExportPasswordBox, folderURL: URL, environment: LoomUIEnvironment? = nil) -> LoomScreenModal? {
    guard let environment = environment ?? (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let viewer = folderURL.appendingPathComponent(EncryptedWebExport.viewerFileName)
    return LoomScreens.modal("chat.export.encrypted", environment: environment, account: context,
        state: [
            "saved": .bool(box.copied), "secret": .string(box.password),
            "viewerName": .string(EncryptedWebExport.viewerFileName), "dataFolderName": .string(EncryptedWebExport.dataFolderName)
        ], onResult: { action in
            switch action.asString {
            case "copy": box.copy()
            case "open": openInDefaultBrowser(viewer)
            case "reveal": Platform.current.workspace.activateFileViewerSelecting([viewer])
            default: break
            }
        })
}
