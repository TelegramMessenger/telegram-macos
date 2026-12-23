import Foundation
import LoomCore

struct ClientBackdrop: Hashable {
    private static let side = 96
    private static let points: [(x: Double, y: Double)] = [(0.80, 0.90), (0.35, 0.75), (0.20, 0.10), (0.65, 0.25)]
    private static var pictures: [ClientBackdrop: ClientImage] = [:]
    static let classic: [UInt32] = [0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884]
    static var current = ClientBackdrop(classic)

    let colors: [UInt32]
    let rotation: Int

    init(_ colors: [UInt32], rotation: Int = 0) {
        self.colors = colors.prefix(4).map { $0 & 0xff_ffff }
        self.rotation = rotation
    }

    func draw(_ canvas: Canvas, _ rect: CGRect, _ radii: Radii = Radii()) {
        guard Set(colors).count > 1 else { return canvas.fill(rect, radii, Ink(rgb: colors.first ?? 0)) }
        if let picture = Self.pictures[self] { return picture.draw(canvas, rect, radii) }
        let picture = ClientImage()
        picture.show(Self.side, Self.side, pixels(Self.side))
        if Self.pictures.count >= 256 { Self.pictures = [:] }
        Self.pictures[self] = picture
        picture.draw(canvas, rect, radii)
    }

    func pixels(_ side: Int) -> [UInt8] {
        let inks = colors.map { [Double($0 >> 16 & 255), Double($0 >> 8 & 255), Double($0 & 255)] }
        var result: [UInt8] = []
        result.reserveCapacity(side * side * 4)
        for row in 0 ..< side {
            for column in 0 ..< side {
                let x = (Double(column) + 0.5) / Double(side), y = (Double(row) + 0.5) / Double(side)
                let shares = inks.count > 2 ? spread(x, y) : slope(x, y)
                for part in 0 ..< 3 { result.append(UInt8(max(0, min(255, zip(inks, shares).reduce(0) { $0 + $1.0[part] * $1.1 }.rounded())))) }
                result.append(255)
            }
        }
        return result
    }

    private func slope(_ x: Double, _ y: Double) -> [Double] {
        let angle = Double(rotation) * .pi / 180
        let share = max(0, min(1, 0.5 - (x - 0.5) * sin(angle) + (y - 0.5) * cos(angle)))
        return [1 - share, share]
    }

    private func spread(_ x: Double, _ y: Double) -> [Double] {
        let dx = x - 0.5, dy = y - 0.5, swirl = 0.35 * hypot(dx, dy), turn = swirl * swirl * 6.4
        let px = max(0, min(1, 0.5 + dx * cos(turn) - dy * sin(turn))), py = max(0, min(1, 0.5 + dx * sin(turn) + dy * cos(turn)))
        let shares = zip(colors, Self.points).map { pow(max(0, 0.92 - hypot(px - $1.x, py - $1.y)), 3) }
        let whole = shares.reduce(0, +)
        return shares.map { $0 / (whole > 0 ? whole : 1) }
    }
}
