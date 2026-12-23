import Foundation
import FoundationUtils
import LoomAppKit
import LoomUI
import PlatformServices
import TelegramTheme

private var isPickingPicture = false

public func pickImage(for window: PlatformWindow, maxSize: CGSize = CGSize(width: 640, height: 640), presentation: FilePanelPresentationProvider? = nil, completion: @escaping (LoomImage?) -> Void) {
    let presentation = (presentation ?? FilePanelsHooks.beginPresentation)?(.photoPicker)
    guard !isPickingPicture, let taker = Platform.current.filePanels as? PlatformPictureTaking else {
        defer { presentation?.end() }
        completion(nil)
        return
    }
    isPickingPicture = true
    taker.takePicture(maximumSize: maxSize, for: window, appearance: theme.colors.appearance, willPresent: { presentation?.show($0) }) { picker, picture in
        defer { presentation?.end() }
        presentation?.hide(picker)
        isPickingPicture = false
        completion(picture.flatMap { picture in
            guard let image = picture.cgImage else { return nil }
            let size = picture.size.aspectFilled(CGSize(width: 640, height: 640))
            return LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { $0.draw(LoomImage(image, size: picture.size).precomposed(), in: size.bounds) })
                .map { LoomImage($0, size: size) }
        })
    }
}
