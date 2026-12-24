import Foundation; import LoomCore; import PlatformServices

public enum EditedImageExportResult: Equatable {
    case success(URL)
    case failure
}

func editImageExportToTemp(_ image: LoomPixelImage, directory: URL = URL(fileURLWithPath: NSTemporaryDirectory())) -> URL? {
    let isFloat = PlatformImage(image).storage.hasFloatingPointComponents
    let url = directory.appendingPathComponent("tg_image_\(UUID().uuidString).\(isFloat ? "tiff" : "jpeg")")
    guard let data = isFloat ? Platform.current.tiffData(image) : Platform.current.jpegData(image, quality: 0.83),
          (try? data.write(to: url, options: .atomic)) != nil else { return nil }
    return url
}
