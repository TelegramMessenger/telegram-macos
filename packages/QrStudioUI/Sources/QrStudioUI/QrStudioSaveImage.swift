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
    guard let bytes = qrStudioJPEG(image) else { completion(false); return }
    let name = (suggestedName as NSString).pathExtension.isEmpty ? suggestedName + ".jpg" : suggestedName
    FeatureFilePanelsHooks.savePanel(.data(bytes), as: name, for: window, analyticsContext: analyticsContext, completion: { path in
        if let path { completion(FileManager.default.fileExists(atPath: path)) }
    })
}

func qrStudioCopyImage(_ image: LoomPixelImage) {
    Platform.current.pasteboard.write(fileURLs: [], images: [PlatformImage(image)])
}
