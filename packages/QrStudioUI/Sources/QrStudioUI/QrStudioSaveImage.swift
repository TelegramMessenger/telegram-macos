import AppAnalytics
import FeatureNavigation
import Foundation
import PlatformServices

func qrStudioWriteTemporaryImage(_ image: Any, name: String = "qr-code.jpg") -> URL? {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    try? FileManager.default.removeItem(at: url)
    return Platform.current.workspace.writeJPEG(image, to: url, quality: 0.92) ? url : nil
}

func qrStudioSaveImage(_ image: Any, window: AnyObject, suggestedName: String, analyticsContext: AnalyticsContext, completion: @escaping (Bool) -> Void) {
    guard let window = window as? PlatformWindow & PlatformNamedWindow, let url = qrStudioWriteTemporaryImage(image) else { completion(false); return }
    let name = PlatformSavePanelRequest(nameFieldStringValue: suggestedName, fallbackFileExtension: url.pathExtension).nameFieldStringValue
    FeatureFilePanelsHooks.savePanel(file: url.path, ext: url.pathExtension, for: window, defaultName: name, analyticsContext: analyticsContext, completion: { path in
        if let path { completion(FileManager.default.fileExists(atPath: path)) }
    })
}

func qrStudioCopyImage(_ image: Any) {
    Platform.current.pasteboard.writeImage(image)
}
