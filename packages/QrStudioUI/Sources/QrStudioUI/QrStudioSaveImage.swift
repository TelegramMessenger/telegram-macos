import Foundation
import AppAnalytics
import ImageIO
import LoomAppKit
import FeatureNavigation

func qrStudioWriteTemporaryImage(_ image: CGImage, name: String = "qr-code.jpg") -> URL? {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
    try? FileManager.default.removeItem(at: url)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality as String: 0.92] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? url : nil
}

func qrStudioSaveImage(_ image: CGImage, window: PlatformWindow, suggestedName: String, analyticsContext: AnalyticsContext, completion: @escaping (Bool) -> Void) {
    guard let window = window as? Window, let url = qrStudioWriteTemporaryImage(image) else { completion(false); return }
    let name = (suggestedName as NSString).pathExtension.isEmpty ? suggestedName + ".jpg" : suggestedName
    FeatureFilePanelsHooks.savePanel(file: url.path, ext: "jpg", for: window, defaultName: name, analyticsContext: analyticsContext, completion: { path in
        if let path { completion(FileManager.default.fileExists(atPath: path)) }
    })
}

func qrStudioCopyImage(_ image: CGImage) {
    Platform.current.pasteboard.write(fileURLs: [], images: [PlatformImage(image)])
}
