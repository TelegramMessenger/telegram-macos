import Foundation
import TelegramRust

public enum LoomPluginSourceDiff {
    static let contextLines = 3
    static let maxCells = 1_000_000
    static let maxOutput = 400_000

    enum Edit: Equatable {
        case same(String)
        case removed(String)
        case added(String)
    }

    public static func unified(from old: [String: Data], to new: [String: Data]) -> String {
        var changed: [(String, Data?, Data?)] = []
        for path in Set(old.keys).union(new.keys).sorted() where !LoomPluginPackage.unsignedMembers.contains(path) {
            let before = old[path]
            let after = new[path]
            if before != after { changed.append((path, before, after)) }
        }
        guard !changed.isEmpty else { return "" }
        var input: [UInt8] = []
        guard appendCount(changed.count, to: &input) else { return "" }
        for (path, before, after) in changed {
            guard appendBytes(path.utf8, to: &input) else { return "" }
            let flags: UInt8 = (before != nil ? 1 : 0) | (after != nil ? 2 : 0)
            input.append(flags)
            if let before { guard appendBytes(before, to: &input) else { return "" } }
            if let after { guard appendBytes(after, to: &input) else { return "" } }
        }
        guard let output = telegram_source_diff_unified(0, input, input.count).bytes else { return "" }
        return String(decoding: output, as: UTF8.self)
    }

    static func hunks(_ old: [String], _ new: [String]) -> [String] {
        guard let input = packPair(old, new),
              let output = telegram_source_diff_hunks(0, input, input.count).bytes else { return [] }
        var rest = output[...], lines: [String] = []
        while let text = takeString(&rest) { lines.append(text) }
        return lines
    }

    static func edits(_ old: [String], _ new: [String]) -> [Edit] {
        guard let input = packPair(old, new),
              let output = telegram_source_diff_edits(0, input, input.count).bytes else { return [] }
        var rest = output[...], result: [Edit] = []
        while let tag = rest.first {
            rest = rest.dropFirst()
            guard let text = takeString(&rest) else { break }
            switch tag {
            case 0: result.append(.same(text))
            case 1: result.append(.removed(text))
            default: result.append(.added(text))
            }
        }
        return result
    }

    private static func packPair(_ old: [String], _ new: [String]) -> [UInt8]? {
        var input: [UInt8] = []
        for list in [old, new] {
            guard appendCount(list.count, to: &input) else { return nil }
            for line in list { guard appendBytes(line.utf8, to: &input) else { return nil } }
        }
        return input
    }

    private static func appendCount(_ count: Int, to out: inout [UInt8]) -> Bool {
        guard let value = UInt32(exactly: count) else { return false }
        out.append(UInt8(truncatingIfNeeded: value))
        out.append(UInt8(truncatingIfNeeded: value >> 8))
        out.append(UInt8(truncatingIfNeeded: value >> 16))
        out.append(UInt8(truncatingIfNeeded: value >> 24))
        return true
    }

    private static func appendBytes(_ bytes: some Collection<UInt8>, to out: inout [UInt8]) -> Bool {
        guard appendCount(bytes.count, to: &out) else { return false }
        out.append(contentsOf: bytes)
        return true
    }

    private static func takeString(_ rest: inout ArraySlice<UInt8>) -> String? {
        guard rest.count >= 4 else { return nil }
        let len = rest.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        rest = rest.dropFirst(4)
        guard len <= rest.count else { return nil }
        defer { rest = rest.dropFirst(len) }
        return String(decoding: rest.prefix(len), as: UTF8.self)
    }
}
