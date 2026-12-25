import Foundation
import AppAnalytics
import LoomCore
import LoomUI
import PlatformServices
import FeatureNavigation

func qrStudioJPEG(_ image: LoomPixelImage) -> Data? {
    Platform.current.jpegData(image, quality: 0.92)
}

func qrStudioSaveImage(_ image: LoomPixelImage, window: PlatformWindow, suggestedName: String, analyticsContext: AnalyticsContext, completion: @escaping (Bool) -> Void) {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("qr-code-\(UUID().uuidString).jpg")
    guard let bytes = qrStudioJPEG(image), (try? bytes.write(to: url, options: .atomic)) != nil else { completion(false); return }
    let name = (suggestedName as NSString).pathExtension.isEmpty ? suggestedName + ".jpg" : suggestedName
    FeatureFilePanelsHooks.savePanel(file: url.path, ext: "jpg", for: window, defaultName: name, analyticsContext: analyticsContext, completion: { path in
        if path != url.path { try? FileManager.default.removeItem(at: url) }
        if let path { completion(FileManager.default.fileExists(atPath: path)) }
    })
}

func qrStudioCopyImage(_ image: LoomPixelImage) {
    Platform.current.pasteboard.write(fileURLs: [], images: [PlatformImage(image)])
}
