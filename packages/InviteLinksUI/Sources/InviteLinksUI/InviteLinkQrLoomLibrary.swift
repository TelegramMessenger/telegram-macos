import Cocoa
import ColorPalette
import FilePanelHooks
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import QRCodeUtils
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

final class InviteLinkQrLoomLibrary: LoomImageSource {
    private let context: any AccountContextProtocol
    private let link: String
    private let export = MetaDisposable()
    private var preparedShare: URL?

    private init(context: any AccountContextProtocol, link: String) {
        self.context = context
        self.link = link
    }

    deinit {
        export.dispose()
        if let preparedShare {
            try? FileManager.default.removeItem(at: preparedShare)
        }
    }

    static func make(context: any AccountContextProtocol, link: String) -> (libraries: LoomLibraries, images: LoomImageSource, onResult: (Value) -> Void) {
        let qr = InviteLinkQrLoomLibrary(context: context, link: link)
        let libraries = LoomLibraries([LoomTelegramLibraries.inviteQr])
        libraries.implementAction("inviteQr.copyLink") { _, _ in
            copyToClipboard(link)
        }
        libraries.implementAction("inviteQr.copyImage") { args, call in
            let event = args[0].text
            qr.withExport { image in
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                let size = NSSize(width: image.width, height: image.height)
                if pasteboard.writeObjects([NSImage(cgImage: image, size: size)]) {
                    call.send(event, [])
                }
            }
        }
        libraries.implementAction("inviteQr.saveImage") { _, _ in
            qr.withExport { image in
                guard let file = writePNG(image) else { return }
                FeatureFilePanelsHooks.savePanel(file: file.path, ext: "png", for: context.window, defaultName: "qr-code.png", completion: { _ in
                    try? FileManager.default.removeItem(at: file)
                })
            }
        }
        libraries.implementAction("inviteQr.prepareShare") { args, call in
            let event = args[0].text
            guard qr.preparedShare == nil else { return }
            qr.withExport { [weak qr] image in
                guard let qr, let file = writePNG(image) else { return }
                qr.preparedShare = file
                call.send(event, [])
            }
        }
        return (libraries, qr, qr.shareResult)
    }

    private func shareResult(_ result: Value) {
        guard result.asString == "share", let file = preparedShare else { return }
        preparedShare = nil
        let context = context
        let link = link
        DispatchQueue.main.async {
            AppActions.perform(.inviteLinksShareQrImage, context, (file.path, link, context.window))
        }
    }

    private func withExport(_ receive: @escaping (CGImage) -> Void) {
        export.set(Self.image(link: link, size: CGSize(width: 768, height: 768), scale: 1, cap: theme.icons.login_qr_cap).start(next: { image in
            if let image { receive(image) }
        }))
    }

    func handles(_ name: String) -> Bool {
        name == "inviteQr:preview"
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard handles(name) else { return nil }
        let disposable = Self.preview(link: link, size: size, scale: scale).start(next: { update($0, false) })
        return LoomImageRequest(cancel: { disposable.dispose() })
    }

    static func preview(link: String, size: CGSize, scale: CGFloat) -> Signal<CGImage?, NoError> {
        image(link: link, size: size, scale: scale, cap: theme.icons.login_qr_empty_cap)
    }

    private static func image(link: String, size: CGSize, scale: CGFloat, cap: CGImage?) -> Signal<CGImage?, NoError> {
        qrCode(string: link, color: dayClassicPalette.text, backgroundColor: dayClassicPalette.background, icon: .custom(cap))
        |> map { _, generate in
            generate(TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale))?.generateImage()
        }
        |> deliverOnMainQueue
    }

    private static func writePNG(_ image: CGImage) -> URL? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("invite-qr-\(UUID().uuidString).png")
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        return file
    }
}
