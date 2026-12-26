import Foundation

package enum StudioToolGuard {
    private static let hidden: Set<Unicode.Scalar> = Set((0x202A...0x202E).compactMap(Unicode.Scalar.init) + (0x2066...0x2069).compactMap(Unicode.Scalar.init)
        + [0x200B, 0x200C, 0x200E, 0x200F, 0x2028, 0x2029, 0xFEFF, 0x00AD, 0x061C].compactMap(Unicode.Scalar.init))

    package static func checkParameters(_ params: [String: Any]) throws {
        try checkValue(params, label: "arguments", depth: 0)
        guard JSONSerialization.isValidJSONObject(params),
              let bytes = try? JSONSerialization.data(withJSONObject: params), bytes.count <= 1100 * 1024 else {
            throw StudioError.budget("Tool arguments exceed the JSON size limit")
        }
    }

    private static func checkValue(_ value: Any, label: String, depth: Int) throws {
        guard depth <= 12 else { throw StudioError.budget("Tool arguments are nested too deeply") }
        if let text = value as? String {
            try checkString(text, label: label)
        } else if let dictionary = value as? [String: Any] {
            for (key, entry) in dictionary.sorted(by: { $0.key < $1.key }) {
                try checkString(key, label: label)
                try checkValue(entry, label: label + "." + key, depth: depth + 1)
            }
        } else if let array = value as? [Any] {
            for (index, entry) in array.enumerated() {
                try checkValue(entry, label: "\(label)[\(index)]", depth: depth + 1)
            }
        }
    }

    private static func checkString(_ text: String, label: String) throws {
        var line = 1
        for scalar in text.unicodeScalars {
            if scalar == "\n" { line += 1 }
            if hidden.contains(scalar) {
                throw StudioError.denied("\(label):\(line) contains the invisible character U+\(String(format: "%04X", scalar.value)); write visible text only")
            }
            if scalar.value < 0x20, scalar != "\n", scalar != "\t", scalar != "\r" {
                throw StudioError.denied("\(label):\(line) contains the control character U+\(String(format: "%04X", scalar.value))")
            }
        }
    }
}
