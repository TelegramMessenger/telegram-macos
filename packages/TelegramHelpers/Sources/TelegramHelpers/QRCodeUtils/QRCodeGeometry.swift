import Foundation

struct QRCodeSize: Equatable, Sendable {
    let width: Double
    let height: Double
}

struct QRCodeRect: Equatable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
}

struct QRCodeCorners: OptionSet, Equatable, Sendable {
    let rawValue: UInt8

    static let topLeft = QRCodeCorners(rawValue: 1 << 0)
    static let topRight = QRCodeCorners(rawValue: 1 << 1)
    static let bottomLeft = QRCodeCorners(rawValue: 1 << 2)
    static let bottomRight = QRCodeCorners(rawValue: 1 << 3)
    static let all: QRCodeCorners = [.topLeft, .topRight, .bottomLeft, .bottomRight]
}

enum QRCodeIconChoice: Equatable, Sendable {
    case none
    case cutout
    case custom

    var hasCenterCutout: Bool {
        self != .none
    }
}

struct QRCodeMatrix: Equatable, Sendable {
    let size: Int
    let modules: [Bool]

    init?(size: Int, modules: [Bool]) {
        guard size > 0, modules.count == size * size else {
            return nil
        }
        self.size = size
        self.modules = modules
    }

    init?(size: Int, bytesPerRow: Int, pixels: [UInt8]) {
        guard size > 0, bytesPerRow >= size * 4, pixels.count >= bytesPerRow * size else {
            return nil
        }
        var modules = [Bool](repeating: false, count: size * size)
        for y in 0 ..< size {
            let rowOffset = y * bytesPerRow
            for x in 0 ..< size {
                modules[y * size + x] = pixels[rowOffset + x * 4] < 255
            }
        }
        self.size = size
        self.modules = modules
    }

    subscript(x: Int, y: Int) -> Bool {
        guard x >= 0, x < size, y >= 0, y < size else {
            return false
        }
        return modules[y * size + x]
    }
}

struct QRCodeCell: Equatable, Sendable {
    let x: Int
    let y: Int
    let isFilled: Bool
    let corners: QRCodeCorners
}

struct QRCodeMarker: Equatable, Sendable {
    let outerRect: QRCodeRect
    let outerCornerRadius: Double
    let lineWidth: Double
    let innerRect: QRCodeRect
    let innerCornerRadius: Double
}

struct QRCodeCutout: Equatable, Sendable {
    let moduleCount: Int
    let rect: QRCodeRect
    let moduleSize: Double
}

struct QRCodeGeometry: Equatable, Sendable {
    let size: Int
    let scale: Double
    let moduleSize: Double
    let padding: Double
    let cutoutSize: Int
    let cutoutRect: QRCodeRect?
    let markerSize: Int
    let markers: [QRCodeMarker]
    let cells: [QRCodeCell]

    static func floorToPixels(_ value: Double, scale: Double) -> Double {
        floor(value * scale) / scale
    }

    static func roundToPixels(_ value: Double, scale: Double) -> Double {
        round(value * scale) / scale
    }

    static func finderModuleCount(in matrix: QRCodeMatrix) -> Int {
        let maximum = (matrix.size - 3) / 2
        guard maximum >= 5 else {
            return 0
        }
        for candidate in stride(from: maximum, through: 5, by: -1) {
            var matches = true
            candidateLoop: for dy in 0 ..< candidate {
                for dx in 0 ..< candidate {
                    let onBorder = dx == 0 || dy == 0 || dx == candidate - 1 || dy == candidate - 1
                    let inCenter = dx >= 2 && dx < candidate - 2 && dy >= 2 && dy < candidate - 2
                    if matrix[1 + dx, 1 + dy] != (onBorder || inCenter) {
                        matches = false
                        break candidateLoop
                    }
                }
            }
            if matches {
                return candidate
            }
        }
        return 0
    }

    static func cutoutModuleCount(for size: Int) -> Int {
        var cutoutSize = Int((Double(size) * 0.297).rounded())
        if size == 39 {
            cutoutSize = 11
        } else if cutoutSize % 2 == 0 {
            cutoutSize += 1
        }
        return min(23, cutoutSize)
    }

    static func cutout(size: Int, dimensions: QRCodeSize, scale: Double) -> QRCodeCutout {
        let cutoutSize = cutoutModuleCount(for: size)
        let moduleSize = floorToPixels(dimensions.width / Double(size), scale: scale)
        let cutoutSide = moduleSize * Double(cutoutSize - 2)
        let rect = QRCodeRect(
            x: floorToPixels((dimensions.width - cutoutSide) / 2.0, scale: scale),
            y: floorToPixels((dimensions.height - cutoutSide) / 2.0, scale: scale),
            width: cutoutSide,
            height: cutoutSide
        )
        return QRCodeCutout(moduleCount: cutoutSize, rect: rect, moduleSize: moduleSize)
    }

