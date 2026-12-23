import PlatformServices
import Quartz

private final class PictureTakerObserver: NSObject {
    private static var active: Set<PictureTakerObserver> = []
    private var completion: ((AnyObject, PlatformImage?) -> Void)?

    init(_ completion: @escaping (AnyObject, PlatformImage?) -> Void) {
        self.completion = completion
        super.init()
        Self.active.insert(self)
    }

    @objc func validated(_ picker: IKPictureTaker, _ code: Int, _: Any?) {
        guard let completion else { return }
        self.completion = nil
        Self.active.remove(self)
        completion(picker, code == NSApplication.ModalResponse.OK.rawValue ? picker.outputImage().map { PlatformImage($0) } : nil)
    }
}

extension MacFilePanels: PlatformPictureTaking {
    func takePicture(maximumSize: CGSize, for window: AnyObject, appearance: PlatformAppearance, willPresent: (AnyObject) -> Void,
                     completion: @escaping (AnyObject, PlatformImage?) -> Void) {
        let taker: IKPictureTaker = IKPictureTaker.pictureTaker()
        taker.setValue(NSNumber(value: true), forKey: IKPictureTakerShowEffectsKey)
        taker.setValue(NSValue(size: maximumSize), forKey: IKPictureTakerOutputImageMaxSizeKey)
        if let window = NSApp.window(withWindowNumber: taker.windowNumber) { window.appearance = appearance.nsAppearance }
        willPresent(taker)
        taker.beginSheet(for: window as? NSWindow, withDelegate: PictureTakerObserver(completion), didEnd: #selector(PictureTakerObserver.validated(_:_:_:)), contextInfo: nil)
    }
}
