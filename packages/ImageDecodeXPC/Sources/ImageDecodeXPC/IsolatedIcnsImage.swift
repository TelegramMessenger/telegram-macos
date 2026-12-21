import AppKit

public func isolatedIcnsImage(_ data: Data, identity: String?, pixels: Int, size: NSSize) -> CGImage? {
    if let chunk = icnsRepresentation(data, pixels: pixels), let image = NSImage(isolatedData: chunk, sourceIdentity: identity.map { "\($0):\(pixels)" })?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        return image
    }
    guard let icon = NSImage(isolatedData: data, sourceIdentity: identity),
          let representation = icon.bestRepresentation(for: NSRect(origin: .zero, size: size), context: nil, hints: nil) else { return nil }
    let image = NSImage(size: size)
    image.addRepresentation(representation)
    return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

func icnsRepresentation(_ data: Data, pixels: Int) -> Data? {
    let sizes: [String: Int] = ["icp4": 16, "icp5": 32, "icp6": 64, "ic07": 128, "ic08": 256, "ic09": 512, "ic10": 1024, "ic11": 32, "ic12": 64, "ic13": 256, "ic14": 512]
    let bytes = [UInt8](data)
    func word(_ at: Int) -> Int { Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]) }
    guard bytes.count > 8, String(bytes: bytes[0 ..< 4], encoding: .ascii) == "icns" else { return nil }
    var best: (size: Int, range: Range<Int>)?
    var offset = 8
    while offset + 8 <= bytes.count {
        let length = word(offset + 4)
        guard length >= 8, offset + length <= bytes.count else { break }
        if let type = String(bytes: bytes[offset ..< offset + 4], encoding: .ascii), let size = sizes[type], size >= pixels, best.map({ size < $0.size }) ?? true {
            best = (size, offset + 8 ..< offset + length)
        }
        offset += length
    }
    return best.map { data.subdata(in: $0.range) }
}
