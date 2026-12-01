import Foundation

public enum DictationLiveEditStep: Equatable, Sendable {
    case append(String)
    case replace(location: Int, length: Int, text: String)
}

public struct DictationLiveEdit: Equatable, Sendable {
    public private(set) var region = ""
    public private(set) var heard = ""
    public var previous: String?
    public var started = false

    public init(previous: String? = nil) {
        self.previous = previous
    }

    public func text(for hypothesis: String) -> String {
        let clean = DictationText.clean(hypothesis)
        guard !clean.isEmpty else {
            return ""
        }
        return DictationPasteRules.text(clean, continuing: previous)
    }

    public mutating func plan(_ hypothesis: String) -> [DictationLiveEditStep] {
        let target = text(for: hypothesis)
        heard = DictationText.clean(hypothesis)
        guard target != region else {
            return []
        }
        let before = region
        region = target
        if target.hasPrefix(before) {
            return [.append(String(target.dropFirst(before.count)))]
        }
        let change = Self.change(from: before, to: target)
        return [.replace(location: change.location, length: change.length, text: change.text)]
    }

    public static func change(from old: String, to new: String) -> (location: Int, length: Int, text: String) {
        let old = Array(old)
        let new = Array(new)
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        let location = String(old[..<prefix]).utf16.count
        let length = String(old[prefix ..< old.count - suffix]).utf16.count
        return (location, length, String(new[prefix ..< new.count - suffix]))
    }

    public static func applying(_ step: DictationLiveEditStep, to region: String) -> String {
        switch step {
        case let .append(text):
            return region + text
        case let .replace(location, length, text):
            let units = Array(region.utf16)
            guard location >= 0, length >= 0, location + length <= units.count else {
                return region
            }
            let head = String(decoding: units[..<location], as: UTF16.self)
            let tail = String(decoding: units[(location + length)...], as: UTF16.self)
            return head + text + tail
        }
    }
}
