import CLoomHost
import ClientNative
import Foundation
import LoomCore

final class ClientCode {
    private var made: (link: String, side: Int, cells: [UInt8]) = ("", 0, [])

    func draw(_ link: String, _ canvas: Canvas, _ rect: CGRect, badge: Bool) -> Bool {
        let white = Ink(1, 1, 1)
        if made.link != link {
            var cells = [UInt8](repeating: 0, count: 177 * 177)
            let text = Array(link.utf8)
            made = (link, Int(pc_qr_encode(text, text.count, &cells, cells.count)), cells)
        }
        guard made.side > 0 else { return false }
        canvas.fill(rect, Radii(10), white)
        let cell = (min(rect.width, rect.height) - 24) / CGFloat(made.side), middle = CGFloat(made.side) * cell / 2, start = CGPoint(x: rect.midX - middle, y: rect.midY - middle)
        for y in 0..<made.side {
            var x = 0
            while x < made.side {
                let first = x
                while x < made.side, made.cells[y * made.side + x] == 1 { x += 1 }
                if x > first { canvas.fill(CGRect(x: start.x + CGFloat(first) * cell, y: start.y + CGFloat(y) * cell, width: CGFloat(x - first) * cell, height: cell + 0.3), Ink(0, 0, 0)) }
                x += 1
            }
        }
        if badge, middle > 26 { canvas.fill(CGRect(x: rect.midX - 25, y: rect.midY - 25, width: 50, height: 50), Radii(25), white) }
        return true
    }
}
