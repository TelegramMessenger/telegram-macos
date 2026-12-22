import Foundation
import LottieRenderCore

private let lottieColorKeyRegex = try? NSRegularExpression(pattern: "\"k\":\\[[\\d\\.]+\\,[\\d\\.]+\\,[\\d\\.]+\\,[\\d\\.]+\\]")

package func prepareLottieInput(_ data: Data, options: LottieRenderOptions, inflateGzip: (Data, Int) -> Data?) -> String? {
    guard !data.isEmpty, data.count <= LottieRenderLimits.maximumJSONSize, options.isValid else { return nil }
    let decoded: Data
    if data.starts(with: [0x1f, 0x8b]) {
        guard let inflated = inflateGzip(data, options.maximumOutputSize) else { return nil }
        decoded = inflated
    } else {
        decoded = data
    }
    guard decoded.count <= options.maximumOutputSize, var string = String(data: decoded, encoding: .utf8) else { return nil }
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
        let matches = regex.matches(in: string, range: NSRange(string.startIndex..., in: string))
        if !matches.isEmpty {
            let fixedReplacement = options.color.map { "\"k\":[\($0[0]),\($0[1]),\($0[2]),1]" }
            let paletteReplacements: [String]? = options.fitzModifier.flatMap { modifier in
                guard (0 ..< palettes.count).contains(Int(modifier)) else { return nil }
                return palettes[Int(modifier)].map { value in
                    let c = components(value)
                    return "\"k\":[\(c[0]),\(c[1]),\(c[2]),1]"
                }
            }
            let originalComponents = originals.map(components)
            var output = ""
            output.reserveCapacity(string.utf8.count)
            var cursor = string.startIndex
            for result in matches {
                guard let range = Range(result.range, in: string) else { continue }
                var replacement = fixedReplacement
                if replacement == nil, let paletteReplacements {
                    let values = string[range].dropFirst(5).dropLast().split(separator: ",").compactMap { Double($0) }
                    if values.count == 4, abs(values[3] - 1) < 0.01, let index = originalComponents.firstIndex(where: { zip(values.prefix(3), $0).allSatisfy { abs($0 - $1) < 0.01 } }) {
                        replacement = paletteReplacements[index]
                    }
                }
                if let replacement {
                    let prefix = string[cursor ..< range.lowerBound]
                    guard prefix.utf8.count + replacement.utf8.count <= options.maximumOutputSize - output.utf8.count else { return nil }
                    output.append(contentsOf: prefix)
                    output.append(replacement)
                    cursor = range.upperBound
                }
            }
            if cursor != string.startIndex {
                guard string[cursor...].utf8.count <= options.maximumOutputSize - output.utf8.count else { return nil }
                output.append(contentsOf: string[cursor...])
                string = output
            }
        }
    }
    return string
}
