public enum DeltaPaths {
    public static func isSafeComponent(_ name: ArraySlice<UInt8>, limit: Int = DeltaLimits().nameBytes) -> Bool {
        guard !name.isEmpty, name.count <= limit, !name.elementsEqual([0x2E]), !name.elementsEqual([0x2E, 0x2E]) else { return false }
        return name.allSatisfy { $0 >= 0x20 && $0 != 0x7F && $0 != 0x2F }
    }

    public static func isSafeName(_ name: [UInt8]) -> Bool {
        isSafeComponent(name[...]) && !name.contains(0x22) && !name.contains(0x5C)
    }

    public static func isSafeEntryPath(_ path: [UInt8], limits: DeltaLimits = DeltaLimits()) -> Bool {
        guard path.count < limits.pathBytes / 2 else { return false }
        return path.split(separator: 0x2F, omittingEmptySubsequences: false).allSatisfy { isSafeComponent($0, limit: limits.nameBytes) }
    }
}
