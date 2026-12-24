import Foundation

public enum LoomPluginSourceDiff {
    static let contextLines = 3
    static let maxCells = 1_000_000
    static let maxOutput = 400_000

    enum Edit: Equatable {
        case same(String)
        case removed(String)
        case added(String)
    }

    private enum Step: UInt8 {
        case add, remove, keep
    }

    public static func unified(from old: [String: Data], to new: [String: Data]) -> String {
        var out: [String] = []
        var size = 0
        for path in Set(old.keys).union(new.keys).sorted() where !LoomPluginPackage.unsignedMembers.contains(path) {
            let before = old[path]
            let after = new[path]
            guard before != after else { continue }
            var section: [String]
            if path.hasPrefix("assets/") || !isText(before) || !isText(after) {
                section = ["Binary " + path + (before == nil ? " added" : after == nil ? " removed" : " changed")]
            } else {
                section = ["--- " + (before == nil ? "/dev/null" : "a/" + path), "+++ " + (after == nil ? "/dev/null" : "b/" + path)]
                section += hunks(lines(before), lines(after))
            }
            for line in section {
                size += line.utf8.count + 1
                guard size <= maxOutput else {
                    out.append("…")
                    return out.joined(separator: "\n")
                }
                out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }

    static func hunks(_ old: [String], _ new: [String]) -> [String] {
        let all = edits(old, new)
        let changed = all.indices.filter { if case .same = all[$0] { return false } else { return true } }
        guard let first = changed.first else { return [] }
        var groups: [Range<Int>] = []
        var start = max(0, first - contextLines)
        var end = min(all.count, first + contextLines + 1)
        for index in changed.dropFirst() {
            if index - contextLines <= end {
                end = min(all.count, index + contextLines + 1)
            } else {
                groups.append(start..<end)
                start = max(0, index - contextLines)
                end = min(all.count, index + contextLines + 1)
            }
        }
        groups.append(start..<end)
        var oldLines: [Int] = []
        var newLines: [Int] = []
        var oldLine = 1
        var newLine = 1
        for edit in all {
            oldLines.append(oldLine)
            newLines.append(newLine)
            switch edit {
            case .same: oldLine += 1; newLine += 1
            case .removed: oldLine += 1
            case .added: newLine += 1
            }
        }
        var out: [String] = []
        for group in groups {
            let slice = all[group]
            let oldCount = slice.filter { if case .added = $0 { return false } else { return true } }.count
            let newCount = slice.filter { if case .removed = $0 { return false } else { return true } }.count
            out.append("@@ -\(oldLines[group.lowerBound]),\(oldCount) +\(newLines[group.lowerBound]),\(newCount) @@")
            for edit in slice {
                switch edit {
                case let .same(line): out.append(" " + line)
                case let .removed(line): out.append("-" + line)
                case let .added(line): out.append("+" + line)
                }
            }
        }
        return out
    }

    static func edits(_ old: [String], _ new: [String]) -> [Edit] {
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        let removed = Array(old[prefix..<(old.count - suffix)])
        let added = Array(new[prefix..<(new.count - suffix)])
        var middle: [Edit] = []
        if !removed.isEmpty, !added.isEmpty, removed.count * added.count <= maxCells {
            let width = added.count
            var numbers: [String: Int32] = [:]
            func number(_ line: String) -> Int32 {
                let next = Int32(numbers.count)
                let known = numbers[line, default: next]
                if known == next { numbers[line] = next }
                return known
            }
            let addedNumbers = added.map(number)
            var steps = [Step](repeating: .add, count: removed.count * width)
            var lengths = [Int32](repeating: 0, count: width)
            for i in stride(from: removed.count - 1, through: 0, by: -1) {
                let line = number(removed[i]), row = i * width
                var right: Int32 = 0, diagonal: Int32 = 0
                for j in stride(from: width - 1, through: 0, by: -1) {
                    let below = lengths[j]
                    if addedNumbers[j] == line {
                        right = diagonal + 1
                        steps[row + j] = .keep
                    } else if below >= right {
                        right = below
                        steps[row + j] = .remove
                    }
                    lengths[j] = right
                    diagonal = below
                }
            }
            var i = 0
            var j = 0
            while i < removed.count, j < added.count {
                switch steps[i * width + j] {
                case .keep:
                    middle.append(.same(removed[i]))
                    i += 1
                    j += 1
                case .remove:
                    middle.append(.removed(removed[i]))
                    i += 1
                case .add:
                    middle.append(.added(added[j]))
                    j += 1
                }
            }
            middle += removed[i...].map(Edit.removed) + added[j...].map(Edit.added)
        } else {
            middle = removed.map(Edit.removed) + added.map(Edit.added)
        }
        return old[..<prefix].map(Edit.same) + middle + old[(old.count - suffix)...].map(Edit.same)
    }

    private static func isText(_ data: Data?) -> Bool {
        guard let data else { return true }
        return String(data: data, encoding: .utf8) != nil
    }

    private static func lines(_ data: Data?) -> [String] {
        guard let data, !data.isEmpty else { return [] }
        return String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
    }
}
