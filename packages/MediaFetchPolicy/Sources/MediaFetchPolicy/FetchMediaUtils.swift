import TelegramMediaImages

import Cocoa
import LockdownMode
import TelegramCore

import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaResources

private func fetchCategoryForFile(_ file: TelegramMediaFile) -> MediaFetchCategory {
    if file.isVoice || file.isInstantVideo {
        return .voice
    } else if file.isAnimated {
        return .animation
    } else {
        return .file
    }
}

public func freeMediaFileInteractiveFetched(context: any AccountContextProtocol, fileReference: FileMediaReference, range: Range<Int64>? = nil) -> Signal<FetchResourceSourceType, NoError> {
    let fetch: Signal<FetchResourceSourceType, NoError> = fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(fileReference.media.resource), range: range != nil ? (range!, .default) : nil, statsCategory: fileReference.media.isVideo ? .video : .file) |> `catch` { _ in return .complete() }
    guard lockdownFileRule(fileReference.media, scope: .extended) != .allow else { return fetch }
    return confirmLockdownFileDownload(fileReference.media, for: context.window, scope: .extended) |> mapToSignal { confirmed in
        confirmed && lockdownFileRule(fileReference.media, scope: .extended) != .never ? fetch : .complete()
    }
}

public func cancelFreeMediaFileInteractiveFetch(context: any AccountContextProtocol, resource: MediaResource) {
    context.account.postbox.mediaBox.cancelInteractiveResourceFetch(resource)
}
public func messageMediaFileInteractiveFetched(context: any AccountContextProtocol, messageId: MessageId, messageReference: MessageReference, file: TelegramMediaFile, ranges: IndexSet = IndexSet(integersIn: 0 ..< Int(Int32.max) as Range<Int>), userInitiated: Bool) -> Signal<Void, NoError> {
    let mediaReference = AnyMediaReference.message(message: messageReference, media: file)
    let fetch = MediaFetchPolicyHooks.shared.interactivelyFetched(context, fetchCategoryForFile(file), messageId, mediaReference, mediaReference.resourceReference(file.resource), ranges, statsCategoryForFileWithAttributes(file.attributes), userInitiated)
    guard lockdownFileRule(file) != .allow else { return fetch }
    return confirmLockdownFileDownload(file, for: context.window, userInitiated: userInitiated) |> mapToSignal { confirmed in
        confirmed && lockdownFileRule(file) != .never ? fetch : .complete()
    }
}

public func messageMediaFileCancelInteractiveFetch(context: any AccountContextProtocol, messageId: MessageId, file: TelegramMediaFile) {
    MediaFetchPolicyHooks.shared.cancelInteractiveFetches(context, fetchCategoryForFile(file), messageId, file.resource)
}

public func toggleInteractiveFetchPaused(context: any AccountContextProtocol, file: TelegramMediaFile, isPaused: Bool) {
    MediaFetchPolicyHooks.shared.toggleInteractiveFetchPaused(context, file.resource.id.stringRepresentation, isPaused)
}

public func messageMediaFileStatus(context: any AccountContextProtocol, messageId: MessageId, fileReference: FileMediaReference) -> Signal<MediaResourceStatus, NoError> {
    let file = fileReference.media
    if file.resource is LocalFileReferenceMediaResource {
        return .single(.Local)
    }
    return MediaFetchPolicyHooks.shared.fetchStatus(context, fetchCategoryForFile(file), messageId, file.resource)
}
