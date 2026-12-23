import Foundation
import SceneSimulation

struct ThemeDissolveUniforms: Equatable {
    var viewWidth: Float
    var viewHeight: Float
    var columns: Float
    var rows: Float
    var block: Float
    var time: Float
    var sweep: Float
    var jitter: Float
    var ragged: Float
    var drag: Float
    var kick: Float
    var lifeMin: Float
    var lifeMax: Float
    var seed: Float
    var windX: Float
    var windY: Float
    var speckFraction: Float
    var vanish: Float
    var mirror: Float
    var radial: Float
    var originX: Float
    var originY: Float

    var values: [Float] {
        [viewWidth, viewHeight, columns, rows, block, time, sweep, jitter, ragged, drag, kick,
         lifeMin, lifeMax, seed, windX, windY, speckFraction, vanish, mirror, radial, originX, originY]
    }
}

public struct ThemeDissolveStyle {
    public var sweep: Float = 0.38
    public var jitter: Float = 0.18
    public var ragged: Float = 0.16
    public var drag: Float = 3.9
    public var kick: Float = 125
    public var lifeMin: Float = 0.32
    public var lifeMax: Float = 0.6
    public var windX: Float = -1500
    public var windY: Float = 870
    public var speckFraction: Float = 0.04
    public var vanish: Float = 0.09
    public var block: CGFloat = 2
    public var maxBlocks: Int = 480_000
    public var radial: Bool = false

    public static var radialFromCenter: ThemeDissolveStyle {
        var style = ThemeDissolveStyle()
        style.radial = true
        style.sweep = 0.55
        style.jitter = 0.12
        style.ragged = 0.1
        style.kick = 150
        style.windX = 0
        style.windY = 0
        style.lifeMin = 0.4
        style.lifeMax = 0.75
        return style
    }

    public init() {
    }

    var duration: Double {
        return Double(sweep + lifeMax)
    }

    func grid(for size: CGSize) -> (block: CGFloat, columns: Int, rows: Int) {
        guard let grid = DustGrid(size: size, block: block, limit: maxBlocks) else { return (1, 1, 1) }
        return (grid.block, grid.columns, grid.rows)
    }

    func uniforms(size: CGSize, block: CGFloat, columns: Int, rows: Int, time: Float, seed: Float, mirrored: Bool) -> ThemeDissolveUniforms {
        return ThemeDissolveUniforms(viewWidth: Float(size.width), viewHeight: Float(size.height), columns: Float(columns), rows: Float(rows), block: Float(block), time: time, sweep: sweep, jitter: jitter, ragged: ragged, drag: drag, kick: kick, lifeMin: lifeMin, lifeMax: lifeMax, seed: seed, windX: windX, windY: windY, speckFraction: speckFraction, vanish: vanish, mirror: mirrored ? 1 : 0, radial: radial ? 1 : 0, originX: Float(size.width / 2), originY: Float(size.height / 2))
    }
}

struct ThemeDissolvePlan {
    let duration: Double
    let instances: Int
    private let initial: ThemeDissolveUniforms
    var mirrored: Bool { initial.mirror != 0 }

    init(style: ThemeDissolveStyle, size: CGSize, intoDark: Bool, bubbled: Bool?) {
        let grid = style.grid(for: size)
        instances = grid.columns * grid.rows
        let seed = (grid.columns * 257 + grid.rows * 131) % 60_000
        duration = style.duration
        initial = style.uniforms(size: size, block: grid.block, columns: grid.columns, rows: grid.rows,
                                 time: 0, seed: Float(seed), mirrored: bubbled ?? !intoDark)
    }

    func frame(at time: Float) -> ThemeDissolveUniforms {
        var frame = initial
        frame.time = time
        return frame
    }
}
