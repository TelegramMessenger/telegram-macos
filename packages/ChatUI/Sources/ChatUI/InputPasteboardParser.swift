import Foundation
import InputTextView
import ChatPermissions
import ImageDecodeXPC
import DocumentXPC
import TelegramCore
import SwiftSignalKit
import Postbox
import LoomCore; import LoomUI; import PlatformServices
import TelegramContext
import TelegramUtils
import TelegramMedia
import ChatHistoryModel
import ChatModeTypes
import InputDataUI

public enum InputPasteboardParser {
    public static func richText(_ pasteboard: PlatformPasteboard) -> Signal<RichTextPaste, NoError>? {
        let formats: [(PlatformPasteboardType, DocumentTextFormat)] = [(.rtfd, .rtfd), (.rtf, .rtf), (.html, .html)]
        var selected: (Data, DocumentTextFormat)?
        for (type, format) in formats {
            if let data = pasteboard.data(forType: type) {
                selected = (data, format)
                break
            }
        }
        guard let input = selected else { return nil }
        let fallback = pasteboard.string(forType: .string).map { String(decoding: $0.utf16.prefix(400_000), as: UTF16.self) }
        return Signal { subscriber in
            let request = DocumentClient.fast.importSanitizedText(data: input.0, format: input.1) { value in
                if let value, !value.text.isEmpty, value.isSanitized, let spans = value.spans {
                    subscriber.putNext(RichTextPaste(runs: spans.map { span in
                        RichTextPaste.Run(text: span.text, isBold: span.run?.bold == true, isItalic: span.run?.italic == true, isMonospaced: span.run?.monospaced == true, link: span.run?.link, underline: span.run?.underline, strikethrough: span.run?.strikethrough, attachment: span.run?.attachment.map { .init(data: $0.data, filename: $0.filename) })
                    }))
                } else if let fallback, !fallback.isEmpty {
                    subscriber.putNext(RichTextPaste(text: fallback))
                }
                subscriber.putCompletion()
            }
            return ActionDisposable { request.cancel() }
        }
    }



    
    public static func getPasteboardUrls(_ pasteboard: PlatformPasteboard, context: any AccountContextProtocol) -> Signal<[URL], NoError> {
        let items = pasteboard.pasteboardItems
        guard !items.isEmpty else { return .single([]) }
        let urls = items.compactMap(\.fileURL)
        let imageContent = urls.isEmpty ? isolatedImagePasteboardData(pasteboard) : nil
        let files = acceptedFiles(urls, context: context)
        if !files.isEmpty {
            return .single(files)
        }
        guard let imageContent else { return .single([]) }
        return importImage(imageData: imageContent.data, compress: false, typeIdentifier: imageContent.type == .pdf ? nil : imageContent.type.rawValue) |> map { path in
            guard let path else {
                LoomAppUI.info(L.unscoped.unknownError, for: bestWindow(context, nil))
                return []
            }
            return [URL(fileURLWithPath: path)]
        }
    }

    public static func canProccessPasteboard(_ pasteboard: PlatformPasteboard, context: any AccountContextProtocol) -> Bool {
        let items = pasteboard.pasteboardItems
        guard let first = items.first else { return true }
        let urls = items.compactMap(\.fileURL)
        let hasImage = urls.isEmpty && isolatedImagePasteboardHasImage(pasteboard)
        if first.types.contains(PlatformPasteboardType(rawValue: "com.apple.traditional-mac-plain-text")) {
            return true
        }
        let files = acceptedFiles(urls, context: context)
        if files.isEmpty && !urls.isEmpty {
            return false
        }
        return files.isEmpty && !hasImage
    }

