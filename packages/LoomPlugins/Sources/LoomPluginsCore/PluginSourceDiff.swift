import Foundation
import TelegramRust

public enum LoomPluginSourceDiff {
    public static func unified(from old: [String: Data], to new: [String: Data]) -> String {
        var changed: [(String, Data?, Data?)] = []
        for path in Set(old.keys).union(new.keys).sorted() where !LoomPluginPackage.unsignedMembers.contains(path) {
            let before = old[path]
            let after = new[path]
            if before != after { changed.append((path, before, after)) }
        }
        guard !changed.isEmpty, let count = UInt32(exactly: changed.count) else { return "" }
        var input: [UInt8] = []
        input.append(littleEndian: count)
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

    private static func appendBytes(_ bytes: some Collection<UInt8>, to out: inout [UInt8]) -> Bool {
        guard let count = UInt32(exactly: bytes.count) else { return false }
        out.append(littleEndian: count)
        out.append(contentsOf: bytes)
        return true
    }
}
