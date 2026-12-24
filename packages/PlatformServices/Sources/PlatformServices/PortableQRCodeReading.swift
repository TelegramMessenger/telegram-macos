import Foundation

final class PortableQRCodeReading: PlatformQRCodeReading {
    static let shared = PortableQRCodeReading()

    private static let maximumCodes = 64
    private static let maximumWork = 2_000_000

    func codes(in image: PlatformImage) -> [PlatformQRCode] {
        let levels = QRCodePicture.levels(of: image)
        var work = Self.maximumWork, grids: [QRCodeGrid] = [], codes: [PlatformQRCode] = []
        for corners in QRCodeCorners.groups(of: QRCodePicture.finderPatterns(in: levels)) where work > 0 && codes.count < Self.maximumCodes {
            let centers = [corners.first, corners.right, corners.below].map(\.center)
            guard !grids.contains(where: { centers.contains(where: $0.contains) }) else { continue }
            work -= 1000
            guard let grid = QRCodeGrid(corners, in: levels) else { continue }
            work -= grid.version.size * grid.version.size * 4
            guard let (message, isMirrored) = grid.message() else { continue }
            grids.append(grid)
            guard !message.text.isEmpty else { continue }
            func corner(_ x: Double, _ y: Double) -> CGPoint {
                let place = isMirrored ? grid.corner(y, x) : grid.corner(x, y)
                return CGPoint(x: min(max(0, place.x / Double(image.width)), 1), y: min(max(0, 1 - place.y / Double(image.height)), 1))
            }
            codes.append(PlatformQRCode(text: message.text, bytes: Data(message.bytes), topLeft: corner(0, 0), topRight: corner(1, 0), bottomLeft: corner(0, 1), bottomRight: corner(1, 1)))
        }
        return codes
    }
}
