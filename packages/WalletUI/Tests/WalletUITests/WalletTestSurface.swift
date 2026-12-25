import Foundation
import LoomCore
@testable import LoomUI
import XCTest

#if canImport(AppKit)
enum WalletTestSurface {
    static func install() {}
}
#else
enum WalletTestSurface {
    private static let installed: Void = {
        LoomPictureBackends.current = PictureSizes()
        LoomView.makeSurface = { SecretTextSurface($0) }
    }()

    static func install() {
        _ = installed
    }
}

private final class PictureSizes: LoomPictureBackend {
    func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }

    func image(from data: Data, size: CGSize?, scale: CGFloat) -> LoomPixelImage? {
        let header = [UInt8](data.prefix(24))
        guard header.count == 24, header.starts(with: [0x89, 0x50, 0x4e, 0x47]) else { return nil }
        let side = { (offset: Int) in header[offset ..< offset + 4].reduce(0) { $0 << 8 | Int($1) } }
        let width = side(16), height = side(20)
        guard (1 ... 4096).contains(width), (1 ... 4096).contains(height) else { return nil }
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 0, count: width * height * 4))
    }
}

private final class SecretTextSurface: LoomViewSurface {
    let session: LoomLayoutSession
    var inputCaptureHint: String?
    private(set) var secretTexts: [String: String] = [:]
    private let text: TextSystem

    init(_ request: LoomViewSurfaceRequest) {
        text = TextSystem(theme: request.context.theme)
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: text, environment: request.environment,
                                    libraries: request.context.libraries, trust: request.trust, visibleRowsOnly: request.context.virtualizesLists)
    }

    func wear(_ theme: LoomTheme) { text.theme = theme }

    func setSecretText(_ value: String?, for name: String) {
        secretTexts[name] = value
        _ = LoomSecretText.change(name, in: session.runtime.root, stored: text.setSecretText(value, for: name)) { $0.invalidateLayout() }
    }
}
#endif