    static func build(
        matrix: QRCodeMatrix,
        drawingSize: QRCodeSize,
        fittedSize: QRCodeSize? = nil,
        scale: Double,
        icon: QRCodeIconChoice = .cutout
    ) -> QRCodeGeometry? {
        let effectiveFitted = fittedSize ?? drawingSize
        guard scale > 0,
              drawingSize.width > 0, drawingSize.height > 0,
              effectiveFitted.width > 0, effectiveFitted.height > 0 else {
            return nil
        }

        let size = matrix.size
        let moduleSize: Double
        let cutoutSize: Int
        let cutoutRect: QRCodeRect?
        if icon.hasCenterCutout {
            let cutout = Self.cutout(size: size, dimensions: effectiveFitted, scale: scale)
            moduleSize = cutout.moduleSize
            cutoutSize = cutout.moduleCount
            cutoutRect = cutout.rect
        } else {
            moduleSize = floorToPixels(effectiveFitted.width / Double(size), scale: scale)
            cutoutSize = 0
            cutoutRect = nil
        }

        let padding = roundToPixels((drawingSize.width - moduleSize * Double(size)) / 2.0, scale: scale)
        let cutoutStart = (size - cutoutSize) / 2
        let cutoutEnd = cutoutStart + cutoutSize - 1

        func valueAt(x: Int, y: Int) -> Bool {
            guard x >= 0, x < size, y >= 0, y < size else {
                return false
            }
            if icon.hasCenterCutout, x > cutoutStart, x < cutoutEnd, y > cutoutStart, y < cutoutEnd {
                return false
            }
            return matrix[x, y]
        }

        let markerSize = Self.finderModuleCount(in: matrix)

        let nearMarkerEnd = markerSize + 1
        let farMarkerStart = size - markerSize - 2
        var cells: [QRCodeCell] = []
        cells.reserveCapacity(size * size)

        for y in 0 ..< size {
            for x in 0 ..< size {
                if (y < nearMarkerEnd && (x < nearMarkerEnd || x > farMarkerStart)) || (y > farMarkerStart && x < nearMarkerEnd) {
                    continue
                }

                var corners: QRCodeCorners = []
                if valueAt(x: x, y: y) {
                    corners = .all
                    if valueAt(x: x, y: y - 1) {
                        corners.remove(.topLeft)
                        corners.remove(.topRight)
                    }
                    if valueAt(x: x, y: y + 1) {
                        corners.remove(.bottomLeft)
                        corners.remove(.bottomRight)
                    }
                    if valueAt(x: x - 1, y: y) {
                        corners.remove(.topLeft)
                        corners.remove(.bottomLeft)
                    }
                    if valueAt(x: x + 1, y: y) {
                        corners.remove(.topRight)
                        corners.remove(.bottomRight)
                    }
                    cells.append(QRCodeCell(x: x, y: y, isFilled: true, corners: corners))
                } else {
                    if valueAt(x: x - 1, y: y - 1) && valueAt(x: x - 1, y: y) && valueAt(x: x, y: y - 1) {
                        corners.insert(.topLeft)
                    }
                    if valueAt(x: x + 1, y: y - 1) && valueAt(x: x + 1, y: y) && valueAt(x: x, y: y - 1) {
                        corners.insert(.topRight)
                    }
                    if valueAt(x: x - 1, y: y + 1) && valueAt(x: x - 1, y: y) && valueAt(x: x, y: y + 1) {
                        corners.insert(.bottomLeft)
                    }
                    if valueAt(x: x + 1, y: y + 1) && valueAt(x: x + 1, y: y) && valueAt(x: x, y: y + 1) {
                        corners.insert(.bottomRight)
                    }
                    if !corners.isEmpty {
                        cells.append(QRCodeCell(x: x, y: y, isFilled: false, corners: corners))
                    }
                }
            }
        }

        var markers: [QRCodeMarker] = []
        if markerSize > 0 {
            let markerSide = floorToPixels(Double(markerSize - 1) * moduleSize * 1.05, scale: scale)
            let dotSide = markerSide - moduleSize * 3.0
            let farOrigin = Double(size - 2) * moduleSize - markerSide
            let origins: [(Double, Double)] = [
                (moduleSize, moduleSize),
                (farOrigin, farOrigin),
                (moduleSize, farOrigin),
            ]
            markers = origins.map { originX, originY in
                QRCodeMarker(
                    outerRect: QRCodeRect(
                        x: padding + originX + moduleSize / 2.0,
                        y: padding + originY + moduleSize / 2.0,
                        width: markerSide,
                        height: markerSide
                    ),
                    outerCornerRadius: markerSide / 3.5,
                    lineWidth: moduleSize,
                    innerRect: QRCodeRect(
                        x: padding + originX + moduleSize * 2.0,
                        y: padding + originY + moduleSize * 2.0,
                        width: dotSide,
                        height: dotSide
                    ),
                    innerCornerRadius: dotSide / 3.5
                )
            }
        }

        return QRCodeGeometry(
            size: size,
            scale: scale,
            moduleSize: moduleSize,
            padding: padding,
            cutoutSize: cutoutSize,
            cutoutRect: cutoutRect,
            markerSize: markerSize,
            markers: markers,
            cells: cells
        )
    }
}
