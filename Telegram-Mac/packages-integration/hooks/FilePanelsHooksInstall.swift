import Cocoa
import Postbox
import FilePanels

func installFilePanelsHooks() {
    FilePanelsHooks.install(FilePanelsHooks(showSavedPathSuccess: { path in
        appDelegate?.showSavedPathSuccess(path)
    }, copyItem: { sourcePath, destinationPath in
        try MediaBoxContent.copyItem(atPath: sourcePath, toPath: destinationPath)
    }))
}
