import Foundation

public enum PlatformSaveNameMeasure {
    case utf8Bytes(Int)
    case utf16Units(Int)

    public func measure(_ string: String) -> Int {
        switch self {
        case .utf8Bytes: return string.utf8.count
        case .utf16Units: return string.utf16.count
        }
    }
}

public enum PlatformSaveSuggestion {
    public static func fileName(_ name: String, extensions: [String], measure: PlatformSaveNameMeasure) -> String? {
        guard !name.isEmpty else { return nil }
        var suggestion = name
        let lowercased = name.lowercased()
        let cleaned = extensions.map { String($0.drop(while: { $0 == "." })) }.filter { !$0.isEmpty }
        var matched = cleaned.filter { lowercased.hasSuffix("." + $0.lowercased()) }.max { $0.count < $1.count }
        if matched == nil, let first = cleaned.first {
            suggestion = name + "." + first
            matched = first
        }
        guard measure.measure(suggestion) <= limitOf(measure) else {
            return fit(suggestion, extension: matched, measure: measure)
        }
        return suggestion
    }

    public static func splitExtension(_ fileName: String, extensions: [String]) -> (stem: String, ext: String) {
        let lowercased = fileName.lowercased()
        let cleaned = extensions.map { String($0.drop(while: { $0 == "." })) }.filter { !$0.isEmpty }
        if let matched = cleaned.filter({ lowercased.hasSuffix("." + $0.lowercased()) }).max(by: { $0.count < $1.count }) {
            return (String(fileName.dropLast(matched.count + 1)), String(fileName.suffix(matched.count)))
        }
        let ext = (fileName as NSString).pathExtension
        if ext.isEmpty {
            return (fileName, "")
        }
        return (String(fileName.dropLast(ext.count + 1)), ext)
    }

    private static func fit(_ suggestion: String, extension ext: String?, measure: PlatformSaveNameMeasure) -> String? {
        let limit = limitOf(measure)
        var stem = suggestion
        var suffix = ""
        if let ext = ext, suggestion.lowercased().hasSuffix("." + ext.lowercased()) {
            stem = String(suggestion.dropLast(ext.count + 1))
            suffix = "." + String(suggestion.suffix(ext.count))
        } else {
            let plain = (suggestion as NSString).pathExtension
            if !plain.isEmpty {
                stem = String(suggestion.dropLast(plain.count + 1))
                suffix = "." + plain
            }
        }
        var fitted = stem
        while !fitted.isEmpty, measure.measure(fitted) + measure.measure(suffix) > limit {
            fitted.removeLast()
        }
        guard !fitted.isEmpty, measure.measure(fitted) + measure.measure(suffix) <= limit else { return nil }
        return fitted + suffix
    }

    private static func limitOf(_ measure: PlatformSaveNameMeasure) -> Int {
        switch measure {
        case .utf8Bytes(let limit), .utf16Units(let limit): return limit
        }
    }
}
