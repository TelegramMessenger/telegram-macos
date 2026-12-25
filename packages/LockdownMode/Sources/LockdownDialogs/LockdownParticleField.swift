import Colors
import Foundation
import InputDataUI
import LoomCore
import LoomUI

final class ConfirmationParticleField {
    private static let program = Hosts.current.spriteProgram("lockdown")
    let pipeline: SpriteProgram?
    private(set) var caption: SpriteMask?

    init(pipeline: SpriteProgram? = ConfirmationParticleField.program) {
        self.pipeline = pipeline
    }

    func prepareCaption(_ label: LoomCoreTextBackend.Label, rect: CGRect, scale: CGFloat) {
        caption = pipeline?.mask(label, rect: rect, scale: scale)
    }

    func present(_ frame: ConfirmationParticleFrame, scale: CGFloat, background: PlatformColor,
                 track: SpriteSurface, ash: SpriteSurface) -> (() -> LoomPixelImage?)? {
        guard let pipeline, frame.values.count == ConfirmationParticles.stateCount else { return nil }
        let rgb = background.sRGB
        let color = SIMD4<Float>(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), 1)
        let phase = Float(ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 1.6))
        let rect = caption?.rect ?? .zero
        let uniforms = frame.uniforms(color: color, scale: scale, phase: phase, caption: rect)
        return pipeline.draw(on: track, overlay: ash, mask: caption, values: frame.values, instances: frame.spriteBuffer, uniforms: uniforms) {
            let canvas = ash.boundsSize
            let origin = track.point(CGPoint(x: 0, y: ConfirmationParticles.overflow + CGFloat(frame.height)), in: ash)
            return frame.uniforms(color: color, scale: scale, phase: phase, caption: rect, canvas: canvas,
                                  origin: CGPoint(x: origin.x, y: canvas.height - origin.y))
        }
    }
}
