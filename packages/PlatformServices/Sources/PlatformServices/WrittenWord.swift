import Foundation

struct WrittenWord {
    enum Kind { case letter, digit, other }

    let system: WritingSystem
    let text: String
    let length: Int

    static func words(in text: String) -> [WrittenWord] {
        let scalars = text.unicodeScalars.allSatisfy(isSimple) ? text.unicodeScalars.map(lowercased) : Array(text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars)
        var words: [WrittenWord] = [], letters = String.UnicodeScalarView(), length = 0, last: Unicode.Scalar?, current: WritingSystem?, repeats = 0, hasDigits = false
        func finish() {
            if let system = current, system != .latin || !hasDigits {
                words.append(WrittenWord(system: system, text: String(letters), length: length))
            }
            (letters, length, last, current, hasDigits) = (String.UnicodeScalarView(), 0, nil, nil, false)
        }
        for scalar in WrittenAddresses.removed(from: scalars) where !isInvisible(scalar) {
            let kind = kind(of: scalar)
            if kind == .digit {
                if current != .latin { finish() }
                hasDigits = true
            } else if kind == .letter, let system = WritingSystem(scalar) {
                if let current = current, current != system { finish() }
                current = system
                repeats = last == scalar ? repeats + 1 : 1
                if repeats < 3 {
                    letters.append(scalar)
                    (last, length) = (scalar, length + 1)
                } else if repeats == 3 {
                    letters.removeLast()
                    length -= 1
                }
            } else if current != nil || hasDigits {
                finish()
            }
        }
        finish()
        return words
    }

    static func isSimple(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0 ..< 0xA0, 0xC0 ... 0x12F, 0x134 ... 0x137, 0x139 ... 0x13E, 0x141 ... 0x148, 0x14A ... 0x177, 0x179 ... 0x17E, 0x1A0, 0x1A1, 0x1AF, 0x1B0, 0x1EA0 ... 0x1EF9: return true
        case 0x400 ... 0x45F, 0x490 ... 0x4BF, 0x4D0 ... 0x52F, 0x620 ... 0x64A, 0x679 ... 0x6D3, 0x900 ... 0x939, 0x93E ... 0x94D, 0x964, 0x965: return true
        case 0x2013, 0x2014, 0x2018 ... 0x201E, 0x3001, 0x3002, 0x3041 ... 0x3096, 0x30A1 ... 0x30FC, 0x4E00 ... 0x9FFF, 0xAC00 ... 0xD7A3, 0xFE0F, 0x1F300 ... 0x1FAFF: return true
        default: return false
        }
    }

    static func lowercased(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        let value = scalar.value, lowercase: UInt32
        switch value {
        case 0x41 ... 0x5A, 0xC0 ... 0xD6, 0xD8 ... 0xDE, 0x410 ... 0x42F: lowercase = value + 0x20
        case 0x400 ... 0x40F: lowercase = value + 0x50
        case 0x100 ... 0x12F, 0x134 ... 0x137, 0x14A ... 0x177, 0x1A0, 0x490 ... 0x4BF, 0x4D0 ... 0x52F, 0x1EA0 ... 0x1EF9: lowercase = value | 1
        case 0x139 ... 0x13E, 0x141 ... 0x148, 0x179 ... 0x17E, 0x1AF: lowercase = value + (value & 1)
        default: return scalar
        }
        return Unicode.Scalar(lowercase) ?? scalar
    }

    static func kind(of scalar: Unicode.Scalar) -> Kind {
        switch scalar.value {
        case 0x30 ... 0x39: return .digit
        case 0x41 ... 0x5A, 0x61 ... 0x7A, 0xDF ... 0xF6, 0xF8 ... 0x17F, 0x410 ... 0x45F, 0x620 ... 0x64A, 0x904 ... 0x939, 0x4E00 ... 0x9FFF, 0xAC00 ... 0xD7A3: return .letter
        case 0 ..< 0x80: return .other
        default: break
        }
        switch scalar.properties.generalCategory {
        case .decimalNumber: return .digit
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark: return .letter
        default: return .other
        }
    }

    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xAD, 0x300 ... 0x36F, 0x640, 0x64B ... 0x65F, 0x670, 0x200B, 0x200D, 0xFE00 ... 0xFE0F: return true
        default: return false
        }
    }
}
