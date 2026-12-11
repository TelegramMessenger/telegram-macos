import IdentifiedEquatable
import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import ObjcUtils
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils

struct SecretChatKeyIdenticon: ValueEquatable {
    static let rowSide: CGFloat = 24
    let fingerprint: SecretChatKeyFingerprint
    let image: CGImage

    func isValueEqual(to rhs: SecretChatKeyIdenticon) -> Bool {
        let lhs = self
        return lhs.fingerprint == rhs.fingerprint && lhs.image.width == rhs.image.width
    }

    var imageName: String {
        let sha1 = (fingerprint.sha1.data().prefix(8) as NSData).stringByEncodingInHex()
        let sha256 = (fingerprint.sha256.data().prefix(8) as NSData).stringByEncodingInHex()
        return PeerInfoLoomRowsImages.secretKeyPrefix + sha1 + sha256 + ":\(image.width)"
    }
}

enum SecretChatKeyLoomLibrary {
    static func fingerprint(context: any AccountContextProtocol, peerId: PeerId) -> Signal<SecretChatKeyFingerprint?, NoError> {
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.SecretChatKeyFingerprint(id: peerId))
            |> distinctUntilChanged
    }

    static func rowIdenticon(context: any AccountContextProtocol, peerId: PeerId) -> Signal<SecretChatKeyIdenticon?, NoError> {
        let scale = System.backingScale
        return fingerprint(context: context, peerId: peerId)
            |> map { fingerprint -> SecretChatKeyIdenticon? in
                guard let fingerprint, let image = identicon(fingerprint, side: SecretChatKeyIdenticon.rowSide * scale) else { return nil }
                return SecretChatKeyIdenticon(fingerprint: fingerprint, image: image)
            }
    }

    static func identicon(_ fingerprint: SecretChatKeyFingerprint, side: CGFloat) -> CGImage? {
        let pixels = max(12, (side / 12).rounded() * 12)
        let image = TGIdenticonImage(fingerprint.sha1.data(), fingerprint.sha256.data(), NSMakeSize(pixels, pixels))
        guard let context = CGContext(data: nil, width: Int(pixels), height: Int(pixels), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        guard let source = image.cgImage(forProposedRect: &rect, context: NSGraphicsContext(cgContext: context, flipped: false), hints: nil) else { return nil }
        context.interpolationQuality = .none
        context.translateBy(x: 0, y: pixels)
        context.scaleBy(x: 1, y: -1)
        context.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return context.makeImage()
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.secretChatKey])
        let images = LoomImagePipeline()
        var identicon: CGImage?
        images.register("secretChatKey:identicon:") { _, _, _, update in
            update(identicon, true)
            return nil
        }
        libraries.implementSource("secretChatKey.state") { _, call, update in
            var scale = System.backingScale
            if let view = call.origin as? NSView {
                scale = view.window?.backingScaleFactor ?? scale
                if let screen = LoomScreenController.owner(of: view) {
                    screen.images = images
                }
            }
            let signal = combineLatest(fingerprint(context: context, peerId: peerId), context.account.viewTracker.peerView(peerId)) |> deliverOnMainQueue
            let disposable = signal.start(next: { fingerprint, peerView in
                let peer = peerViewMainPeer(peerView)
                if let fingerprint, peer != nil {
                    identicon = Self.identicon(fingerprint, side: 264 * scale)
                }
                update(record(fingerprint: fingerprint, peer: peer, scale: scale))
            })
            return { disposable.dispose() }
        }
        return libraries
    }

    static func record(fingerprint: SecretChatKeyFingerprint?, peer: Peer?, scale: CGFloat) -> Value {
        .record([
            "sha1": fingerprint.map { .list($0.sha1.data().map { .int(Int($0)) }) } ?? .null,
            "sha256": fingerprint.map { .list($0.sha256.data().map { .int(Int($0)) }) } ?? .null,
            "peer": peer.map(peerRecord) ?? .null,
            "scale": .double(Double(scale)),
        ])
    }

    private static func peerRecord(_ peer: Peer) -> Value {
        guard let user = peer as? TelegramUser else {
            return .record(["title": .string(peer.compactDisplayTitle)])
        }
        return .record([
            "firstName": user.firstName.map(Value.string) ?? .null,
            "lastName": user.lastName.map(Value.string) ?? .null,
            "phone": user.phone.map(Value.string) ?? .null,
            "anonymous": .bool(user.id.isAnonymousSavedMessages),
        ])
    }
}
