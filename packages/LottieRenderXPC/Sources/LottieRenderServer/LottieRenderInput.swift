import Foundation
import LottieRenderXPC
import BoundedInflateNative

private let lottieColorKeyRegex = try? NSRegularExpression(pattern: "\"k\":\\[[\\d\\.]+\\,[\\d\\.]+\\,[\\d\\.]+\\,[\\d\\.]+\\]")

func lottieRenderJSON(_ data: Data, options: LottieRenderOptions) -> String? {
    guard options.isValid else { return nil }
    let decoded: Data
    if data.starts(with: [0x1f, 0x8b]) {
        guard let inflated = NativeBoundedInflate.decompress(data, format: .gzip, maximumOutputSize: options.maximumOutputSize) else { return nil }
        decoded = inflated
    } else {
        guard data.count <= options.maximumOutputSize else { return nil }
        decoded = data
    }
    guard var string = String(data: decoded, encoding: .utf8) else { return nil }
    guard options.color != nil || options.fitzModifier != nil else { return string }
    string = string.replacingOccurrences(of: " ", with: "")
    let originals = [0xf77e41, 0xffb139, 0xffd140, 0xffdf79]
    let palettes = [
        [0xca907a, 0xedc5a5, 0xf7e3c3, 0xfbefd6],
        [0xaa7c60, 0xc8a987, 0xddc89f, 0xe6d6b2],
        [0x8c6148, 0xad8562, 0xc49e76, 0xd4b188],
        [0x6e3c2c, 0x925a34, 0xa16e46, 0xac7a52],
        [0x291c12, 0x472a22, 0x573b30, 0x68493c],
    ]
    func components(_ value: Int) -> [Double] {
        return [Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255]
    }
    if let regex = lottieColorKeyRegex {
        for result in regex.matches(in: string, range: NSRange(string.startIndex..., in: string)).reversed() {
            guard let range = Range(result.range, in: string) else { continue }
            var replacement = options.color
            if replacement == nil, let modifier = options.fitzModifier, (0 ..< palettes.count).contains(Int(modifier)) {
                let values = string[range].dropFirst(5).dropLast().split(separator: ",").compactMap { Double($0) }
                if values.count == 4, abs(values[3] - 1) < 0.01, let index = originals.firstIndex(where: { zip(values.prefix(3), components($0)).allSatisfy { abs($0 - $1) < 0.01 } }) {
                    replacement = components(palettes[Int(modifier)][index])
                }
            }
            if let replacement {
                string.replaceSubrange(range, with: "\"k\":[\(replacement[0]),\(replacement[1]),\(replacement[2]),1]")
            }
        }
    }
    return string
}
