import Cocoa
import ImageDecodeXPC
import DocumentXPC
import TelegramCore

import SwiftSignalKit
import Postbox
import TGUIKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import ChatHistoryModel
import AlertsUI
import PremiumUI

public class InputPasteboardParser: NSObject {

    public class func attributedText(_ pasteboard: NSPasteboard) -> Signal<NSAttributedString, NoError>? {
        let formats: [(NSPasteboard.PasteboardType, DocumentTextFormat)] = [(.rtfd, .rtfd), (.rtf, .rtf), (.html, .html)]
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
                if let attributed = value?.makeAttributedString(), attributed.length > 0 {
                    subscriber.putNext(attributed)
                } else if let fallback, !fallback.isEmpty {
                    subscriber.putNext(NSAttributedString(string: fallback))
                }
                subscriber.putCompletion()
            }
            return ActionDisposable { request.cancel() }
        }
    }



    
    public class func getPasteboardUrls(_ pasteboard: NSPasteboard, context: any AccountContextProtocol) -> Signal<[URL], NoError> {
        let items = pasteboard.pasteboardItems
        
        if let items = items, !items.isEmpty {
            var files:[URL] = []
            
            for item in items {
                let path = item.string(forType: NSPasteboard.PasteboardType(rawValue: "public.file-url"))
                if let path = path, let url = URL(string: path) {
                    files.append(url)
                }
            }
            
            let imageContent = files.isEmpty ? isolatedImagePasteboardData(pasteboard) : nil
            
            
            files = files.filter { path -> Bool in
                if let size = fileSize(path.path) {
                    let exceed = fileSizeLimitExceed(context: context, fileSize: size)
                    return exceed
                }
                return false
            }
            
            
            if !files.isEmpty {
                return .single(files)
            } else if let imageContent = imageContent {
                return importImage(imageData: imageContent.data, compress: false, typeIdentifier: imageContent.type == .pdf ? nil : imageContent.type.rawValue) |> map { path in
                    guard let path else {
                        alert(for: bestWindow(context, nil), info: strings().unknownError)
                        return []
                    }
                    return [URL(fileURLWithPath: path)]
                }
            }
            
        }
        
        return .single([])
    }
    
    public class func canProccessPasteboard(_ pasteboard:NSPasteboard, context: any AccountContextProtocol) -> Bool {
        let items = pasteboard.pasteboardItems
        
        if let items = items, !items.isEmpty {
            var files:[URL] = []
            
            for item in items {
                let path = item.string(forType: NSPasteboard.PasteboardType(rawValue: "public.file-url"))
                if let path = path, let url = URL(string: path) {
                    files.append(url)
                }
                
            }
            
            let hasImage = files.isEmpty && isolatedImagePasteboardHasImage(pasteboard)
            
            
            if let _ = items[0].types.firstIndex(of: NSPasteboard.PasteboardType(rawValue: "com.apple.traditional-mac-plain-text")) {
                return true
            }
            
            let previous = files.count
            
            files = files.filter { path -> Bool in
                if let size = fileSize(path.path) {
                    let exceed = fileSizeLimitExceed(context: context, fileSize: size)
                    return exceed
                }
                return false
            }
            
            let afterSizeCheck = files.count
            
            if afterSizeCheck == 0 && previous != afterSizeCheck {
                return false
            }
            
            if !files.isEmpty {
                
                return false
            } else if hasImage {
                return false
            }
            
        }
        
        return true
    }
    
    public class func proccess(pasteboard:NSPasteboard, chatInteraction:ChatInteraction, window:Window) -> Bool {
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        let analyticsPresentation = analyticsContext.beginPresentation()
        defer { analyticsPresentation.end() }
        let items = pasteboard.pasteboardItems
        
        
        if let items = items, !items.isEmpty {
            var files:[URL] = []
            
            for item in items {
                let path = item.string(forType: NSPasteboard.PasteboardType(rawValue: "public.file-url"))
                if let path = path, let url = URL(string: path) {
                    files.append(url)
                }
            }
            
            var imageData: Data?
            var imageType: String?
            if files.isEmpty, let content = isolatedImagePasteboardData(pasteboard) {
                if content.type == .pdf {
                    let url = URL(fileURLWithPath: NSTemporaryDirectory() + "ios_scan_\(arc4random()).pdf")
                    try? content.data.write(to: url)
                    files.append(url)
                } else {
                    imageData = content.data
                    imageType = content.type.rawValue
                }
            }
            
            if let _ = items[0].types.firstIndex(of: NSPasteboard.PasteboardType(rawValue: "com.microsoft.appbundleid")) {
                return true
            }
            
            let previous = files.count
            var exceedSize: Int64?
            var rejectedForSize = false
            let isMediaReplacement = chatInteraction.presentation.interfaceState.editState?.canEditMedia == true && (files.count == 1 || imageData != nil)
            let journey = previous > 0 || imageData != nil ? chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .clipboard, mode: .media) : nil

            
            
            files = files.filter { path -> Bool in
                if let size = fileSize(path.path) {
                    let exceed = fileSizeLimitExceed(context: chatInteraction.interactionContext, fileSize: size)
                    if !exceed { rejectedForSize = true }
                    if exceed {
                        exceedSize = size
                    }
                    return exceed
                }
                return false
            }
            
            let afterSizeCheck = files.count
            
            if afterSizeCheck == 0 && previous != afterSizeCheck {
                if isMediaReplacement {
                    chatInteraction.rejectMediaReplacement(entry: .clipboard, mode: .media, context: analyticsContext, reason: rejectedForSize ? .sizeLimit : .fileUnavailable)
                }
                journey?.fail(rejectedForSize ? .sizeLimit : .fileUnavailable)
                showFileLimit(context: chatInteraction.interactionContext, fileSize: exceedSize)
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
                    alert(for: mainWindow, info: permissionText)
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
                        alert(for: window, info: strings().unknownError)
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
                        alert(for: window, info: strings().unknownError)
                        return
                    }
                    chatInteraction?.showPreviewSender([URL(fileURLWithPath: path)], true, nil, analyticsContext: analyticsContext, journey: journey)
                })
                return false
            }
   
        }
        
        
        return true
    }
    
    private class func importImage(imageData: Data, compress: Bool = true, typeIdentifier: String? = nil) -> Signal<String?, NoError> {
        if typeIdentifier == "public.svg-image" {
            let rendered: Signal<NSImage?, NoError> = Signal { subscriber in
                let request = DocumentClient.fast.renderPDFNatural(data: imageData, includeText: false) { page in
                    subscriber.putNext(page.map { NSImage(cgImage: $0.image, size: $0.imageSize) })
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

