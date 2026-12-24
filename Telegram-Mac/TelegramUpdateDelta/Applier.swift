import UpdateDelta

struct Applier {
    private static let maximumDeltaSize = 256 << 20
    private static let readSize = 1 << 20

    private let name: [UInt8]

    init(name: [UInt8]) {
        self.name = Self.terminated(name)
    }

    func run(digest: [UInt8]) throws {
        deltaStart(name)
        let delta = try readDelta(digest)
        deltaWasRead()
        let archive = try DeltaArchive(delta) { Self.digest($0, $1, $2) }
        guard try hash(of: "source app", { deltaHashSource(&$0) }) == archive.before else { throw DeltaFailure("source doesn't have the expected hash") }
        guard deltaCopySource(name) else { throw DeltaFailure("can't copy the source app") }
        let source = deltaOpenSource(name), output = deltaOpenOutput(name)
        guard source >= 0, output >= 0 else { throw DeltaFailure("can't open the apps") }
        for entry in archive.entries { try apply(entry, of: archive, from: source, to: output) }
        deltaClose(source)
        deltaClose(output)
        guard deltaOutputIsWithinLimits() else {
            _ = deltaRemoveOutput(name)
            throw DeltaFailure("the disk limit was exceeded or the output can't be measured")
        }
        guard try hash(of: "patched app", { deltaHashOutput(&$0) }) == archive.after else {
            _ = deltaRemoveOutput(name)
            throw DeltaFailure("destination doesn't have the expected hash")
        }
    }

    private func readDelta(_ expected: [UInt8]) throws -> [UInt8] {
        guard expected.count == DeltaChecksum.Style.sha256.size * 2 else { throw DeltaFailure("the expected digest is malformed") }
        var delta: [UInt8] = [], chunk = [UInt8](repeating: 0, count: Self.readSize)
        while true {
            let count = deltaRead(&chunk, chunk.count)
            guard count > 0 else { break }
            guard count <= Self.maximumDeltaSize - delta.count else { throw DeltaFailure("the delta is too large") }
            delta += chunk[..<count]
        }
        guard DeltaChecksum.hexadecimal(Self.digest(.sha256, delta, 0 ..< delta.count)) == expected else { throw DeltaFailure("the delta isn't the one that was verified") }
        return delta
    }

    private func apply(_ entry: DeltaEntry, of archive: DeltaArchive, from source: Int32, to output: Int32) throws {
        let path = Self.terminated(entry.path), leaf = Self.leaf(of: path)
        var isMissing = false
        let folder = deltaParentFolder(output, path, &isMissing)
        guard folder >= 0 else {
            guard entry.onlyRemoves else { throw DeltaFailure("", entry.path, " is under something that is not a folder") }
            return
        }
        defer { deltaClose(folder) }
        deltaWillWrite(path)
        if entry.removes, !deltaRemove(folder, leaf) { throw DeltaFailure("can't remove ", entry.path, "") }
        if entry.patches {
            guard try patch(entry, of: archive, path: path, leaf: leaf, from: source, to: folder) else { throw DeltaFailure("can't patch ", entry.path, "") }
        } else if entry.extracts {
            guard try extract(entry, of: archive, leaf: leaf, to: folder) else { throw DeltaFailure("can't extract ", entry.path, "") }
        }
        if let permissions = entry.permissions, !deltaChangePermissions(folder, leaf, mode_t(permissions)) {
            throw DeltaFailure("can't change the permissions of ", entry.path, "")
        }
    }

    private func extract(_ entry: DeltaEntry, of archive: DeltaArchive, leaf: [UInt8], to folder: Int32) throws -> Bool {
        switch entry.kind {
        case .file:
            let contents = try archive.contents(of: entry)
            return deltaExtractFile(folder, leaf, contents, contents.count, mode_t(entry.mode ?? 0o644) & 0o777)
        case .folder:
            return deltaExtractFolder(folder, leaf)
        case .link:
            return deltaExtractLink(folder, leaf, Self.terminated(entry.target ?? []))
        }
    }

    private func patch(_ entry: DeltaEntry, of archive: DeltaArchive, path: [UInt8], leaf: [UInt8], from source: Int32, to folder: Int32) throws -> Bool {
        guard let (old, mode) = read(path, leaf: leaf, from: source) else { return false }
        let contents = try archive.contents(of: entry)
        guard var patch = try? BinaryPatch(contents, maximumSize: DeltaLimits().fileBytes) else { return false }
        var temporary = DeltaTemporary()
        guard deltaBeginPatched(folder, leaf, mode, &temporary) else { return false }
        let descriptor = temporary.descriptor
        let isComplete: Bool
        do {
            try patch.apply(to: old) { bytes, count in
                guard deltaWrite(descriptor, bytes, count) else { throw BinaryPatch.Damaged() }
            }
            isComplete = true
        } catch {
            isComplete = false
        }
        return deltaFinishPatched(folder, leaf, &temporary, isComplete)
    }

    private func read(_ path: [UInt8], leaf: [UInt8], from source: Int32) -> ([UInt8], mode_t)? {
        var isMissing = false
        let folder = deltaParentFolder(source, path, &isMissing)
        guard folder >= 0 else { return nil }
        defer { deltaClose(folder) }
        var size = 0, mode: mode_t = 0
        let file = deltaOpenFile(folder, leaf, &size, &mode)
        guard file >= 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        return deltaReadFile(file, &bytes, size) ? (bytes, mode) : nil
    }

    private func hash(of subject: String, _ measure: (inout [UInt8]) -> Bool) throws -> [UInt8] {
        var hash = [UInt8](repeating: 0, count: DeltaChecksum.Style.sha1.size)
        guard measure(&hash) else { throw DeltaFailure("can't hash the \(subject)") }
        return DeltaChecksum.hexadecimal(hash)
    }

    private static func digest(_ style: DeltaChecksum.Style, _ bytes: [UInt8], _ range: Range<Int>) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: style.size)
        let kind: DeltaDigest
        switch style {
        case .sha1: kind = DeltaDigestSHA1
        case .sha256: kind = DeltaDigestSHA256
        case .sha512: kind = DeltaDigestSHA512
        }
        return deltaDigest(kind, bytes, range.lowerBound, range.count, &output) ? output : []
    }

    private static func terminated(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [0]
    }

    private static func leaf(of path: [UInt8]) -> [UInt8] {
        path.lastIndex(of: 0x2F).map { Array(path[($0 + 1)...]) } ?? path
    }
}
