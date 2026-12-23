import Foundation
import NeuralActivityMotion

final class ChatNeuralMosaicDriver: ChatNeuralFrameDriver<NeuralPixels?> {
    static let queue = DispatchQueue(label: "chat.neural.mosaic", qos: .userInteractive)

    private var cloud = ChatNeuralCloud(seed: UInt64.random(in: 1 ... UInt64.max))
    private let started = ProcessInfo.processInfo.systemUptime
    private var source: NeuralPixels?
    private var sourceChanged = false
    private var homes: [SIMD2<Float>] = []
    private var homesSize = CGSize()
    private var settleStart: Double?
    private let mosaic = NeuralMosaic()
    let radiusFactor: Float
    let tilesPerRadius: Float

    init(radiusFactor: Float, tilesPerRadius: Float) {
        self.radiusFactor = radiusFactor
        self.tilesPerRadius = tilesPerRadius
    }

    func configure(size: CGSize, scale: CGFloat) {
        lock.lock()
        configureGeometry(size: size, scale: scale)
        lock.unlock()
    }

    func setSource(_ source: NeuralPixels?) {
        lock.lock()
        self.source = source
        sourceChanged = true
        generation += 1
        lock.unlock()
    }

    func updateTimer(running: Bool) {
        updateTimer(running: running, on: Self.queue) { [weak self] in
            self?.draw()
        }
    }

    func settle() {
        lock.lock()
        if settleStart == nil {
            settleStart = ProcessInfo.processInfo.systemUptime - started
        }
        lock.unlock()
    }

    private func makeHomes(size: CGSize, radius: Float, cell: Float) {
        guard homesSize.width != size.width || homesSize.height != size.height else {
            return
        }
        homesSize = size
        homes = NeuralMosaic.homes(size: size, radius: radius, cell: cell).shuffled()
    }

    private func draw() {
        lock.lock()
        let time = ProcessInfo.processInfo.systemUptime - started
        cloud.step(to: time)
        let size = self.size, scale = self.scale
        if sourceChanged {
            mosaic.source = source
            sourceChanged = false
        }
        let built = generation
        let frame = cloud.frame(time: time, size: size)
        let radius = Float(min(size.width, size.height)) * radiusFactor
        let cell = radius / tilesPerRadius
        makeHomes(size: size, radius: radius, cell: cell)
        let homes = self.homes
        let settling = settleStart.map { 1 - NeuralMosaic.smoothstep(Float($0), Float($0) + 0.6, Float(time)) } ?? 1
        lock.unlock()
        guard size.width > 0, size.height > 0, !homes.isEmpty else {
            return
        }
        let pixels = mosaic.render(frame, homes: homes, time: Float(time), settling: settling, center: SIMD2(Float(size.width / 2), Float(size.height / 2)), radius: radius, cell: cell, size: size, scale: scale)
        deliver(pixels, built: built)
    }
}
