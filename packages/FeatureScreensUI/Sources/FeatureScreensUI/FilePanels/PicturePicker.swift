import LoomUI; import FoundationUtils
import TelegramTheme
import Quartz

fileprivate class PickerObserver: NSObject {
    fileprivate var completion: ((NSImage?) -> Void)?, hide: ((AnyObject) -> Void)?
    
    @objc fileprivate func validated(_ picker:IKPictureTaker, _ code:Int, _:Any?) {
        guard let completion = self.completion else { return }
        self.completion = nil
        self.hide?(picker)
        self.hide = nil
        if activePicturePicker === self { activePicturePicker = nil }
        if code == NSApplication.ModalResponse.OK.rawValue {
            var image = picker.outputImage()
            if let img = image {
                let size = img.size.aspectFilled(NSMakeSize(640, 640))
                let resized = LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { $0.draw(LoomImage(img).precomposed(), in: size.bounds) })!
                image = NSImage(cgImage: resized, size: size)
            }
            completion(image)
        } else { completion(nil) }
    }
}

private var activePicturePicker: PickerObserver?

public func pickImage(for window:NSWindow, maxSize:NSSize = NSMakeSize(640, 640), presentation: FilePanelPresentationProvider? = nil, completion:@escaping (NSImage?) -> Void) {
    let presentation = (presentation ?? FilePanelsHooks.beginPresentation)?(.photoPicker)
    guard activePicturePicker == nil else {
        defer { presentation?.end() }
        completion(nil)
        return
    }
    let observer = PickerObserver()
    activePicturePicker = observer
    let taker:IKPictureTaker = IKPictureTaker.pictureTaker()
    taker.setValue(NSNumber(value: true), forKey: IKPictureTakerShowEffectsKey)
    taker.setValue(NSValue(size: maxSize), forKey: IKPictureTakerOutputImageMaxSizeKey)
    observer.completion = { image in
        defer { presentation?.end() }
        completion(image)
    }
    observer.hide = presentation?.hide
    
    if let window = NSApp.window(withWindowNumber: taker.windowNumber) { window.appearance = theme.colors.appearance.nsAppearance }


    presentation?.show(taker)
    taker.beginSheet(for: window, withDelegate: observer, didEnd: #selector(PickerObserver.validated(_:_:_:)), contextInfo: nil)
}
