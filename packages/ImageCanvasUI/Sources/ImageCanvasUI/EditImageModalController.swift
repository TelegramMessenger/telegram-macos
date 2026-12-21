import AppAnalytics
import Foundation
import ImageDecodeXPC
import CoreGraphics
import InputDataUI
import SwiftSignalKit
import TelegramContext

extension ImageCanvasLoomScreens {
    static func photo(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let url: URL = args.native("url"), let image: CGImage = args.native("image") else { return nil }
        let data = args.native("data") ?? EditedImageData(originalUrl: url)
        let settings: EditControllerSettings = args.state["avatar"] == .bool(true) ? .avatar : args.native("settings") ?? .plain
        guard let canvas = ImageCanvasHost(environment, account: context, image: image, data: data, settings: settings) else { return nil }
        canvas.confirm = args.native("confirm")
        canvas.allowsAnimation = args.state["allowsAnimation"] == .bool(true)
        if let apply: (URL, (any Equatable)?) -> Void = args.native("apply") {
            canvas.finished = { apply($0, $1) }
        } else {
            canvas.finished = args.native("finished")
        }
        canvas.cancelled = args.native("cancelled")
        return canvas.configuration(context, title: args.native("doneString"), cutout: args.state["canCutOut"] == .bool(true),
            analytics: args.native("analytics"), close: args.native("close") ?? {})
    }
}

public func loadEditImageModalController(
    _ path: URL,
    context: any AccountContextProtocol,
    defaultData: EditedImageData? = nil,
    settings: EditControllerSettings = .plain,
    doneString: String? = nil,
    confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)? = nil,
    canCutOut: Bool = false,
    allowsAnimation: Bool = false,
    analyticsContext: AnalyticsContext? = nil,
    onResult: @escaping (URL, EditedImageData?) -> Void = { _, _ in },
    onCancelled: (() -> Void)? = nil,
    onClose: @escaping () -> Void = {},
    completion: @escaping (ModalPresentable?) -> Void
) {
    ImageDecodeClient.synchronousQueue.async {
        let image = isolatedEditorImage(contentsOf: path)
        DispatchQueue.main.async {
            completion(image.flatMap { image in
                LoomScreens.modal("avatar.editimage", context: context, state: ["canCutOut": .bool(canCutOut), "allowsAnimation": .bool(allowsAnimation)],
                    native: ["url": path, "image": image, "data": defaultData as Any, "settings": settings, "doneString": doneString as Any,
                        "confirm": confirm as Any, "analytics": analyticsContext as Any, "finished": onResult, "cancelled": onCancelled as Any, "close": onClose])
            })
        }
    }
}
