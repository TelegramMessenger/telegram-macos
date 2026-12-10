import Foundation
import Postbox
import TelegramCore

@available(macOS, deprecated, message: "The file may be encrypted: read it with MediaBoxContent, or use resourceStoragePath for file management")
public func resourcePath(_ postbox: Postbox, _ resource: MediaResource) -> String {
    return resourceStoragePath(postbox, resource)
}

public func resourceStoragePath(_ postbox: Postbox, _ resource: MediaResource) -> String {
    if let resource = resource as? LocalFileReferenceMediaResource {
        return resource.localFilePath
    } else {
        return postbox.mediaBox.resourceStoragePath(resource)
    }
}
