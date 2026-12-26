import Foundation
@testable import Svg
import XCTest

class SvgPixelTestCase: XCTestCase {
    static let markerLetters = [
        "00000000": ".", "ff0000ff": "R", "00ff00ff": "G",
        "0000ffff": "B", "000000ff": "K", "80000080": "r",
    ]
    static let textLetters = markerLetters.merging(["ffffffff": "W"]) { _, name in name }
    static let letters = textLetters.merging(["00008080": "b", "00000080": "k"]) { _, name in name }

    func file(_ body: String, _ frame: String = "viewBox=\"0 0 6 4\"") -> Data {
        Data("<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" \(frame)>\(body)</svg>".utf8)
    }

    func rgbaPixels(_ image: SvgRasterImage) -> [[String]] {
        (0 ..< image.height).map { row in
            (0 ..< image.width).map { column in
                let start = row * image.bytesPerRow + column * 4
                return [2, 1, 0, 3].map { String(Int(image.pixels[start + $0]) + 256, radix: 16).dropFirst() }.joined()
            }
        }
    }

    func pixelRows(_ colors: [[String]], using names: [String: String]) -> [String] {
        colors.map { row in row.map { names[$0] ?? "<\($0)>" }.joined() }
    }
}
