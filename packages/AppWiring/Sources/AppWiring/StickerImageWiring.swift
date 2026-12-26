import AppAnalytics
import EntertainmentUI
import FeatureNavigation
import Foundation
import ImageCanvasUI
import InputDataUI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages

private func stickerImage(_ url: URL, _ size: CGSize) -> EntertainmentStickerImage {
    EntertainmentStickerImage(url: url, dimensions: PixelDimensions(width: Int32(size.width), height: Int32(size.height)))
}

func presentStickerImageEditor(context: any AccountContextProtocol, window: HandlerWindow, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?,
                               doneMenu: ((EntertainmentStickerImage, @escaping () -> Void) -> [ContextMenuItem])?, completion: @escaping (EntertainmentStickerImage) -> Void) {
    let presentation = analyticsContext.beginPresentation()
    FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + ["webp"], allowMultiple: false, for: window, analyticsContext: analyticsContext, cancelled: { journey?.cancel() }, completion: { paths in
        defer { withExtendedLifetime(presentation) {} }
        guard let paths else { journey?.discard(); return }
        guard let path = paths.first else { journey?.fail(.imageUnreadable); return }
        _ = isolatedImageSignal(URL(fileURLWithPath: path)).start(next: { image in
            guard let image else { journey?.fail(.imageUnreadable); return }
            journey?.imageSelected()
            let cutout = ImageCutout(image, window: window) { completion(stickerImage($0, $1)) }
            cutout.doneMenu = doneMenu.map { menu in { menu(stickerImage($0, $1), $2) } }
            cutout.presented = { journey?.editorShown() }
            cutout.cancelled = { journey?.cancel() }
            cutout.prepared = { journey?.editorApplied(mode: $0 ? .cutout : .wholeImage) }
            cutout.failed = { journey?.blocked(.preparation) }
            guard let controller = LoomScreens.modal("imagecanvas.cutout", context: context, state: ["allowsWholeImage": true], native: ["cutout": cutout]) else {
                journey?.fail(.preparation)
                presentation.end()
                return
            }
            controller.screen.analyticsContext = analyticsContext
            let onDeinit = controller.onDeinit
            controller.onDeinit = {
                onDeinit?()
                journey?.endEditor()
                presentation.end()
            }
            LoomScreens.present(controller, for: window, style: .alert)
        })
    })
}
