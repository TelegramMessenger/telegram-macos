import Foundation
import InlineStickerLayer

final class PanelPreviewReleaser {
    static let batchSize = 12

    private var generation: Int = 0

    func schedule(_ layers: @escaping () -> [InlineStickerItemLayer]) {
        self.generation += 1
        let generation = self.generation
        DispatchQueue.main.asyncAfter(deadline: .now() + InlineStickerItemLayer.previewReleaseDelay, execute: { [weak self] in
            guard let self, self.generation == generation else {
                return
            }
            self.release(layers().filter { $0.holdsReleasablePreview }, from: 0, generation: generation)
        })
    }

    func cancel() {
        self.generation += 1
    }

    private func release(_ layers: [InlineStickerItemLayer], from start: Int, generation: Int) {
        guard self.generation == generation, start < layers.count else {
            return
        }
        let end = min(layers.count, start + PanelPreviewReleaser.batchSize)
        for index in start ..< end {
            layers[index].releasePreview()
        }
        if end < layers.count {
            DispatchQueue.main.async { [weak self] in
                self?.release(layers, from: end, generation: generation)
            }
        }
    }
}
