import Cocoa
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import LoomAppKit; import FoundationUtils
import InputDataUI

final class ChatLoomDrawnMediaDrag: NSObject, NSDraggingSource {
    private let load = MetaDisposable()
    private var dragging = false
    private var approvalPending = false
    private var approvedFile: (id: MediaResourceId, until: TimeInterval)?

    deinit {
        load.dispose()
    }

    func cancel() {
        dragging = false
        load.set(nil)
    }

    private static func allowsExport(_ message: Message, cachedData: CachedPeerData?) -> Bool {
        func allowsExportOfContent(_ message: Message) -> Bool {
            !message.containsSecretMedia && !message.isCopyProtected(cachedData: cachedData)
                && message.id.peerId.namespace != Namespaces.Peer.SecretChat
                && !message.attributes.contains { ($0 as? EphemeralMessageAttribute)?.isForwardingDisabled == true }
        }
        return allowsExportOfContent(message) && (message.activeEphemeralReplacementMessage.map(allowsExportOfContent) ?? true)
    }

    func begin(_ media: Media, message: Message, cachedData: CachedPeerData?, context: any AccountContextProtocol,
               frame: CGRect, root: LoomView, event: NSEvent) -> Bool {
        guard !dragging, !approvalPending, Self.allowsExport(message, cachedData: cachedData),
              let resource = mediaResource(from: media), let mimeType = mediaResourceMIMEType(from: media),
              frame.width >= 1, frame.height >= 1 else { return false }
        if let file = media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) != .allow {
            let id = file.resource.id
            let mayExport = approvedFile.map { $0.id == id && $0.until > Date().timeIntervalSinceReferenceDate } == true
            if lockdownFileRule(file, scope: .extended) == .never || !mayExport {
                approvalPending = true
                confirmLockdownFileExport(file, for: context.window) { [weak self, weak root] confirmed in
                    guard let self else { return }
                    self.approvalPending = false
                    if confirmed, lockdownFileRule(file, scope: .extended) != .never {
                        self.approvedFile = (id, Date().timeIntervalSinceReferenceDate + 30)
                        if let root { LoomTooltip.show(at: .init(view: root, rect: root.bounds), text: L.chat.mediaDragAgainToExport) }
                    }
                }
                return true
            }
        }
        approvedFile = nil
        dragging = true
        let signal = context.account.postbox.mediaBox.resourceData(resource)
            |> take(1)
            |> mapToSignal { data -> Signal<String?, NoError> in
                guard data.complete else { return .single(nil) }
                return resourceType(mimeType: mimeType) |> map { ext in
                    let name = mediaResourceName(from: media, ext: ext)
                    if let file = media as? TelegramMediaFile {
                        return lockdownFileTemporaryCopy(file, path: data.storagePath, fileName: name)
                    }
                    return MediaBoxContent.temporaryCopy(path: data.storagePath, fileName: name)
                }
            }
            |> deliverOnMainQueue
        load.set(signal.start(next: { [weak self, weak root] path in
            guard let self, self.dragging, let root, root.window === event.window, Platform.current.input.pressedMouseButtons & 1 != 0,
                  let path, let image = LoomModalMorph.controlImage(root, rect: frame) else { return }
            if let file = media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never { return }
            let writer = NSURL(fileURLWithPath: path)
            let item = NSDraggingItem(pasteboardWriter: writer)
            item.setDraggingFrame(frame, contents: NSImage(cgImage: image, size: frame.size))
            root.beginDraggingSession(with: [item], event: event, source: self)
        }))
        return true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        cancel()
    }
}
