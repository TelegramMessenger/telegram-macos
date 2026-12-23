import Foundation
import AppAnalytics
import LoomAppKit
import LoomUI
import FeatureNavigation

func qrStudioWriteTemporaryImage(_ image: LoomPixelImage, name: String = "qr-code.jpg") -> URL? {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
    try? FileManager.default.removeItem(at: url)
    guard let data = Platform.current.jpegData(image, quality: 0.92), (try? data.write(to: url, options: .atomic)) != nil else { return nil }
    return url
}

func qrStudioSaveImage(_ image: LoomPixelImage, window: PlatformWindow, suggestedName: String, analyticsContext: AnalyticsContext, completion: @escaping (Bool) -> Void) {
    guard let window = window as? Window, let url = qrStudioWriteTemporaryImage(image) else { completion(false); return }
    let name = (suggestedName as NSString).pathExtension.isEmpty ? suggestedName + ".jpg" : suggestedName
    FeatureFilePanelsHooks.savePanel(file: url.path, ext: "jpg", for: window, defaultName: name, analyticsContext: analyticsContext, completion: { path in
        if let path { completion(FileManager.default.fileExists(atPath: path)) }
    })
}

func qrStudioCopyImage(_ image: LoomPixelImage) {
    Platform.current.pasteboard.write(fileURLs: [], images: [PlatformImage(image)])
}
