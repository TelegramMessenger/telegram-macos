import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramCore

public protocol StoryCanvasEdits {
    var hasAnimation: Bool { get }
    var mediaAreas: [MediaArea] { get }
    func forPosting() -> any StoryCanvasEdits
    func archive() throws -> Data
    func renderPhoto(_ image: LoomPixelImage) -> LoomPixelImage
    func videoOverlay(size: CGSize) -> ((Double) -> LoomPixelImage?)?
    func animatedPhoto(_ image: LoomPixelImage) -> LoomHostedArtwork
    func animatedPhotoFrames(_ image: LoomPixelImage) -> ((Double) -> LoomPixelImage?)?
    func renderAnimatedPhoto(_ image: LoomPixelImage) -> Signal<URL?, NoError>
}
