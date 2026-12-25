import Foundation
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit

public final class CameraPictureLayer: SimpleLayer, PlatformVideoSurface {
    private let waiting = Atomic<LoomPixelImage??>(value: nil)

    public func setAspectFill(_ fill: Bool) {
        masksToBounds = true
        contentsGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    public func show(_ frame: PlatformVideoFrame) { frame.picture?.cgImage.map { present($0) } }
    public func clear() { present(nil) }

    private func present(_ picture: LoomPixelImage?) {
        guard waiting.swap(.some(picture)) == nil else { return }
        DispatchQueue.main.async { [weak self] in
            if let self, let next = self.waiting.swap(nil) { self.contents = next }
        }
    }
}
