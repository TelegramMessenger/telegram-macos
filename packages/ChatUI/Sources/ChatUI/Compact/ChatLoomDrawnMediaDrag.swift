import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import PlatformServices
import FoundationUtils
import InputDataUI

final class ChatLoomDrawnMediaDrag {
    private let load = MetaDisposable()
    private var session: AnyObject?
    private var dragging = false
    private var approvalPending = false
    private var approvedFile: (id: EngineRawMediaResourceId, until: TimeInterval)?

    deinit {
        load.dispose()
    }

    func cancel() {
        dragging = false
        load.set(nil)
    }

    private static func allowsExport(_ message: EngineRawMessage, cachedData: EngineCachedPeerData?) -> Bool {
        func allowsExportOfContent(_ message: EngineRawMessage) -> Bool {
            !message.containsSecretMedia && !message.isCopyProtected(cachedData: cachedData)
                && message.id.peerId.namespace != Namespaces.Peer.SecretChat
                && !message.attributes.contains { ($0 as? EphemeralMessageAttribute)?.isForwardingDisabled == true }
        }
        return allowsExportOfContent(message) && (message.activeEphemeralReplacementMessage.map(allowsExportOfContent) ?? true)
    }

    func begin(_ media: EngineRawMedia, message: EngineRawMessage, cachedData: EngineCachedPeerData?, context: any AccountContextProtocol,
               frame: CGRect, root: LoomView, event: PlatformInputEvent) -> Bool {
        guard !dragging, !approvalPending, Self.allowsExport(message, cachedData: cachedData),
              let resource = mediaResource(from: media), media is TelegramMediaImage || media is TelegramMediaFile,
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
        let signal = context.engine.resources.data(resource: EngineMediaResource(resource))
            |> take(1)
            |> map { data -> String? in
                guard data.isComplete else { return nil }
                if let file = media as? TelegramMediaFile {
                    return lockdownFileTemporaryCopy(file, path: data.storagePath, fileName: savedName(file))
                }
                return EngineMediaBoxContent.temporaryCopy(path: data.storagePath, fileName: savedName(nil))
            }
            |> deliverOnMainQueue
        load.set(signal.start(next: { [weak self, weak root] path in
            guard let self, self.dragging, let root, root.window === event.hostWindow, Platform.current.input.pressedMouseButtons & 1 != 0,
                  let path, let image = LoomModalMorph.controlImage(root, rect: frame) else { return }
            if let file = media as? TelegramMediaFile, lockdownFileRule(file, scope: .extended) == .never { return }
            self.session = Hosts.current.dragFile(path, from: root, owner: self, event: event, frame: frame, image: image) { [weak self] in self?.cancel() }
            if self.session == nil { self.cancel() }
        }))
        return true
    }
}
