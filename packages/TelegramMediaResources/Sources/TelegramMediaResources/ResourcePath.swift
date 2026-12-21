import Postbox
import TelegramCore

public func resourceStoragePath(_ postbox: Postbox, _ resource: MediaResource) -> String {
    if let resource = resource as? LocalFileReferenceMediaResource {
        return resource.localFilePath
    } else {
        return postbox.mediaBox.resourceStoragePath(resource)
    }
}
