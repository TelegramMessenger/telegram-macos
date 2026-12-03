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

struct SecretChatKeyIdenticon: Equatable {
    static let rowSide: CGFloat = 24
    let fingerprint: SecretChatKeyFingerprint
    let image: CGImage

    static func == (lhs: SecretChatKeyIdenticon, rhs: SecretChatKeyIdenticon) -> Bool {
        lhs.fingerprint == rhs.fingerprint && lhs.image.width == rhs.image.width
    }

    var imageName: String {
        let hex = SecretChatKeyLoomLibrary.hexParts(fingerprint)
        return PeerInfoLoomRowsImages.secretKeyPrefix + hex[0] + hex[2] + ":\(image.width)"
    }
}

enum SecretChatKeyLoomLibrary {
    static func fingerprint(context: any AccountContextProtocol, peerId: PeerId) -> Signal<SecretChatKeyFingerprint?, NoError> {
        context.account.postbox.combinedView(keys: [.peerChatState(peerId: peerId)])
            |> map { view -> SecretChatKeyFingerprint? in
                let chatState = view.views[.peerChatState(peerId: peerId)] as? PeerChatStateView
                return (chatState?.chatState?.getLegacy() as? SecretChatState)?.keyFingerprint
            }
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

    static func hexParts(_ fingerprint: SecretChatKeyFingerprint) -> [String] {
        let keySignatureData = fingerprint.sha1.data()
        let additionalSignature = fingerprint.sha256.data()
        var data = Data()
        data.append(keySignatureData)
        data.append(additionalSignature)
        return [
            (data.subdata(in: 0 ..< 8) as NSData).stringByEncodingInHex(),
            (data.subdata(in: 8 ..< 16) as NSData).stringByEncodingInHex(),
            (additionalSignature.subdata(in: 0 ..< 8) as NSData).stringByEncodingInHex(),
            (additionalSignature.subdata(in: 8 ..< 16) as NSData).stringByEncodingInHex(),
        ]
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
                guard let fingerprint, let peer = peerViewMainPeer(peerView) else {
                    update(.record(["ready": .bool(false)]))
                    return
                }
                identicon = Self.identicon(fingerprint, side: 264 * scale)
                let hex = hexParts(fingerprint)
                update(.record([
                    "ready": .bool(true),
                    "image": .string("secretChatKey:identicon:" + hex[0] + hex[2] + ":\(Int(scale))"),
                    "hex": .string(hex.joined(separator: "\n")),
                    "title": .string(peer.compactDisplayTitle),
                ]))
            })
            return { disposable.dispose() }
        }
        return libraries
    }
}
