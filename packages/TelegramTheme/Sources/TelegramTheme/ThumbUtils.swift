import Foundation
import LoomCore
import FoundationUtils; import Colors

public let playerPlayThumb = ThemeGlyph.play.precomposed(.white)

public enum PreviewOptions: UInt32 {
    case media = 1
    case file = 8
}

public func takeSenderOptions(for urls:[URL]) -> [PreviewOptions] {
    var options:[PreviewOptions] = []
    for url in urls {
        let mime = MIMEType(url.path)
        let isImage = mime.hasPrefix("image")
        if isImage {
            guard let size = ThemePictures.size(of: url) else {
                continue
            }
            if size.width / 10 > size.height || size.height < 40 || size.height / 10 > size.width || size.width < 40 {
                continue
            }
            if mime == "image/webp" {
                options.removeAll(where: { $0 == .media })
                continue
            }
        }

        let media = isImage || mime.hasSuffix("gif") || mime.hasPrefix("video/mp4") || mime.hasPrefix("video/mov") || mime.hasSuffix("m4v")
        let option: PreviewOptions = media ? .media : .file
        if !options.contains(option) {
            options.append(option)
        }
    }

    if options.isEmpty {
        options.append(.file)
    }
    
    return options
}