    public static func proccess(pasteboard:PlatformPasteboard, chatInteraction:ChatInteraction, window: PlatformWindow) -> Bool {
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        let analyticsPresentation = analyticsContext.beginPresentation()
        defer { analyticsPresentation.end() }
        let items = pasteboard.pasteboardItems
        
        
        if !items.isEmpty {
            var files = items.compactMap(\.fileURL)
            var imageData: Data?
            var imageType: String?
            if files.isEmpty, let content = isolatedImagePasteboardData(pasteboard) {
                if content.type == .pdf {
                    let url = URL(fileURLWithPath: NSTemporaryDirectory() + "ios_scan_\(UInt32.random(in: .min ... .max)).pdf")
                    try? content.data.write(to: url)
                    files.append(url)
                } else {
                    imageData = content.data
                    imageType = content.type.rawValue
                }
            }
            
            if let _ = items[0].types.firstIndex(of: PlatformPasteboardType(rawValue: "com.microsoft.appbundleid")) {
                return true
            }
            
            let previous = files.count
            var rejectedForSize = false
            let isMediaReplacement = chatInteraction.presentation.interfaceState.editState?.canEditMedia == true && (files.count == 1 || imageData != nil)
            let journey = previous > 0 || imageData != nil ? chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .clipboard, mode: .media) : nil

            
            
            files = acceptedFiles(files, context: chatInteraction.interactionContext) {
                rejectedForSize = true
            }

            let afterSizeCheck = files.count
            
            if afterSizeCheck == 0 && previous != afterSizeCheck {
                if isMediaReplacement {
                    chatInteraction.rejectMediaReplacement(entry: .clipboard, mode: .media, context: analyticsContext, reason: rejectedForSize ? .sizeLimit : .fileUnavailable)
                }
                journey?.fail(rejectedForSize ? .sizeLimit : .fileUnavailable)
                AppActions.perform(.featureShowFileLimit, chatInteraction.interactionContext, nil)
                return false
            }
            if afterSizeCheck < previous {
                journey?.blocked(rejectedForSize ? .sizeLimit : .fileUnavailable)
            }
            if let peer = chatInteraction.presentation.peer, let permissionText = permissionText(from: peer, for: .banSendMedia) {
                if !files.isEmpty || imageData != nil {
                    if isMediaReplacement {
                        chatInteraction.rejectMediaReplacement(entry: .clipboard, mode: .media, context: analyticsContext, reason: .permission)
                    }
                    journey?.fail(.permission)
                    LoomAppUI.info(permissionText, for: window)
                    return false
                }
            }
            
            if files.count == 1, let editState = chatInteraction.presentation.interfaceState.editState, editState.canEditMedia {
                let replacement = chatInteraction.beginMediaReplacement(entry: .clipboard, mode: .media, context: analyticsContext)
                _ = analyticsContext.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: files[0].path, isFile: false), account: chatInteraction.interactionContext.account, isSecretRelated: chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat) |> deliverOnMainQueue).start(next: { [weak chatInteraction] media, _ in
                    chatInteraction?.applyMediaReplacement(media, request: replacement)
                })
                return false
            } else if let imageData = imageData, let editState = chatInteraction.presentation.interfaceState.editState, editState.canEditMedia {
                let replacement = chatInteraction.beginMediaReplacement(entry: .clipboard, mode: .media, context: analyticsContext)
                _ = analyticsContext.preservingPresentation(importImage(imageData: imageData, typeIdentifier: imageType) |> mapToSignal { path -> Signal<(Media, String), NoError> in
                    guard let path else {
                        chatInteraction.failMediaReplacement(replacement, reason: .preparation)
                        LoomAppUI.info(L.unscoped.unknownError, for: window)
                        return .complete()
                    }
                    return Sender.generateMedia(for: MediaSenderContainer(path: path, isFile: false), account: chatInteraction.interactionContext.account, isSecretRelated: chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat)
                } |> deliverOnMainQueue).start(next: { [weak chatInteraction] media, _ in
                    chatInteraction?.applyMediaReplacement(media, request: replacement)
                })
                return false
            }
            
            if !files.isEmpty {
                chatInteraction.showPreviewSender(files, true, nil, analyticsContext: analyticsContext, journey: journey)
                return false
            } else if let imageData = imageData {
                journey?.preparing()
                _ = importImage(imageData: imageData, compress: false, typeIdentifier: imageType).start(next: { [weak chatInteraction] path in
                    guard let path else {
                        journey?.fail(.preparation)
                        LoomAppUI.info(L.unscoped.unknownError, for: window)
                        return
                    }
                    chatInteraction?.showPreviewSender([URL(fileURLWithPath: path)], true, nil, analyticsContext: analyticsContext, journey: journey)
                })
                return false
            }
   
        }
        
        
        return true
    }
    
    private static func acceptedFiles(_ urls: [URL], context: any AccountContextProtocol, onSizeRejection: () -> Void = {}) -> [URL] {
        urls.filter { url in
            guard let size = fileSize(url.path) else { return false }
            let accepted = AppActions.perform(.featureFileSizeLimitExceed, context, size) ?? true
            if !accepted { onSizeRejection() }
            return accepted
        }
    }

    private static func importImage(imageData: Data, compress: Bool = true, typeIdentifier: String? = nil) -> Signal<String?, NoError> {
        if typeIdentifier == "public.svg-image" {
            let rendered: Signal<LoomPixelImage?, NoError> = Signal { subscriber in
                let request = DocumentClient.fast.renderPDFNatural(data: imageData, includeText: false) { page in
                    subscriber.putNext(page?.raster.cgImage)
                    subscriber.putCompletion()
                }
                return ActionDisposable { request.cancel() }
            }
            return rendered |> mapToSignal { image -> Signal<String?, NoError> in
                guard let image else { return .single(nil) }
                return putToTemp(image: image, compress: compress) |> map { Optional($0) } |> then(.single(nil)) |> take(1)
            } |> deliverOnMainQueue
        }
        return putToTemp(imageData: imageData, compress: compress, typeIdentifier: typeIdentifier)
        |> map { Optional($0) }
        |> then(.single(nil))
        |> take(1)
        |> deliverOnMainQueue
    }

}

