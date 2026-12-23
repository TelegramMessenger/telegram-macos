import Colors
import Foundation
import LoomAppKit
import LoomUI

final class ConfirmationParticleField {
    private static let program = LoomHostedSpritePipeline(name: "lockdown")
    let pipeline: LoomHostedSpritePipeline?
    private(set) var caption: LoomHostedSpritePipeline.Mask?

    init(pipeline: LoomHostedSpritePipeline? = ConfirmationParticleField.program) {
        self.pipeline = pipeline
    }

    func prepareCaption(_ label: LoomCoreTextBackend.Label, rect: CGRect, scale: CGFloat) {
        caption = pipeline?.mask(rect: rect, scale: scale) { context in
            label.draw(in: CGRect(origin: .zero, size: rect.size), context: context)
        }
    }

    func present(_ frame: ConfirmationParticleFrame, scale: CGFloat, background: PlatformColor,
                 track: LoomHostedMetalLayer, ash: LoomHostedMetalLayer) -> (() -> CGImage?)? {
        guard let pipeline, frame.values.count == ConfirmationParticles.stateCount else { return nil }
        let rgb = background.sRGB
        let color = SIMD4<Float>(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), 1)
        let phase = Float(ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 1.6))
        let rect = caption?.rect ?? .zero
        let uniforms = frame.uniforms(color: color, scale: scale, phase: phase, caption: rect)
        return pipeline.present(on: track, overlay: ash, mask: caption, values: frame.values, instances: frame.spriteBuffer, uniforms: uniforms) {
            let canvas = ash.boundsSize
            let origin = track.convert(CGPoint(x: 0, y: ConfirmationParticles.overflow + CGFloat(frame.height)), to: ash)
            return frame.uniforms(color: color, scale: scale, phase: phase, caption: rect, canvas: canvas,
                                  origin: CGPoint(x: origin.x, y: canvas.height - origin.y))
        }
    }
}
