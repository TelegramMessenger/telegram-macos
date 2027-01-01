import TelegramMediaImages
import TelegramMediaResources

import Foundation
import TelegramCore

import SwiftSignalKit
import TelegramContext

func fetchCategoryForFile(_ file: TelegramMediaFile) -> FetchManagerCategory {
    if file.isVoice || file.isInstantVideo {
        return .voice
    } else if file.isAnimated {
        return .animation
    } else {
        return .file
    }
}

public func freeMediaFileInteractiveFetched(context: any AccountContextProtocol, fileReference: FileMediaReference) -> Signal<EngineFetchResourceSourceType, NoError> {
    let fetch: Signal<EngineFetchResourceSourceType, NoError> = context.engine.resources.fetch(reference: fileReference.resourceReference(fileReference.media.resource), userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, range: nil, statsCategory: fileReference.media.isVideo ? .video : .file) |> `catch` { _ in return .complete() }
    guard lockdownFileRule(fileReference.media, scope: .extended) != .allow else { return fetch }
    return confirmLockdownFileDownload(fileReference.media, for: context.hostWindow, scope: .extended) |> mapToSignal { confirmed in
        confirmed && lockdownFileRule(fileReference.media, scope: .extended) != .never ? fetch : .complete()
    }
}

public func cancelFreeMediaFileInteractiveFetch(context: any AccountContextProtocol, resource: TelegramMediaResource) {
    context.engine.resources.cancelInteractiveResourceFetch(id: EngineMediaResource.Id(resource.id))
}
public func messageMediaFileInteractiveFetched(context: any AccountContextProtocol, messageId: EngineMessage.Id, messageReference: MessageReference, file: TelegramMediaFile, userInitiated: Bool) -> Signal<Void, NoError> {
    let mediaReference = AnyMediaReference.message(message: messageReference, media: file)
    let fetch = accountFetchManager(for: context)?.interactivelyFetched(category: fetchCategoryForFile(file), location: .chat(messageId.peerId), locationKey: .messageId(messageId), mediaReference: mediaReference, resourceReference: mediaReference.resourceReference(file.resource), ranges: IndexSet(integersIn: 0 ..< Int(Int32.max) as Range<Int>), statsCategory: statsCategoryForFileWithAttributes(file.attributes), elevatedPriority: false, userInitiated: userInitiated, priority: .userInitiated) ?? .complete()
    guard lockdownFileRule(file) != .allow else { return fetch }
    return confirmLockdownFileDownload(file, for: context.hostWindow, userInitiated: userInitiated) |> mapToSignal { confirmed in
        confirmed && lockdownFileRule(file) != .never ? fetch : .complete()
    }
}

public func messageMediaFileCancelInteractiveFetch(context: any AccountContextProtocol, messageId: EngineMessage.Id, file: TelegramMediaFile) {
    accountFetchManager(for: context)?.cancelInteractiveFetches(category: fetchCategoryForFile(file), location: .chat(messageId.peerId), locationKey: .messageId(messageId), resource: file.resource)
}

public func toggleInteractiveFetchPaused(context: any AccountContextProtocol, file: TelegramMediaFile, isPaused: Bool) {
    accountFetchManager(for: context)?.toggleInteractiveFetchPaused(resourceId: file.resource.id.stringRepresentation, isPaused: isPaused)
}

func resolveChatMessageFileStatus(messageId: EngineMessage.Id, file: TelegramMediaFile, fetchStatus: (FetchManagerCategory, EngineMessage.Id, TelegramMediaResource) -> Signal<EngineMediaResourceStatus, NoError>) -> Signal<EngineMediaResourceStatus, NoError> {
    if file.resource is LocalFileReferenceMediaResource {
        return .single(.Local)
    }
    return fetchStatus(fetchCategoryForFile(file), messageId, file.resource)
}

public func chatMessageFileStatus(context: any AccountContextProtocol, messageId: EngineMessage.Id, file: TelegramMediaFile) -> Signal<EngineMediaResourceStatus, NoError> {
    resolveChatMessageFileStatus(messageId: messageId, file: file) { category, messageId, resource in
        fetchStatus(context: context, category: category, messageId: messageId, resource: resource)
    }
}

func fetchStatus(context: any AccountContextProtocol, category: FetchManagerCategory, messageId: EngineMessage.Id, resource: TelegramMediaResource) -> Signal<EngineMediaResourceStatus, NoError> {
    accountFetchManager(for: context)?.fetchStatus(category: category, location: .chat(messageId.peerId), locationKey: .messageId(messageId), resource: resource) ?? .single(.Local)
}
