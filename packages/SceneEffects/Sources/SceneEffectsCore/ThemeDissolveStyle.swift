import Foundation
import SceneSimulation

public struct ThemeDissolveUniforms: Equatable {
    public var viewWidth: Float
    public var viewHeight: Float
    public var columns: Float
    public var rows: Float
    public var block: Float
    public var time: Float
    public var sweep: Float
    public var jitter: Float
    public var ragged: Float
    public var drag: Float
    public var kick: Float
    public var lifeMin: Float
    public var lifeMax: Float
    public var seed: Float
    public var windX: Float
    public var windY: Float
    public var speckFraction: Float
    public var vanish: Float
    public var mirror: Float
    public var radial: Float
    public var originX: Float
    public var originY: Float

    public var values: [Float] {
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

    public var duration: Double {
        return Double(sweep + lifeMax)
    }

    public func grid(for size: CGSize) -> (block: CGFloat, columns: Int, rows: Int) {
        guard let grid = DustGrid(size: size, block: block, limit: maxBlocks) else { return (1, 1, 1) }
        return (grid.block, grid.columns, grid.rows)
    }

    public func uniforms(size: CGSize, block: CGFloat, columns: Int, rows: Int, time: Float, seed: Float, mirrored: Bool) -> ThemeDissolveUniforms {
        return ThemeDissolveUniforms(viewWidth: Float(size.width), viewHeight: Float(size.height), columns: Float(columns), rows: Float(rows), block: Float(block), time: time, sweep: sweep, jitter: jitter, ragged: ragged, drag: drag, kick: kick, lifeMin: lifeMin, lifeMax: lifeMax, seed: seed, windX: windX, windY: windY, speckFraction: speckFraction, vanish: vanish, mirror: mirrored ? 1 : 0, radial: radial ? 1 : 0, originX: Float(size.width / 2), originY: Float(size.height / 2))
    }
}

public struct ThemeDissolvePlan {
    public let duration: Double
    public let instances: Int
    private let initial: ThemeDissolveUniforms
    public var mirrored: Bool { initial.mirror != 0 }

    public init(style: ThemeDissolveStyle, size: CGSize, intoDark: Bool, bubbled: Bool?) {
        let grid = style.grid(for: size)
        instances = grid.columns * grid.rows
        let seed = (grid.columns * 257 + grid.rows * 131) % 60_000
        duration = style.duration
        initial = style.uniforms(size: size, block: grid.block, columns: grid.columns, rows: grid.rows,
                                 time: 0, seed: Float(seed), mirrored: bubbled ?? !intoDark)
    }

    public func frame(at time: Float) -> ThemeDissolveUniforms {
        var frame = initial
        frame.time = time
        return frame
    }
}
